/* =============================================================================
   RideLake | 03_raw/01_raw_tables.sql
   RAW tables: vendor data exactly as received, one table per vendor feed.
   Every source column is VARCHAR on purpose: bad dates, negative miles or unknown codes still
   LOAD, and the framework's DQ rules catch them later (a typed table would reject the file).
   CareWheels JSON is kept whole in a VARIANT column and flattened by the framework.
   TransitPlus trailer rows (TRIP_ID = 'TRAILER') are loaded too; SP_VALIDATE_TRAILER checks them.
   Variable: <% db %> (RIDELAKE_DEV / RIDELAKE_PROD). Run as RL_RIDELAKE_ADMIN. Safe to re-run.
   ============================================================================= */

USE ROLE RL_RIDELAKE_ADMIN;

-- Swiftride trips (FF_CSV_HEADER)
CREATE TABLE IF NOT EXISTS <% db %>.RAW.SWIFTRIDE_TRIPS (
    TRIP_ID                VARCHAR,
    LEG_NO                 VARCHAR,
    MEMBER_ID              VARCHAR,
    MEMBER_NAME            VARCHAR,
    MEMBER_DOB             VARCHAR,
    MEMBER_PHONE           VARCHAR,
    TRIP_DATE              VARCHAR,
    PICKUP_TIME            VARCHAR,
    DROPOFF_TIME           VARCHAR,
    PICKUP_ADDRESS         VARCHAR,
    DROPOFF_ADDRESS        VARCHAR,
    MODE                   VARCHAR,
    MILES                  VARCHAR,
    STATUS                 VARCHAR,
    SOURCE_FILE_NAME       VARCHAR,          -- file path inside the stage
    SOURCE_ROW_NUM         NUMBER,           -- row number inside the file
    LOAD_TS                TIMESTAMP_LTZ,    -- when Snowpipe loaded the row
    BATCH_ID               NUMBER,           -- set later by the framework run
    UPDATED_TS             TIMESTAMP_LTZ     -- set later when the framework touches the row
)
COMMENT = 'RideLake RAW: Swiftride trips (FF_CSV_HEADER)';

-- Swiftride invoices (FF_CSV_HEADER)
CREATE TABLE IF NOT EXISTS <% db %>.RAW.SWIFTRIDE_INVOICES (
    INVOICE_ID             VARCHAR,
    TRIP_ID                VARCHAR,
    BILLED_AMOUNT          VARCHAR,
    BILLING_DATE           VARCHAR,
    SOURCE_FILE_NAME       VARCHAR,          -- file path inside the stage
    SOURCE_ROW_NUM         NUMBER,           -- row number inside the file
    LOAD_TS                TIMESTAMP_LTZ,    -- when Snowpipe loaded the row
    BATCH_ID               NUMBER,           -- set later by the framework run
    UPDATED_TS             TIMESTAMP_LTZ     -- set later when the framework touches the row
)
COMMENT = 'RideLake RAW: Swiftride invoices (FF_CSV_HEADER)';

-- Swiftride complaints (FF_CSV_HEADER)
CREATE TABLE IF NOT EXISTS <% db %>.RAW.SWIFTRIDE_COMPLAINTS (
    COMPLAINT_ID           VARCHAR,
    TRIP_ID                VARCHAR,
    COMPLAINT_DATE         VARCHAR,
    DESCRIPTION            VARCHAR,
    SOURCE_FILE_NAME       VARCHAR,          -- file path inside the stage
    SOURCE_ROW_NUM         NUMBER,           -- row number inside the file
    LOAD_TS                TIMESTAMP_LTZ,    -- when Snowpipe loaded the row
    BATCH_ID               NUMBER,           -- set later by the framework run
    UPDATED_TS             TIMESTAMP_LTZ     -- set later when the framework touches the row
)
COMMENT = 'RideLake RAW: Swiftride complaints (FF_CSV_HEADER)';

