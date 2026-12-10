/* =============================================================================
   RideLake | 06_silver/01_silver_tables.sql
   SILVER: one clean, standard table per business entity, whatever vendor sent it.
   Built as Snowflake-managed APACHE ICEBERG tables:
     CATALOG = 'SNOWFLAKE'          Snowflake is the catalog (knows which files form the table)
     EXTERNAL_VOLUME                the data + metadata files go to YOUR bucket s3://ridelake-iceberg1/
     BASE_LOCATION                  the folder inside that bucket
   So Snowflake reads and writes them like any table, and outside engines (DuckDB, Spark,
   PyIceberg) can read the same Parquet files later.

   Columns:
     business columns  = TARGET_COLUMN values in CONFIG.CFG_COLUMN_MAP, now properly typed
     framework columns = filled by the framework (lineage, change detection, DQ warnings)
   Iceberg types: timestamps must be TIMESTAMP_NTZ(6); whole numbers use NUMBER(10,0) / NUMBER(19,0).

   Variable: <% db %>. Run as RL_RIDELAKE_ADMIN. Safe to re-run (IF NOT EXISTS).
   ============================================================================= */

USE ROLE RL_RIDELAKE_ADMIN;
USE SCHEMA <% db %>.SILVER;

-- ---------------------------------------------------------------- TRIP: one row per trip leg
CREATE ICEBERG TABLE IF NOT EXISTS TRIP (
    VENDOR_CODE         VARCHAR          NOT NULL,
    MARKET_CODE         VARCHAR          NOT NULL,
    TRIP_ID             VARCHAR          NOT NULL,
    LEG_NO              NUMBER(10,0)     NOT NULL,
    MEMBER_ID           VARCHAR,
    MEMBER_FIRST_NAME   VARCHAR,
    MEMBER_LAST_NAME    VARCHAR,
    MEMBER_DOB          DATE,
    MEMBER_PHONE        VARCHAR,                    -- digits only
    SERVICE_DATE        DATE,                       -- local date of the trip in its market
    PICKUP_TS_UTC       TIMESTAMP_NTZ(6),
    DROPOFF_TS_UTC      TIMESTAMP_NTZ(6),
    PICKUP_ADDRESS      VARCHAR,
    DROPOFF_ADDRESS     VARCHAR,
    MODE_CODE           VARCHAR,                    -- AMBULATORY | WHEELCHAIR | STRETCHER
    STATUS_CODE         VARCHAR,                    -- COMPLETED | NO_SHOW | CANCELLED
    MILES               NUMBER(8,2),
    DRIVER_ID           VARCHAR,                    -- CareWheels only, from batch 3 (schema drift)
    -- framework columns
    ROW_HASH            VARCHAR,                    -- hash of the business columns: did a resend change anything?
    DQ_WARNINGS         VARCHAR,                    -- WARN rules this row failed (kept anyway)
    SOURCE_FILE_NAME    VARCHAR,                    -- lineage back to the vendor file ...
    SOURCE_ROW_NUM      NUMBER(19,0),               -- ... and its line
    RAW_LOAD_TS         TIMESTAMP_NTZ(6),           -- when Snowpipe loaded it into RAW
    BATCH_ID            VARCHAR,                    -- framework run that wrote it
    INSERTED_TS         TIMESTAMP_NTZ(6),
    UPDATED_TS          TIMESTAMP_NTZ(6)
)
CATALOG = 'SNOWFLAKE'
EXTERNAL_VOLUME = 'RIDELAKE_ICEBERG_VOL'
BASE_LOCATION = '<% db %>/silver/trip'
COMMENT = 'RideLake SILVER: trip legs from all vendors. Key: VENDOR_CODE, TRIP_ID, LEG_NO';

-- ---------------------------------------------------------------- INVOICE
CREATE ICEBERG TABLE IF NOT EXISTS INVOICE (
    VENDOR_CODE         VARCHAR          NOT NULL,
    MARKET_CODE         VARCHAR          NOT NULL,
    INVOICE_ID          VARCHAR          NOT NULL,
    TRIP_ID             VARCHAR,
    BILLED_AMOUNT       NUMBER(10,2),
    CURRENCY_CODE       VARCHAR,
    BILLING_DATE        DATE,
    ROW_HASH            VARCHAR,
    DQ_WARNINGS         VARCHAR,
    SOURCE_FILE_NAME    VARCHAR,
    SOURCE_ROW_NUM      NUMBER(19,0),
    RAW_LOAD_TS         TIMESTAMP_NTZ(6),
    BATCH_ID            VARCHAR,
    INSERTED_TS         TIMESTAMP_NTZ(6),
    UPDATED_TS          TIMESTAMP_NTZ(6)
)
CATALOG = 'SNOWFLAKE'
EXTERNAL_VOLUME = 'RIDELAKE_ICEBERG_VOL'
BASE_LOCATION = '<% db %>/silver/invoice'
COMMENT = 'RideLake SILVER: invoices from all vendors. Key: VENDOR_CODE, INVOICE_ID';

