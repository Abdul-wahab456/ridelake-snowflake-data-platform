/* =============================================================================
   RideLake | 05_framework/01_audit_quarantine_tables.sql
   Where the framework writes down what it did.

     AUDIT.FRAMEWORK_RUN      one row per run of one feed: rows read / rejected / inserted ...
                              ("the log book": did it work, how much, how long, what failed)
     AUDIT.FILE_CHECK         one row per vendor file seen in a run: data rows, trailer count,
                              reject rate, new JSON fields (schema drift)
     AUDIT.FILE_ARRIVAL       one row per expected file per day: RECEIVED / LATE / MISSING / EMPTY / LOAD_FAILED
     QUARANTINE.REJECTED_ROW  one row per (bad row x failed rule): which file, which line,
                              which rule, the bad value and all source values
                              ("the rejected tray": nothing bad reaches SILVER, nothing is lost)

   Plain Snowflake tables (not Iceberg): they are operational logs, not shared data.
   Variable: <% db %>. Run as RL_RIDELAKE_ADMIN. Safe to re-run.
   ============================================================================= */

USE ROLE RL_RIDELAKE_ADMIN;

-- ---------------------------------------------------------------- run log
CREATE TABLE IF NOT EXISTS <% db %>.AUDIT.FRAMEWORK_RUN (
    RUN_ID              VARCHAR       NOT NULL,   -- unique id of this run (UUID)
    BATCH_ID            VARCHAR       NOT NULL,   -- written on every SILVER / RAW row it touched
    FEED_ID             VARCHAR       NOT NULL,
    TARGET_TABLE        VARCHAR,
    STATUS              VARCHAR       NOT NULL,   -- SUCCESS | SUCCESS_WITH_WARNINGS (schema drift) | SUCCESS_WITH_REJECTS | FAILED
    FILES_PROCESSED     NUMBER,                   -- vendor files in this run
    FILES_FAILED_CHECK  NUMBER,                   -- files whose CHECK_STATUS is not OK (FILE_CHECK)
    ROWS_READ           NUMBER,                   -- data rows taken from the stream
    ROWS_REJECTED       NUMBER,                   -- sent to QUARANTINE (failed a REJECT rule)
    ROWS_WARNED         NUMBER,                   -- kept, but failed a WARN rule
    ROWS_DUPLICATE      NUMBER,                   -- same business key twice in the run: older copy skipped
    ROWS_INSERTED       NUMBER,                   -- new rows in SILVER
    ROWS_UPDATED        NUMBER,                   -- existing SILVER rows that really changed
    ROWS_UNCHANGED      NUMBER,                   -- already in SILVER with identical values
    START_TS            TIMESTAMP_NTZ,
    END_TS              TIMESTAMP_NTZ,
    ERROR_STEP          VARCHAR,                  -- FAILED only: the step that broke
    ERROR_MESSAGE       VARCHAR
) COMMENT = 'RideLake: one row per framework run of one feed';

-- ---------------------------------------------------------------- file checks
CREATE TABLE IF NOT EXISTS <% db %>.AUDIT.FILE_CHECK (
    RUN_ID              VARCHAR       NOT NULL,
    BATCH_ID            VARCHAR       NOT NULL,
    FEED_ID             VARCHAR       NOT NULL,
    SOURCE_FILE_NAME    VARCHAR       NOT NULL,
    RAW_LOAD_TS         TIMESTAMP_NTZ,            -- when Snowpipe loaded the file
    DATA_ROWS           NUMBER,                   -- data lines in the file (trailer not counted)
    TRAILER_ROW_COUNT   NUMBER,                   -- what the TRAILER line says (TransitPlus only)
    CHECK_STATUS        VARCHAR,                  -- OK | TRAILER_MISMATCH | TRAILER_MISSING | HIGH_REJECT_RATE | SCHEMA_DRIFT
    ROWS_REJECTED       NUMBER,                   -- data lines of this file with a REJECT rule
    REJECT_PCT          NUMBER(5,2),              -- above CFG_FILE_FEED.MAX_REJECT_PCT -> HIGH_REJECT_RATE
    JSON_KEYS           ARRAY,                    -- JSON feeds: top-level fields present in the file
    NEW_JSON_FIELDS     ARRAY,                    -- JSON feeds: fields never seen before for this feed (schema drift)
    CHECKED_TS          TIMESTAMP_NTZ
) COMMENT = 'RideLake: one row per vendor file per framework run: trailer, reject rate, schema drift';
-- upgrade for databases created before these columns existed (no-op otherwise)
ALTER TABLE <% db %>.AUDIT.FILE_CHECK ADD COLUMN IF NOT EXISTS ROWS_REJECTED   NUMBER;
ALTER TABLE <% db %>.AUDIT.FILE_CHECK ADD COLUMN IF NOT EXISTS REJECT_PCT      NUMBER(5,2);
ALTER TABLE <% db %>.AUDIT.FILE_CHECK ADD COLUMN IF NOT EXISTS JSON_KEYS       ARRAY;
ALTER TABLE <% db %>.AUDIT.FILE_CHECK ADD COLUMN IF NOT EXISTS NEW_JSON_FIELDS ARRAY;