-- Medmove trips (FF_PIPE_NOHEADER)
CREATE TABLE IF NOT EXISTS <% db %>.RAW.MEDMOVE_TRIPS (
    MEMBER_ID              VARCHAR,
    TRIP_ID                VARCHAR,
    LEG_NO                 VARCHAR,
    SERVICE_DATE           VARCHAR,
    PICKUP_TIME            VARCHAR,
    DROPOFF_TIME           VARCHAR,
    MODE                   VARCHAR,
    STATUS                 VARCHAR,
    MILES                  VARCHAR,
    MEMBER_LAST_NAME       VARCHAR,
    MEMBER_FIRST_NAME      VARCHAR,
    MEMBER_DOB             VARCHAR,
    MEMBER_PHONE           VARCHAR,
    PICKUP_ADDRESS         VARCHAR,
    DROPOFF_ADDRESS        VARCHAR,
    SOURCE_FILE_NAME       VARCHAR,          -- file path inside the stage
    SOURCE_ROW_NUM         NUMBER,           -- row number inside the file
    LOAD_TS                TIMESTAMP_LTZ,    -- when Snowpipe loaded the row
    BATCH_ID               NUMBER,           -- set later by the framework run
    UPDATED_TS             TIMESTAMP_LTZ     -- set later when the framework touches the row
)
COMMENT = 'RideLake RAW: Medmove trips (FF_PIPE_NOHEADER)';

-- Medmove invoices (FF_PIPE_NOHEADER)
CREATE TABLE IF NOT EXISTS <% db %>.RAW.MEDMOVE_INVOICES (
    INVOICE_ID             VARCHAR,
    TRIP_ID                VARCHAR,
    BILL_DATE              VARCHAR,
    AMOUNT                 VARCHAR,
    SOURCE_FILE_NAME       VARCHAR,          -- file path inside the stage
    SOURCE_ROW_NUM         NUMBER,           -- row number inside the file
    LOAD_TS                TIMESTAMP_LTZ,    -- when Snowpipe loaded the row
    BATCH_ID               NUMBER,           -- set later by the framework run
    UPDATED_TS             TIMESTAMP_LTZ     -- set later when the framework touches the row
)
COMMENT = 'RideLake RAW: Medmove invoices (FF_PIPE_NOHEADER)';

-- Medmove complaints (FF_PIPE_NOHEADER)
CREATE TABLE IF NOT EXISTS <% db %>.RAW.MEDMOVE_COMPLAINTS (
    COMPLAINT_ID           VARCHAR,
    COMPLAINT_DATE         VARCHAR,
    TRIP_ID                VARCHAR,
    DESCRIPTION            VARCHAR,
    SOURCE_FILE_NAME       VARCHAR,          -- file path inside the stage
    SOURCE_ROW_NUM         NUMBER,           -- row number inside the file
    LOAD_TS                TIMESTAMP_LTZ,    -- when Snowpipe loaded the row
    BATCH_ID               NUMBER,           -- set later by the framework run
    UPDATED_TS             TIMESTAMP_LTZ     -- set later when the framework touches the row
)
COMMENT = 'RideLake RAW: Medmove complaints (FF_PIPE_NOHEADER)';

-- Carewheels trips (FF_JSON)
CREATE TABLE IF NOT EXISTS <% db %>.RAW.CAREWHEELS_TRIPS (
    RAW_DATA               VARIANT,          -- one JSON object per line (NDJSON)
    SOURCE_FILE_NAME       VARCHAR,          -- file path inside the stage
    SOURCE_ROW_NUM         NUMBER,           -- row number inside the file
    LOAD_TS                TIMESTAMP_LTZ,    -- when Snowpipe loaded the row
    BATCH_ID               NUMBER,           -- set later by the framework run
    UPDATED_TS             TIMESTAMP_LTZ     -- set later when the framework touches the row
)
COMMENT = 'RideLake RAW: Carewheels trips (FF_JSON)';

-- Carewheels invoices (FF_JSON)
CREATE TABLE IF NOT EXISTS <% db %>.RAW.CAREWHEELS_INVOICES (
    RAW_DATA               VARIANT,          -- one JSON object per line (NDJSON)
    SOURCE_FILE_NAME       VARCHAR,          -- file path inside the stage
    SOURCE_ROW_NUM         NUMBER,           -- row number inside the file
    LOAD_TS                TIMESTAMP_LTZ,    -- when Snowpipe loaded the row
    BATCH_ID               NUMBER,           -- set later by the framework run
    UPDATED_TS             TIMESTAMP_LTZ     -- set later when the framework touches the row
)
COMMENT = 'RideLake RAW: Carewheels invoices (FF_JSON)';

