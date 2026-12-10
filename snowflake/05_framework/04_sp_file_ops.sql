/* =============================================================================
   RideLake | 05_framework/04_sp_file_ops.sql
   Two file-level tools for problems the row-level framework cannot see.

   SP_CHECK_FILE_ARRIVAL(<file date>)          "did every file we expect for that day arrive?"
       CALL RIDELAKE_DEV.FRAMEWORK.SP_CHECK_FILE_ARRIVAL('2026-12-04');
     Expected files = every active feed x every market in CFG_FILE_FEED.EXPECTED_MARKETS.
     Actual files   = COPY_HISTORY of each feed's RAW table (what Snowpipe loaded, last 14 days).
     Result per (feed, market, day) in AUDIT.FILE_ARRIVAL:
       RECEIVED     loaded, with rows
       MISSING      nothing loaded yet                       -> alert, chase the vendor
       LATE         loaded, but an earlier check found it MISSING (it came after the alert)
       EMPTY        loaded, 0 rows (0-byte file)               -> ask the vendor to resend
       LOAD_FAILED  Snowpipe rejected the file (ON_ERROR = SKIP_FILE) -> FIRST_ERROR says why
     Run it again any time: the rows are updated (MERGE), MISSING -> LATE when the file arrives.

   SP_RELOAD_FILE(<full S3 key>)               "the vendor resent a corrected file, same name"
       CALL RIDELAKE_DEV.FRAMEWORK.SP_RELOAD_FILE('transitplus/trips/fl/2026-12-02/transitplus_trips_fl_20261202.csv');
     Snowpipe remembers file NAMES (load history, 14 days) and silently skips a name it has
     already loaded, even when the content changed. This runs the pipe's own COPY statement
     for that one file with FORCE = TRUE. The new rows land in RAW, the stream picks them up,
     and the next SP_RUN_FEED updates SILVER (MERGE: changed rows by ROW_HASH).

   Variable: <% db %>. Run as RL_RIDELAKE_ADMIN.
   ============================================================================= */

USE ROLE RL_RIDELAKE_ADMIN;

-- ============================================================================ arrival check
CREATE OR REPLACE PROCEDURE <% db %>.FRAMEWORK.SP_CHECK_FILE_ARRIVAL(P_FILE_DATE DATE)
RETURNS VARIANT
LANGUAGE SQL
COMMENT = 'RideLake: expected vendor files of one delivery day vs COPY_HISTORY -> AUDIT.FILE_ARRIVAL'
EXECUTE AS OWNER
AS
$$
DECLARE
    v_union   VARCHAR;
    v_sql     VARCHAR;
    v_result  VARIANT;