-- ---------------------------------------------------------------- COMPLAINT
CREATE ICEBERG TABLE IF NOT EXISTS COMPLAINT (
    VENDOR_CODE         VARCHAR          NOT NULL,
    MARKET_CODE         VARCHAR          NOT NULL,
    COMPLAINT_ID        VARCHAR          NOT NULL,
    TRIP_ID             VARCHAR,
    COMPLAINT_DATE      DATE,                       -- local date
    COMPLAINT_TS_UTC    TIMESTAMP_NTZ(6),           -- only CareWheels and TransitPlus send a time
    DESCRIPTION         VARCHAR,                    -- free text: Cortex AI classifies it later
    ROW_HASH            VARCHAR,
    DQ_WARNINGS         VARCHAR,
    SOURCE_FILE_NAME    VARCHAR,
    SOURCE_ROW_NUM      NUMBER(19,0),
    RAW_LOAD_TS         TIMESTAMP_NTZ(6),
    BATCH_ID            VARCHAR,
    INSERTED_TS         TIMESTAMP_NTZ(6),
    UPDATED_TS          TIMESTAMP_NTZ(6)
)
CATALOG = 'SNOWFLAKE'
EXTERNAL_VOLUME = 'RIDELAKE_ICEBERG_VOL'
BASE_LOCATION = '<% db %>/silver/complaint'
COMMENT = 'RideLake SILVER: member complaints from all vendors. Key: VENDOR_CODE, COMPLAINT_ID';

-- ---------------------------------------------------------------- VENDOR_FLEET
CREATE ICEBERG TABLE IF NOT EXISTS VENDOR_FLEET (
    VENDOR_CODE         VARCHAR          NOT NULL,
    VENDOR_NAME         VARCHAR,
    VEHICLE_TYPE        VARCHAR          NOT NULL,  -- SEDAN | WHEELCHAIR_VAN | STRETCHER_VAN
    VEHICLE_COUNT       NUMBER(10,0),
    MARKETS_SERVED      VARCHAR,                    -- e.g. TX;FL
    ROW_HASH            VARCHAR,
    DQ_WARNINGS         VARCHAR,
    SOURCE_FILE_NAME    VARCHAR,
    SOURCE_ROW_NUM      NUMBER(19,0),
    RAW_LOAD_TS         TIMESTAMP_NTZ(6),
    BATCH_ID            VARCHAR,
    INSERTED_TS         TIMESTAMP_NTZ(6),
    UPDATED_TS          TIMESTAMP_NTZ(6)
)
CATALOG = 'SNOWFLAKE'
EXTERNAL_VOLUME = 'RIDELAKE_ICEBERG_VOL'
BASE_LOCATION = '<% db %>/silver/vendor_fleet'
COMMENT = 'RideLake SILVER: vehicles per vendor (shared reference file). Key: VENDOR_CODE, VEHICLE_TYPE';

-- ---------------------------------------------------------------- access
-- SILVER is MANAGED ACCESS: only RL_RIDELAKE_ADMIN (the owner) can grant.
-- The pipeline writes SILVER; engineers read it. Analysts never read SILVER directly:
-- they get masked GOLD views later (SILVER has member names, birth dates, phones).
GRANT USAGE ON SCHEMA <% db %>.SILVER TO ROLE RL_PIPELINE;
GRANT USAGE ON SCHEMA <% db %>.SILVER TO ROLE RL_ENGINEER;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL ICEBERG TABLES    IN SCHEMA <% db %>.SILVER TO ROLE RL_PIPELINE;
GRANT SELECT, INSERT, UPDATE, DELETE ON FUTURE ICEBERG TABLES IN SCHEMA <% db %>.SILVER TO ROLE RL_PIPELINE;
GRANT SELECT ON ALL ICEBERG TABLES    IN SCHEMA <% db %>.SILVER TO ROLE RL_ENGINEER;
GRANT SELECT ON FUTURE ICEBERG TABLES IN SCHEMA <% db %>.SILVER TO ROLE RL_ENGINEER;

SHOW ICEBERG TABLES IN SCHEMA <% db %>.SILVER;