-- Carewheels complaints (FF_JSON)
CREATE TABLE IF NOT EXISTS <% db %>.RAW.CAREWHEELS_COMPLAINTS (
    RAW_DATA               VARIANT,          -- one JSON object per line (NDJSON)
    SOURCE_FILE_NAME       VARCHAR,          -- file path inside the stage
    SOURCE_ROW_NUM         NUMBER,           -- row number inside the file
    LOAD_TS                TIMESTAMP_LTZ,    -- when Snowpipe loaded the row
    BATCH_ID               NUMBER,           -- set later by the framework run
    UPDATED_TS             TIMESTAMP_LTZ     -- set later when the framework touches the row
)
COMMENT = 'RideLake RAW: Carewheels complaints (FF_JSON)';

-- Transitplus trips (FF_CSV_TRAILER)
CREATE TABLE IF NOT EXISTS <% db %>.RAW.TRANSITPLUS_TRIPS (
    TRIP_ID                VARCHAR,
    LEG_NUMBER             VARCHAR,
    MEMBER_ID              VARCHAR,
    MEMBER_FULL_NAME       VARCHAR,
    DATE_OF_BIRTH          VARCHAR,
    PHONE                  VARCHAR,
    PICKUP_TS_UTC          VARCHAR,
    DROPOFF_TS_UTC         VARCHAR,
    PICKUP_ADDRESS         VARCHAR,
    DROPOFF_ADDRESS        VARCHAR,
    SERVICE_LEVEL          VARCHAR,
    DISTANCE_MILES         VARCHAR,
    TRIP_STATUS            VARCHAR,
    SOURCE_FILE_NAME       VARCHAR,          -- file path inside the stage
    SOURCE_ROW_NUM         NUMBER,           -- row number inside the file
    LOAD_TS                TIMESTAMP_LTZ,    -- when Snowpipe loaded the row
    BATCH_ID               NUMBER,           -- set later by the framework run
    UPDATED_TS             TIMESTAMP_LTZ     -- set later when the framework touches the row
)
COMMENT = 'RideLake RAW: Transitplus trips (FF_CSV_TRAILER)';

-- Transitplus invoices (FF_CSV_TRAILER)
CREATE TABLE IF NOT EXISTS <% db %>.RAW.TRANSITPLUS_INVOICES (
    INVOICE_ID             VARCHAR,
    TRIP_ID                VARCHAR,
    BILLED_AMOUNT          VARCHAR,
    BILLING_DATE           VARCHAR,
    SOURCE_FILE_NAME       VARCHAR,          -- file path inside the stage
    SOURCE_ROW_NUM         NUMBER,           -- row number inside the file
    LOAD_TS                TIMESTAMP_LTZ,    -- when Snowpipe loaded the row
    BATCH_ID               NUMBER,           -- set later by the framework run
    UPDATED_TS             TIMESTAMP_LTZ     -- set later when the framework touches the row
)
COMMENT = 'RideLake RAW: Transitplus invoices (FF_CSV_TRAILER)';

-- Transitplus complaints (FF_CSV_TRAILER)
CREATE TABLE IF NOT EXISTS <% db %>.RAW.TRANSITPLUS_COMPLAINTS (
    COMPLAINT_ID           VARCHAR,
    TRIP_ID                VARCHAR,
    COMPLAINT_TS_UTC       VARCHAR,
    DESCRIPTION            VARCHAR,
    SOURCE_FILE_NAME       VARCHAR,          -- file path inside the stage
    SOURCE_ROW_NUM         NUMBER,           -- row number inside the file
    LOAD_TS                TIMESTAMP_LTZ,    -- when Snowpipe loaded the row
    BATCH_ID               NUMBER,           -- set later by the framework run
    UPDATED_TS             TIMESTAMP_LTZ     -- set later when the framework touches the row
)
COMMENT = 'RideLake RAW: Transitplus complaints (FF_CSV_TRAILER)';

-- vendor fleet reference file
CREATE TABLE IF NOT EXISTS <% db %>.RAW.REFERENCE_FLEET (
    VENDOR_CODE            VARCHAR,
    VENDOR_NAME            VARCHAR,
    VEHICLE_TYPE           VARCHAR,
    VEHICLE_COUNT          VARCHAR,
    MARKETS_SERVED         VARCHAR,
    SOURCE_FILE_NAME       VARCHAR,          -- file path inside the stage
    SOURCE_ROW_NUM         NUMBER,           -- row number inside the file
    LOAD_TS                TIMESTAMP_LTZ,    -- when Snowpipe loaded the row
    BATCH_ID               NUMBER,           -- set later by the framework run
    UPDATED_TS             TIMESTAMP_LTZ     -- set later when the framework touches the row
)
COMMENT = 'RideLake RAW: vendor fleet reference file';