BEGIN
    -- 1) one COPY_HISTORY query per feed, glued with UNION ALL (it is a per-table function).
    --    The market and the day come from the path: .../<market>/<yyyy-mm-dd>/<file>
    SELECT LISTAGG(
             'SELECT ''' || FEED_ID || ''' AS FEED_ID, '
          || 'UPPER(REGEXP_SUBSTR(FILE_NAME, ''([A-Za-z]{2})/[0-9]{4}-[0-9]{2}-[0-9]{2}/'', 1, 1, ''e'', 1)) AS MARKET_CODE, '
          || 'TRY_TO_DATE(REGEXP_SUBSTR(FILE_NAME, ''/([0-9]{4}-[0-9]{2}-[0-9]{2})/'', 1, 1, ''e'', 1)) AS FILE_DATE, '
          || 'FILE_NAME, ROW_COUNT, STATUS, FIRST_ERROR_MESSAGE, LAST_LOAD_TIME '
          || 'FROM TABLE(<% db %>.INFORMATION_SCHEMA.COPY_HISTORY(TABLE_NAME => ''<% db %>.RAW.' || RAW_TABLE || ''', '
          || 'START_TIME => DATEADD(DAY, -14, CURRENT_TIMESTAMP())))', ' UNION ALL ')
      INTO :v_union
      FROM <% db %>.CONFIG.CFG_FILE_FEED
     WHERE IS_ACTIVE AND EXPECTED_MARKETS IS NOT NULL;

    v_sql := 'CREATE OR REPLACE TEMPORARY TABLE <% db %>.STAGING.TMP_COPY_HISTORY AS ' || v_union;
    EXECUTE IMMEDIATE :v_sql;

    -- 2) expected (feed x market) for the day, matched with the latest load of that file
    MERGE INTO <% db %>.AUDIT.FILE_ARRIVAL t
    USING (
        WITH expected AS (
            SELECT f.FEED_ID, TRIM(m.VALUE)::VARCHAR AS MARKET_CODE
              FROM <% db %>.CONFIG.CFG_FILE_FEED f,
                   TABLE(SPLIT_TO_TABLE(f.EXPECTED_MARKETS, ',')) m
             WHERE f.IS_ACTIVE AND f.EXPECTED_MARKETS IS NOT NULL
        ), loaded AS (
            SELECT * FROM <% db %>.STAGING.TMP_COPY_HISTORY
             WHERE FILE_DATE = :P_FILE_DATE
            QUALIFY ROW_NUMBER() OVER (PARTITION BY FEED_ID, MARKET_CODE ORDER BY LAST_LOAD_TIME DESC) = 1
        )
        SELECT e.FEED_ID, e.MARKET_CODE, :P_FILE_DATE AS FILE_DATE,
               l.FILE_NAME, l.ROW_COUNT, l.STATUS AS LOAD_STATUS, l.FIRST_ERROR_MESSAGE,
               l.LAST_LOAD_TIME::TIMESTAMP_NTZ AS LOADED_TS,
               CASE WHEN l.FILE_NAME IS NULL               THEN 'MISSING'
                    WHEN UPPER(l.STATUS) <> 'LOADED'        THEN 'LOAD_FAILED'
                    WHEN COALESCE(l.ROW_COUNT, 0) = 0       THEN 'EMPTY'
                    ELSE 'RECEIVED' END AS FOUND_STATUS
          FROM expected e
          LEFT JOIN loaded l ON l.FEED_ID = e.FEED_ID AND l.MARKET_CODE = e.MARKET_CODE
    ) s
    ON t.FEED_ID = s.FEED_ID AND t.MARKET_CODE = s.MARKET_CODE AND t.FILE_DATE = s.FILE_DATE
    WHEN MATCHED THEN UPDATE SET
         STATUS           = IFF(s.FOUND_STATUS = 'RECEIVED' AND t.FIRST_MISSING_TS IS NOT NULL, 'LATE', s.FOUND_STATUS),
         FILE_NAME        = s.FILE_NAME,
         ROWS_LOADED      = s.ROW_COUNT,
         LOAD_STATUS      = s.LOAD_STATUS,
         FIRST_ERROR      = s.FIRST_ERROR_MESSAGE,
         LOADED_TS        = s.LOADED_TS,
         FIRST_MISSING_TS = IFF(s.FOUND_STATUS = 'MISSING', COALESCE(t.FIRST_MISSING_TS, SYSDATE()), t.FIRST_MISSING_TS),
         LAST_CHECKED_TS  = SYSDATE()
    WHEN NOT MATCHED THEN INSERT
         (FEED_ID, MARKET_CODE, FILE_DATE, STATUS, FILE_NAME, ROWS_LOADED, LOAD_STATUS, FIRST_ERROR,
          LOADED_TS, FIRST_MISSING_TS, LAST_CHECKED_TS)
         VALUES (s.FEED_ID, s.MARKET_CODE, s.FILE_DATE, s.FOUND_STATUS, s.FILE_NAME, s.ROW_COUNT, s.LOAD_STATUS,
                 s.FIRST_ERROR_MESSAGE, s.LOADED_TS, IFF(s.FOUND_STATUS = 'MISSING', SYSDATE(), NULL), SYSDATE());

    -- 3) summary: counts per status + the files that need attention
    SELECT OBJECT_CONSTRUCT(
             'file_date', :P_FILE_DATE,
             'expected',  COUNT(*),
             'received',  COUNT_IF(STATUS = 'RECEIVED'),
             'late',      COUNT_IF(STATUS = 'LATE'),
             'missing',   COUNT_IF(STATUS = 'MISSING'),
             'empty',     COUNT_IF(STATUS = 'EMPTY'),
             'load_failed', COUNT_IF(STATUS = 'LOAD_FAILED'),
             'problems',  ARRAY_AGG(IFF(STATUS = 'RECEIVED', NULL,
                                        OBJECT_CONSTRUCT('feed', FEED_ID, 'market', MARKET_CODE, 'status', STATUS,
                                                         'error', FIRST_ERROR))))
      INTO :v_result
      FROM <% db %>.AUDIT.FILE_ARRIVAL
     WHERE FILE_DATE = :P_FILE_DATE;
    RETURN v_result;
END;
$$;

-- ============================================================================ forced reload
CREATE OR REPLACE PROCEDURE <% db %>.FRAMEWORK.SP_RELOAD_FILE(P_SOURCE_FILE_NAME VARCHAR)
RETURNS VARIANT
LANGUAGE SQL
COMMENT = 'RideLake: reload one vendor file that Snowpipe skipped (same name resent): pipe COPY with FORCE = TRUE'
EXECUTE AS OWNER
AS
$$
DECLARE
    v_vendor    VARCHAR;
    v_feed_type VARCHAR;
    v_raw_table VARCHAR;
    v_pipe      VARCHAR;
    v_ddl       VARCHAR;
    v_rel_path  VARCHAR;
    v_copy      VARCHAR;
    v_result    VARIANT;
    feed_not_found EXCEPTION (-20002, 'No active feed for this path: expected <vendor>/<feed>/<market>/<date>/<file>');
