/* =============================================================================
   RideLake | 05_framework/03_sp_run_all.sql
   SP_RUN_ALL: run SP_RUN_FEED for every active feed in CONFIG.CFG_FILE_FEED and return
   one result per feed. Feeds with nothing new return NO_NEW_DATA at almost no cost.
       CALL RIDELAKE_DEV.FRAMEWORK.SP_RUN_ALL();
   A new feed added to the config is picked up automatically, no change here.
   The task graph (06_tasks.sql) calls SP_RUN_TARGET below, one SILVER table per task.

   Variable: <% db %>. Run as RL_RIDELAKE_ADMIN.
   ============================================================================= */

USE ROLE RL_RIDELAKE_ADMIN;

CREATE OR REPLACE PROCEDURE <% db %>.FRAMEWORK.SP_RUN_ALL()
RETURNS VARIANT
LANGUAGE SQL
COMMENT = 'RideLake framework: run every active feed RAW -> SILVER'
EXECUTE AS OWNER
AS
$$
DECLARE
    results ARRAY DEFAULT ARRAY_CONSTRUCT();
    feeds CURSOR FOR SELECT FEED_ID FROM <% db %>.CONFIG.CFG_FILE_FEED WHERE IS_ACTIVE ORDER BY FEED_ID;
BEGIN
    FOR f IN feeds DO
        LET feed_id VARCHAR := f.FEED_ID;
        CALL <% db %>.FRAMEWORK.SP_RUN_FEED(:feed_id);
        LET res VARIANT := (SELECT $1 FROM TABLE(RESULT_SCAN(LAST_QUERY_ID())));
        results := ARRAY_APPEND(results, res);
    END FOR;
    RETURN results;
END;
$$;

-- SP_RUN_TARGET: the same, but only the feeds of ONE SILVER table. Each child task of the
-- task graph (06_tasks.sql) calls it for its table, so TRIP, INVOICE, ... run in parallel.
--     CALL RIDELAKE_DEV.FRAMEWORK.SP_RUN_TARGET('TRIP');
-- If any feed FAILED, it raises an error at the end (after the other feeds finished), so the
-- task shows FAILED in TASK_HISTORY and someone notices. The feeds that worked stay committed.
CREATE OR REPLACE PROCEDURE <% db %>.FRAMEWORK.SP_RUN_TARGET(P_TARGET_TABLE VARCHAR)
RETURNS VARIANT
LANGUAGE SQL
COMMENT = 'RideLake framework: run the active feeds of one SILVER table RAW -> SILVER'
EXECUTE AS OWNER
AS
$$
DECLARE
    results ARRAY DEFAULT ARRAY_CONSTRUCT();
    failed  VARCHAR DEFAULT '';
    feeds CURSOR FOR SELECT FEED_ID FROM <% db %>.CONFIG.CFG_FILE_FEED
                      WHERE IS_ACTIVE AND TARGET_TABLE = ? ORDER BY FEED_ID;
    feed_failed EXCEPTION (-20003, 'One or more feeds FAILED: see AUDIT.FRAMEWORK_RUN');
BEGIN
    OPEN feeds USING (P_TARGET_TABLE);
    FOR f IN feeds DO
        LET feed_id VARCHAR := f.FEED_ID;
        CALL <% db %>.FRAMEWORK.SP_RUN_FEED(:feed_id);
        LET res VARIANT := (SELECT $1 FROM TABLE(RESULT_SCAN(LAST_QUERY_ID())));
        results := ARRAY_APPEND(results, res);
        IF (res:status::VARCHAR = 'FAILED') THEN
            failed := failed || feed_id || ' ';
        END IF;
    END FOR;
    CLOSE feeds;
    IF (failed <> '') THEN
        RAISE feed_failed;
    END IF;
    RETURN results;
END;
$$;

-- the pipeline role may RUN the framework; it does not need access to the tables themselves
GRANT USAGE ON SCHEMA <% db %>.FRAMEWORK TO ROLE RL_PIPELINE;
GRANT USAGE ON SCHEMA <% db %>.FRAMEWORK TO ROLE RL_ENGINEER;
GRANT USAGE ON PROCEDURE <% db %>.FRAMEWORK.SP_RUN_FEED(VARCHAR) TO ROLE RL_PIPELINE;
GRANT USAGE ON PROCEDURE <% db %>.FRAMEWORK.SP_RUN_ALL()         TO ROLE RL_PIPELINE;
GRANT USAGE ON PROCEDURE <% db %>.FRAMEWORK.SP_RUN_TARGET(VARCHAR)  TO ROLE RL_PIPELINE;
