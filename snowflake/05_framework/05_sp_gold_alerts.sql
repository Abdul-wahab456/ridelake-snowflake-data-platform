/* =============================================================================
   RideLake | 05_framework/05_sp_gold_alerts.sql
   Two procedures the task graph calls at the end of every run (06_tasks.sql):

     SP_REFRESH_GOLD()           task TSK_GOLD, after the 4 SILVER tasks succeeded:
                                 refresh every GOLD dynamic table (built by dbt).
                                 Facts + dimensions first, reports (RPT_*) last.
     SP_FINISH_RUN(P_SINCE)      task TSK_FINALIZE, always last:
                                 1. file-arrival check (SP_CHECK_RECENT_ARRIVALS)
                                 2. collect every PROBLEM of this run:
                                      feeds not SUCCESS (rejects, schema drift, failed)
                                      files with a bad check (trailer, reject rate, drift)
                                      expected files MISSING / LATE / EMPTY / LOAD_FAILED
                                      tasks that FAILED
                                 3. problems found -> one row in OPS.ALERT_LOG (the dashboard's
                                    Pipeline health tab shows it), and an email ONLY IF
                                    send_email is TRUE below. It is FALSE: the only email the
                                    project sends is Snowflake's account budget email (50 credits).
                                    nothing found  -> nothing written

   To switch the problem email back on: set  send_email BOOLEAN DEFAULT TRUE;  and re-run this
   file (python ridelake.py snowflake framework). It goes through notification integration
   RIDELAKE_EMAIL_INT to its DEFAULT_RECIPIENTS: your verified Snowflake email
   (00_account/07_alert_email.sql), so no address is written in this repository.

   Variable: <% db %>. Run as RL_RIDELAKE_ADMIN. Safe to re-run.
   ============================================================================= */

USE ROLE RL_RIDELAKE_ADMIN;

-- ---------------------------------------------------------------- the alert log book
CREATE TABLE IF NOT EXISTS <% db %>.OPS.ALERT_LOG (
    ALERT_TS        TIMESTAMP_NTZ,      -- UTC
    RUN_SINCE_TS    TIMESTAMP_NTZ,      -- start of the graph run the alert is about (UTC)
    PROBLEM_COUNT   NUMBER,
    MESSAGE         VARCHAR,            -- the email text
    EMAILED         BOOLEAN,
    EMAIL_ERROR     VARCHAR             -- why the email failed, if it did
);

-- ---------------------------------------------------------------- refresh GOLD
CREATE OR REPLACE PROCEDURE <% db %>.FRAMEWORK.SP_REFRESH_GOLD()
RETURNS VARIANT
LANGUAGE SQL
COMMENT = 'RideLake: refresh every GOLD dynamic table (facts + dimensions first, reports last)'
EXECUTE AS OWNER
AS
$$
DECLARE
    results ARRAY DEFAULT ARRAY_CONSTRUCT();
    dts CURSOR FOR
        SELECT TABLE_NAME
          FROM <% db %>.INFORMATION_SCHEMA.TABLES
         WHERE TABLE_SCHEMA = 'GOLD' AND IS_DYNAMIC = 'YES'
         ORDER BY IFF(STARTSWITH(TABLE_NAME, 'RPT_'), 1, 0), TABLE_NAME;
BEGIN
    FOR t IN dts DO
        LET tname VARCHAR := t.TABLE_NAME;
        EXECUTE IMMEDIATE 'ALTER DYNAMIC TABLE <% db %>.GOLD.' || tname || ' REFRESH';
        LET res VARIANT := (SELECT OBJECT_CONSTRUCT('table', :tname, 'result', "statistics")
                              FROM TABLE(RESULT_SCAN(LAST_QUERY_ID())));
        results := ARRAY_APPEND(results, res);
    END FOR;
    RETURN OBJECT_CONSTRUCT('refreshed', ARRAY_SIZE(results), 'tables', results);
END;
$$;

-- ---------------------------------------------------------------- end of run: check + log problems
CREATE OR REPLACE PROCEDURE <% db %>.FRAMEWORK.SP_FINISH_RUN(P_SINCE TIMESTAMP_NTZ)
RETURNS VARIANT
LANGUAGE SQL
COMMENT = 'RideLake: file-arrival check, then one email if the run since P_SINCE (UTC) had problems'
EXECUTE AS OWNER
AS
$$
DECLARE
    arrivals    VARIANT;
    n_data      NUMBER DEFAULT 0;
    data_lines  VARCHAR;
    n_tasks     NUMBER DEFAULT 0;
    task_lines  VARCHAR;
    n_problems  NUMBER DEFAULT 0;
    body        VARCHAR;
    emailed     BOOLEAN DEFAULT FALSE;
    email_error VARCHAR;
    send_email  BOOLEAN DEFAULT FALSE;   -- TRUE = also email the problems (see the header of this file)
