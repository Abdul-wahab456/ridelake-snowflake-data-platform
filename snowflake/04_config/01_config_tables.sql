/* =============================================================================
   RideLake | 04_config/01_config_tables.sql
   The metadata that drives the RAW -> SILVER framework. The framework has ONE generic
   procedure; everything that differs between vendors and feeds lives here as rows:

     CFG_VENDOR       who sends files, and how their times are expressed
     CFG_MARKET       states and their time zones (local time -> UTC)
     CFG_FILE_FEED    one row per feed: RAW table, stream, SILVER target, business key, trailer
     CFG_COLUMN_MAP   one row per SILVER column per feed: source expression + conversion rule
     CFG_CODE_MAP     vendor codes -> standard codes (CMP -> COMPLETED)
     CFG_DQ_RULE      data quality checks: REJECT (to QUARANTINE) or WARN (keep, log)

   New vendor = new rows here (02_config_data.sql), no new code.
   Variable: <% db %>. Run as RL_RIDELAKE_ADMIN. Safe to re-run.
   ============================================================================= */

USE ROLE RL_RIDELAKE_ADMIN;
USE SCHEMA <% db %>.CONFIG;

-- ---------------------------------------------------------------- vendors
CREATE TABLE IF NOT EXISTS CFG_VENDOR (
    VENDOR_CODE     VARCHAR      NOT NULL,   -- SWIFTRIDE ... also REFERENCE for shared files
    VENDOR_NAME     VARCHAR      NOT NULL,
    FILE_FORMAT     VARCHAR,                 -- the LANDING file format it uses (FF_*)
    TIME_BASIS      VARCHAR,                 -- LOCAL (market time, no offset) | OFFSET (ISO with offset) | UTC
    ONBOARDED_DATE  DATE,
    IS_ACTIVE       BOOLEAN      DEFAULT TRUE,
    UPDATED_TS      TIMESTAMP_NTZ DEFAULT SYSDATE(),
    CONSTRAINT PK_CFG_VENDOR PRIMARY KEY (VENDOR_CODE)
) COMMENT = 'RideLake config: vendors that send files';

-- ---------------------------------------------------------------- markets
CREATE TABLE IF NOT EXISTS CFG_MARKET (
    MARKET_CODE     VARCHAR      NOT NULL,   -- TX, FL, GA, OH, AZ
    STATE_NAME      VARCHAR      NOT NULL,
    TIME_ZONE       VARCHAR      NOT NULL,   -- IANA name, used by CONVERT_TIMEZONE
    IS_ACTIVE       BOOLEAN      DEFAULT TRUE,
    UPDATED_TS      TIMESTAMP_NTZ DEFAULT SYSDATE(),
    CONSTRAINT PK_CFG_MARKET PRIMARY KEY (MARKET_CODE)
) COMMENT = 'RideLake config: markets (US states) and their time zones';

-- ---------------------------------------------------------------- feeds
CREATE TABLE IF NOT EXISTS CFG_FILE_FEED (
    FEED_ID               VARCHAR  NOT NULL,  -- same name as the RAW table: SWIFTRIDE_TRIPS
    VENDOR_CODE           VARCHAR  NOT NULL,
    FEED_TYPE             VARCHAR  NOT NULL,  -- TRIPS | INVOICES | COMPLAINTS | FLEET
    RAW_TABLE             VARCHAR  NOT NULL,  -- RAW.<table>
    STREAM_NAME           VARCHAR  NOT NULL,  -- RAW.<stream> the framework consumes
    TARGET_TABLE          VARCHAR  NOT NULL,  -- SILVER.<table>
    FLATTEN_PATH          VARCHAR,            -- JSON array to explode, one SILVER row per element (alias l),
                                              -- e.g. RAW_DATA:legs; NULL for flat files
    BUSINESS_KEY          VARCHAR  NOT NULL,  -- comma list of SILVER columns that identify a row
    HAS_TRAILER           BOOLEAN  DEFAULT FALSE,
    TRAILER_MARKER_COLUMN VARCHAR,            -- RAW column that holds 'TRAILER'
    TRAILER_COUNT_COLUMN  VARCHAR,            -- RAW column that holds the row count
    EXPECTED_MARKETS      VARCHAR,            -- comma list: one file per market per day (missing-file check)
    MAX_REJECT_PCT        NUMBER(5,2) DEFAULT 25,  -- more rejected rows than this in one file = file looks broken
    IS_ACTIVE             BOOLEAN  DEFAULT TRUE,
    DESCRIPTION           VARCHAR,
    UPDATED_TS            TIMESTAMP_NTZ DEFAULT SYSDATE(),
    CONSTRAINT PK_CFG_FILE_FEED PRIMARY KEY (FEED_ID),
    CONSTRAINT FK_FEED_VENDOR   FOREIGN KEY (VENDOR_CODE) REFERENCES CFG_VENDOR (VENDOR_CODE)
) COMMENT = 'RideLake config: one row per vendor feed (RAW table -> SILVER table)';
-- upgrade: databases created before this column existed get it here (no-op otherwise)
ALTER TABLE CFG_FILE_FEED ADD COLUMN IF NOT EXISTS MAX_REJECT_PCT NUMBER(5,2);   -- no DEFAULT here: Snowflake refuses it when the column exists; NULL = 25 in SP_RUN_FEED