-- ---------------------------------------------------------------- file arrivals
-- Filled by SP_CHECK_FILE_ARRIVAL(<file date>) from COPY_HISTORY: did every expected file
-- (feed x market x day) arrive, and did it load? Catches what never reaches RAW.
CREATE TABLE IF NOT EXISTS <% db %>.AUDIT.FILE_ARRIVAL (
    FEED_ID             VARCHAR       NOT NULL,
    MARKET_CODE         VARCHAR       NOT NULL,
    FILE_DATE           DATE          NOT NULL,   -- the delivery date in the S3 path
    STATUS              VARCHAR       NOT NULL,   -- RECEIVED | LATE | MISSING | EMPTY | LOAD_FAILED
    FILE_NAME           VARCHAR,
    ROWS_LOADED         NUMBER,
    LOAD_STATUS         VARCHAR,                  -- COPY_HISTORY status: Loaded / Load failed / ...
    FIRST_ERROR         VARCHAR,
    LOADED_TS           TIMESTAMP_NTZ,
    FIRST_MISSING_TS    TIMESTAMP_NTZ,            -- first check that found it missing (-> LATE when it arrives)
    LAST_CHECKED_TS     TIMESTAMP_NTZ
) COMMENT = 'RideLake: expected vendor files per day and whether they arrived and loaded';

-- ---------------------------------------------------------------- rejected rows
CREATE TABLE IF NOT EXISTS <% db %>.QUARANTINE.REJECTED_ROW (
    RUN_ID              VARCHAR       NOT NULL,
    BATCH_ID            VARCHAR       NOT NULL,
    FEED_ID             VARCHAR       NOT NULL,
    TARGET_TABLE        VARCHAR,                  -- SILVER table it did not reach
    SOURCE_FILE_NAME    VARCHAR,                  -- the vendor file ...
    SOURCE_ROW_NUM      NUMBER,                   -- ... and line, to send back to the vendor
    RULE_ID             VARCHAR,                  -- CFG_DQ_RULE id, or FW_KEY_NOT_NULL / FW_TRAILER_MISMATCH
    RULE_TYPE           VARCHAR,
    COLUMN_NAME         VARCHAR,
    RULE_DESCRIPTION    VARCHAR,
    FAILED_VALUE        VARCHAR,                  -- the source value that broke the rule
    SOURCE_VALUES       OBJECT,                   -- every source value of the row, as received
    REJECTED_TS         TIMESTAMP_NTZ,
    RESOLUTION_STATUS   VARCHAR       DEFAULT 'OPEN'   -- OPEN | SENT_TO_VENDOR | FIXED | IGNORED
) COMMENT = 'RideLake: rows that failed a REJECT rule, one row per failed rule';

-- ---------------------------------------------------------------- access
-- engineers read the logs; the pipeline only runs the procedures (they run with the
-- owner's rights, so RL_PIPELINE needs no direct write access to these tables)
GRANT USAGE  ON SCHEMA <% db %>.AUDIT      TO ROLE RL_ENGINEER;
GRANT USAGE  ON SCHEMA <% db %>.QUARANTINE TO ROLE RL_ENGINEER;
GRANT SELECT ON ALL TABLES IN SCHEMA <% db %>.AUDIT      TO ROLE RL_ENGINEER;
GRANT SELECT ON ALL TABLES IN SCHEMA <% db %>.QUARANTINE TO ROLE RL_ENGINEER;