BEGIN
    -- 1. which expected files arrived (writes AUDIT.FILE_ARRIVAL)
    CALL <% db %>.FRAMEWORK.SP_CHECK_RECENT_ARRIVALS();
    arrivals := (SELECT $1 FROM TABLE(RESULT_SCAN(LAST_QUERY_ID())));

    -- 2a. data problems of this run (all times are UTC, written with SYSDATE())
    SELECT COUNT(*), LISTAGG(LINE, '\n') WITHIN GROUP (ORDER BY ORD, LINE)
      INTO :n_data, :data_lines
      FROM (
            SELECT 1 AS ORD, '- feed ' || FEED_ID || ': ' || STATUS
                   || IFF(STATUS = 'FAILED', ' at ' || COALESCE(ERROR_STEP, '?') || ': ' || LEFT(COALESCE(ERROR_MESSAGE, ''), 200),
                          ' (' || COALESCE(ROWS_REJECTED, 0) || ' rows rejected, ' || COALESCE(ROWS_WARNED, 0) || ' warned)') AS LINE
              FROM <% db %>.AUDIT.FRAMEWORK_RUN
             WHERE START_TS >= :P_SINCE AND STATUS <> 'SUCCESS'
            UNION ALL
            SELECT 2, '- file ' || SOURCE_FILE_NAME || ': ' || CHECK_STATUS
                   || IFF(CHECK_STATUS = 'HIGH_REJECT_RATE', ' (' || REJECT_PCT || ' % rejected)', '')
                   || IFF(CHECK_STATUS = 'SCHEMA_DRIFT', ' (new fields: ' || ARRAY_TO_STRING(NEW_JSON_FIELDS, ', ') || ')', '')
              FROM <% db %>.AUDIT.FILE_CHECK
             WHERE CHECKED_TS >= :P_SINCE AND CHECK_STATUS <> 'OK'
            UNION ALL
            SELECT 3, '- expected file ' || FEED_ID || ' / ' || MARKET_CODE || ' / ' || FILE_DATE || ': ' || STATUS
                   || IFF(FIRST_ERROR IS NOT NULL, ' (' || LEFT(FIRST_ERROR, 150) || ')', '')
              FROM <% db %>.AUDIT.FILE_ARRIVAL
             WHERE LAST_CHECKED_TS >= :P_SINCE AND STATUS IN ('MISSING', 'LATE', 'EMPTY', 'LOAD_FAILED')
           );

    -- 2b. tasks that failed in this run (TASK_HISTORY wants a TIMESTAMP_LTZ: epoch of the UTC time)
    BEGIN
        SELECT COUNT(*), LISTAGG('- task ' || NAME || ' FAILED: ' || LEFT(COALESCE(ERROR_MESSAGE, ''), 200), '\n')
          INTO :n_tasks, :task_lines
          FROM TABLE(<% db %>.INFORMATION_SCHEMA.TASK_HISTORY(
                   SCHEDULED_TIME_RANGE_START => TO_TIMESTAMP_LTZ(DATE_PART(EPOCH_SECOND, :P_SINCE)),
                   RESULT_LIMIT => 1000))
         WHERE STATE = 'FAILED' AND DATABASE_NAME = '<% db %>' AND SCHEMA_NAME = 'FRAMEWORK';
    EXCEPTION
        WHEN OTHER THEN
            n_tasks := 0;
            task_lines := NULL;
    END;

    n_problems := n_data + n_tasks;
    IF (n_problems = 0) THEN
        RETURN OBJECT_CONSTRUCT('problems', 0, 'emailed', FALSE, 'arrivals', arrivals);
    END IF;

    -- 3. one email for the whole run, and a row in the log book
    body := 'RideLake (<% db %>) found ' || n_problems || ' problem(s) in the pipeline run that started at '
            || TO_VARCHAR(P_SINCE, 'YYYY-MM-DD HH24:MI') || ' UTC.' || CHR(10) || CHR(10)
            || COALESCE(task_lines || CHR(10), '') || COALESCE(data_lines, '') || CHR(10) || CHR(10)
            || 'Details: <% db %>.AUDIT.FRAMEWORK_RUN, AUDIT.FILE_CHECK, AUDIT.FILE_ARRIVAL, QUARANTINE.REJECTED_ROW'
            || CHR(10) || 'Or: python ridelake.py snowflake tasks';
    IF (send_email) THEN
        BEGIN
            CALL SYSTEM$SEND_SNOWFLAKE_NOTIFICATION(
                SNOWFLAKE.NOTIFICATION.TEXT_PLAIN(:body),
                SNOWFLAKE.NOTIFICATION.INTEGRATION('RIDELAKE_EMAIL_INT'));
            emailed := TRUE;
        EXCEPTION
            WHEN OTHER THEN
                email_error := SQLERRM;
        END;
    END IF;
    INSERT INTO <% db %>.OPS.ALERT_LOG (ALERT_TS, RUN_SINCE_TS, PROBLEM_COUNT, MESSAGE, EMAILED, EMAIL_ERROR)
    VALUES (SYSDATE(), :P_SINCE, :n_problems, :body, :emailed, :email_error);

    RETURN OBJECT_CONSTRUCT('problems', n_problems, 'emailed', emailed, 'email_error', email_error,
                            'arrivals', arrivals);
END;
$$;

-- ---------------------------------------------------------------- access
GRANT USAGE  ON SCHEMA <% db %>.OPS                     TO ROLE RL_ENGINEER;
GRANT SELECT ON TABLE  <% db %>.OPS.ALERT_LOG           TO ROLE RL_ENGINEER;