-- ---------------------------------------------------------------- column mapping
CREATE TABLE IF NOT EXISTS CFG_COLUMN_MAP (
    FEED_ID           VARCHAR  NOT NULL,
    TARGET_COLUMN     VARCHAR  NOT NULL,   -- SILVER column
    COLUMN_ORDER      INTEGER  NOT NULL,
    SOURCE_EXPRESSION VARCHAR  NOT NULL,   -- SQL returning the source TEXT; s = RAW row, l = flattened leg,
                                           -- m = CFG_MARKET row of the file's market
    CONVERSION_RULE   VARCHAR  NOT NULL,   -- see the list below
    CONVERSION_ARG    VARCHAR,             -- format / precision / code type, depending on the rule
    DESCRIPTION       VARCHAR,
    UPDATED_TS        TIMESTAMP_NTZ DEFAULT SYSDATE(),
    CONSTRAINT PK_CFG_COLUMN_MAP PRIMARY KEY (FEED_ID, TARGET_COLUMN),
    CONSTRAINT FK_MAP_FEED       FOREIGN KEY (FEED_ID) REFERENCES CFG_FILE_FEED (FEED_ID)
) COMMENT = 'RideLake config: how each SILVER column is built from RAW. Conversion rules:
 TEXT          trimmed text, empty -> NULL
 INTEGER       TRY_TO_NUMBER(value)
 DECIMAL       TRY_TO_DECIMAL(value, p, s)            arg = "p,s"
 DATE          TRY_TO_DATE(value, format)             arg = format
 TS_LOCAL      market local time -> UTC               arg = format
 TS_UTC        already UTC                            arg = format
 TS_OFFSET     ISO 8601 with offset -> UTC
 PHONE         digits only
 CODE          vendor code -> standard (CFG_CODE_MAP)  arg = code type';

-- ---------------------------------------------------------------- code mapping
CREATE TABLE IF NOT EXISTS CFG_CODE_MAP (
    CODE_TYPE      VARCHAR  NOT NULL,   -- TRIP_STATUS | TRIP_MODE
    VENDOR_CODE    VARCHAR  NOT NULL,
    SOURCE_CODE    VARCHAR  NOT NULL,   -- exactly as the vendor sends it
    STANDARD_CODE  VARCHAR  NOT NULL,   -- COMPLETED, NO_SHOW, ...
    UPDATED_TS     TIMESTAMP_NTZ DEFAULT SYSDATE(),
    CONSTRAINT PK_CFG_CODE_MAP PRIMARY KEY (CODE_TYPE, VENDOR_CODE, SOURCE_CODE)
) COMMENT = 'RideLake config: vendor code -> standard code. An unmapped code fails a CODE_MAPPED rule.';

-- ---------------------------------------------------------------- data quality rules
CREATE TABLE IF NOT EXISTS CFG_DQ_RULE (
    RULE_ID        VARCHAR  NOT NULL,   -- DQ_TRIP_001
    TARGET_TABLE   VARCHAR  NOT NULL,   -- SILVER table the rule protects
    FEED_ID        VARCHAR,             -- NULL = every feed into TARGET_TABLE
    RULE_TYPE      VARCHAR  NOT NULL,   -- NOT_NULL | VALID_FORMAT | CODE_MAPPED | MIN_VALUE | EXPRESSION
    COLUMN_NAME    VARCHAR,             -- SILVER column checked
    RULE_ARG       VARCHAR,             -- MIN_VALUE: the minimum; EXPRESSION: SQL that must be TRUE
    SEVERITY       VARCHAR  NOT NULL,   -- REJECT (row to QUARANTINE) | WARN (row kept, issue logged)
    IS_ACTIVE      BOOLEAN  DEFAULT TRUE,
    DESCRIPTION    VARCHAR,
    UPDATED_TS     TIMESTAMP_NTZ DEFAULT SYSDATE(),
    CONSTRAINT PK_CFG_DQ_RULE PRIMARY KEY (RULE_ID)
) COMMENT = 'RideLake config: data quality rules.
 NOT_NULL      the converted value is NULL
 VALID_FORMAT  the source had a value but the conversion failed (bad date / number)
 CODE_MAPPED   the source code is not in CFG_CODE_MAP
 MIN_VALUE     the converted value is below RULE_ARG
 EXPRESSION    RULE_ARG (SQL over SILVER columns) is not TRUE';

-- ---------------------------------------------------------------- access
-- config is changed through Git (02_config_data.sql), so everyone else only reads it
GRANT USAGE  ON SCHEMA <% db %>.CONFIG                     TO ROLE RL_PIPELINE;
GRANT USAGE  ON SCHEMA <% db %>.CONFIG                     TO ROLE RL_ENGINEER;
GRANT SELECT ON ALL TABLES    IN SCHEMA <% db %>.CONFIG    TO ROLE RL_PIPELINE;
GRANT SELECT ON ALL TABLES    IN SCHEMA <% db %>.CONFIG    TO ROLE RL_ENGINEER;
GRANT SELECT ON FUTURE TABLES IN SCHEMA <% db %>.CONFIG    TO ROLE RL_PIPELINE;
GRANT SELECT ON FUTURE TABLES IN SCHEMA <% db %>.CONFIG    TO ROLE RL_ENGINEER;