BEGIN
    -- 1) which feed? counted from the END of the path, so an environment prefix (prod/) does not matter:
    --    [prefix/]<vendor>/<feed>/<market>/<date>/<file>
    v_vendor    := UPPER(SPLIT_PART(P_SOURCE_FILE_NAME, '/', -5));
    v_feed_type := UPPER(SPLIT_PART(P_SOURCE_FILE_NAME, '/', -4));
    SELECT MAX(RAW_TABLE) INTO :v_raw_table
      FROM <% db %>.CONFIG.CFG_FILE_FEED
     WHERE VENDOR_CODE = :v_vendor AND FEED_TYPE = :v_feed_type AND IS_ACTIVE;
    IF (v_raw_table IS NULL) THEN
        RAISE feed_not_found;
    END IF;

    -- 2) the pipe's own COPY statement (same columns, same file format, same stage)
    v_pipe := '<% db %>.LANDING.PIPE_' || v_raw_table;
    SELECT GET_DDL('PIPE', :v_pipe) INTO :v_ddl;
    v_copy := RTRIM(TRIM(SUBSTR(v_ddl, POSITION('COPY INTO' IN UPPER(v_ddl)))), ';');

    -- 3) only this file (path relative to the pipe's stage folder <vendor>/<feed>/), FORCE = TRUE
    v_rel_path := SPLIT_PART(P_SOURCE_FILE_NAME, '/', -3) || '/' || SPLIT_PART(P_SOURCE_FILE_NAME, '/', -2) || '/' || SPLIT_PART(P_SOURCE_FILE_NAME, '/', -1);
    v_copy := REGEXP_REPLACE(v_copy, '(FILE_FORMAT\\s*=)', 'FILES = (''' || v_rel_path || ''') \\1', 1, 1, 'i')
           || ' FORCE = TRUE';
    EXECUTE IMMEDIATE :v_copy;

    SELECT OBJECT_CONSTRUCT('file', :P_SOURCE_FILE_NAME, 'raw_table', :v_raw_table,
                            'status', MAX("status"), 'rows_loaded', SUM("rows_loaded"),
                            'first_error', MAX("first_error"))
      INTO :v_result
      FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()));
    RETURN v_result;
END;
$$;

-- ============================================================================ recent arrivals
-- Called by the last task of the task graph: run the arrival check for every delivery day
-- whose files the framework processed in the last 24 hours (the day is in the file path).
CREATE OR REPLACE PROCEDURE <% db %>.FRAMEWORK.SP_CHECK_RECENT_ARRIVALS()
RETURNS VARIANT
LANGUAGE SQL
COMMENT = 'RideLake: SP_CHECK_FILE_ARRIVAL for each delivery day processed in the last 24 hours'
EXECUTE AS OWNER
AS
$$
DECLARE
    results ARRAY DEFAULT ARRAY_CONSTRUCT();
    days CURSOR FOR
        SELECT DISTINCT TRY_TO_DATE(REGEXP_SUBSTR(SOURCE_FILE_NAME, '/([0-9]{4}-[0-9]{2}-[0-9]{2})/', 1, 1, 'e', 1)) AS FILE_DATE
          FROM <% db %>.AUDIT.FILE_CHECK
         WHERE CHECKED_TS >= DATEADD(HOUR, -24, SYSDATE())
           AND FEED_ID IN (SELECT FEED_ID FROM <% db %>.CONFIG.CFG_FILE_FEED WHERE EXPECTED_MARKETS IS NOT NULL)
         ORDER BY FILE_DATE;
BEGIN
    FOR d IN days DO
        LET file_date DATE := d.FILE_DATE;
        IF (file_date IS NOT NULL) THEN
            CALL <% db %>.FRAMEWORK.SP_CHECK_FILE_ARRIVAL(:file_date);
            LET res VARIANT := (SELECT $1 FROM TABLE(RESULT_SCAN(LAST_QUERY_ID())));
            results := ARRAY_APPEND(results, res);
        END IF;
    END FOR;
    RETURN results;
END;
$$;

-- ---------------------------------------------------------------- access
-- the arrival check runs on a schedule (pipeline); a forced reload is an engineer decision
GRANT USAGE ON PROCEDURE <% db %>.FRAMEWORK.SP_CHECK_FILE_ARRIVAL(DATE) TO ROLE RL_PIPELINE;
GRANT USAGE ON PROCEDURE <% db %>.FRAMEWORK.SP_CHECK_FILE_ARRIVAL(DATE) TO ROLE RL_ENGINEER;
GRANT USAGE ON PROCEDURE <% db %>.FRAMEWORK.SP_RELOAD_FILE(VARCHAR)     TO ROLE RL_ENGINEER;
GRANT SELECT ON ALL TABLES IN SCHEMA <% db %>.AUDIT TO ROLE RL_ENGINEER;
GRANT USAGE ON PROCEDURE <% db %>.FRAMEWORK.SP_CHECK_RECENT_ARRIVALS()  TO ROLE RL_PIPELINE;
