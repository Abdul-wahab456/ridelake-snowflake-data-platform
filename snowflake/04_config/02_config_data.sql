/* =============================================================================
   RideLake | 04_config/02_config_data.sql
   The configuration itself. This file is the source of truth: change a row here, commit,
   and redeploy (python ridelake.py snowflake config). MERGE makes it safe to re-run:
   existing rows are updated, new rows inserted. To retire a row set IS_ACTIVE = FALSE
   instead of deleting it, so history stays explainable.

   $$...$$ is a Snowflake string literal that needs no escaping, handy for SQL expressions.
   In SOURCE_EXPRESSION:  s = the RAW row,  l = one element of FLATTEN_PATH (CareWheels legs),
                          m = the CFG_MARKET row of the file's market.
   Variable: <% db %>. Run as RL_RIDELAKE_ADMIN.
   ============================================================================= */

USE ROLE RL_RIDELAKE_ADMIN;
USE SCHEMA <% db %>.CONFIG;

-- =============================================================== CFG_VENDOR
MERGE INTO CFG_VENDOR t
USING (SELECT * FROM (VALUES
    ('SWIFTRIDE',   'SwiftRide Health',     'FF_CSV_HEADER',    'LOCAL',  '2026-12-01'),
    ('MEDMOVE',     'MedMove Transit',      'FF_PIPE_NOHEADER', 'LOCAL',  '2026-12-01'),
    ('CAREWHEELS',  'CareWheels',           'FF_JSON',          'OFFSET', '2026-12-01'),
    ('TRANSITPLUS', 'TransitPlus NEMT',     'FF_CSV_TRAILER',   'UTC',    '2026-12-01'),
    ('REFERENCE',   'Shared reference data','FF_CSV_HEADER',    NULL,     '2026-12-01')
  ) AS v (VENDOR_CODE, VENDOR_NAME, FILE_FORMAT, TIME_BASIS, ONBOARDED_DATE)) s
ON t.VENDOR_CODE = s.VENDOR_CODE
WHEN MATCHED THEN UPDATE SET VENDOR_NAME = s.VENDOR_NAME, FILE_FORMAT = s.FILE_FORMAT,
     TIME_BASIS = s.TIME_BASIS, ONBOARDED_DATE = s.ONBOARDED_DATE, UPDATED_TS = SYSDATE()
WHEN NOT MATCHED THEN INSERT (VENDOR_CODE, VENDOR_NAME, FILE_FORMAT, TIME_BASIS, ONBOARDED_DATE)
     VALUES (s.VENDOR_CODE, s.VENDOR_NAME, s.FILE_FORMAT, s.TIME_BASIS, s.ONBOARDED_DATE);

-- =============================================================== CFG_MARKET
MERGE INTO CFG_MARKET t
USING (SELECT * FROM (VALUES
    ('TX', 'Texas',    'America/Chicago'),
    ('FL', 'Florida',  'America/New_York'),
    ('GA', 'Georgia',  'America/New_York'),
    ('OH', 'Ohio',     'America/New_York'),
    ('AZ', 'Arizona',  'America/Phoenix')       -- no daylight saving time
  ) AS v (MARKET_CODE, STATE_NAME, TIME_ZONE)) s
ON t.MARKET_CODE = s.MARKET_CODE
WHEN MATCHED THEN UPDATE SET STATE_NAME = s.STATE_NAME, TIME_ZONE = s.TIME_ZONE, UPDATED_TS = SYSDATE()
WHEN NOT MATCHED THEN INSERT (MARKET_CODE, STATE_NAME, TIME_ZONE) VALUES (s.MARKET_CODE, s.STATE_NAME, s.TIME_ZONE);

-- =============================================================== CFG_FILE_FEED
MERGE INTO CFG_FILE_FEED t
USING (SELECT * FROM (VALUES
 -- feed_id               vendor         type          target          flatten path     business key                   trailer marker / count          markets
 ('SWIFTRIDE_TRIPS',       'SWIFTRIDE',   'TRIPS',      'TRIP',         NULL,            'VENDOR_CODE,TRIP_ID,LEG_NO',  FALSE, NULL,           NULL,           'TX,FL'),
 ('SWIFTRIDE_INVOICES',    'SWIFTRIDE',   'INVOICES',   'INVOICE',      NULL,            'VENDOR_CODE,INVOICE_ID',      FALSE, NULL,           NULL,           'TX,FL'),
 ('SWIFTRIDE_COMPLAINTS',  'SWIFTRIDE',   'COMPLAINTS', 'COMPLAINT',    NULL,            'VENDOR_CODE,COMPLAINT_ID',    FALSE, NULL,           NULL,           'TX,FL'),
 ('MEDMOVE_TRIPS',         'MEDMOVE',     'TRIPS',      'TRIP',         NULL,            'VENDOR_CODE,TRIP_ID,LEG_NO',  FALSE, NULL,           NULL,           'GA,OH'),
 ('MEDMOVE_INVOICES',      'MEDMOVE',     'INVOICES',   'INVOICE',      NULL,            'VENDOR_CODE,INVOICE_ID',      FALSE, NULL,           NULL,           'GA,OH'),
 ('MEDMOVE_COMPLAINTS',    'MEDMOVE',     'COMPLAINTS', 'COMPLAINT',    NULL,            'VENDOR_CODE,COMPLAINT_ID',    FALSE, NULL,           NULL,           'GA,OH'),
 ('CAREWHEELS_TRIPS',      'CAREWHEELS',  'TRIPS',      'TRIP',         'RAW_DATA:legs', 'VENDOR_CODE,TRIP_ID,LEG_NO',  FALSE, NULL,           NULL,           'AZ,TX'),
 ('CAREWHEELS_INVOICES',   'CAREWHEELS',  'INVOICES',   'INVOICE',      NULL,            'VENDOR_CODE,INVOICE_ID',      FALSE, NULL,           NULL,           'AZ,TX'),
 ('CAREWHEELS_COMPLAINTS', 'CAREWHEELS',  'COMPLAINTS', 'COMPLAINT',    NULL,            'VENDOR_CODE,COMPLAINT_ID',    FALSE, NULL,           NULL,           'AZ,TX'),
 ('TRANSITPLUS_TRIPS',     'TRANSITPLUS', 'TRIPS',      'TRIP',         NULL,            'VENDOR_CODE,TRIP_ID,LEG_NO',  TRUE,  'TRIP_ID',      'LEG_NUMBER',   'FL,GA,OH'),
 ('TRANSITPLUS_INVOICES',  'TRANSITPLUS', 'INVOICES',   'INVOICE',      NULL,            'VENDOR_CODE,INVOICE_ID',      TRUE,  'INVOICE_ID',   'TRIP_ID',      'FL,GA,OH'),
 ('TRANSITPLUS_COMPLAINTS','TRANSITPLUS', 'COMPLAINTS', 'COMPLAINT',    NULL,            'VENDOR_CODE,COMPLAINT_ID',    TRUE,  'COMPLAINT_ID', 'TRIP_ID',      'FL,GA,OH'),
 ('REFERENCE_FLEET',       'REFERENCE',   'FLEET',      'VENDOR_FLEET', NULL,            'VENDOR_CODE,VEHICLE_TYPE',    FALSE, NULL,           NULL,           NULL)
  ) AS v (FEED_ID, VENDOR_CODE, FEED_TYPE, TARGET_TABLE, FLATTEN_PATH, BUSINESS_KEY,
          HAS_TRAILER, TRAILER_MARKER_COLUMN, TRAILER_COUNT_COLUMN, EXPECTED_MARKETS)) s
ON t.FEED_ID = s.FEED_ID
WHEN MATCHED THEN UPDATE SET
     VENDOR_CODE = s.VENDOR_CODE, FEED_TYPE = s.FEED_TYPE,
     RAW_TABLE = s.FEED_ID, STREAM_NAME = 'STRM_' || s.FEED_ID, TARGET_TABLE = s.TARGET_TABLE,
     FLATTEN_PATH = s.FLATTEN_PATH, BUSINESS_KEY = s.BUSINESS_KEY, HAS_TRAILER = s.HAS_TRAILER,
     TRAILER_MARKER_COLUMN = s.TRAILER_MARKER_COLUMN, TRAILER_COUNT_COLUMN = s.TRAILER_COUNT_COLUMN,
     EXPECTED_MARKETS = s.EXPECTED_MARKETS, UPDATED_TS = SYSDATE()
WHEN NOT MATCHED THEN INSERT (FEED_ID, VENDOR_CODE, FEED_TYPE, RAW_TABLE, STREAM_NAME, TARGET_TABLE, FLATTEN_PATH,
     BUSINESS_KEY, HAS_TRAILER, TRAILER_MARKER_COLUMN, TRAILER_COUNT_COLUMN, EXPECTED_MARKETS)
     VALUES (s.FEED_ID, s.VENDOR_CODE, s.FEED_TYPE, s.FEED_ID, 'STRM_' || s.FEED_ID, s.TARGET_TABLE, s.FLATTEN_PATH,
     s.BUSINESS_KEY, s.HAS_TRAILER, s.TRAILER_MARKER_COLUMN, s.TRAILER_COUNT_COLUMN, s.EXPECTED_MARKETS);

-- =============================================================== CFG_CODE_MAP
MERGE INTO CFG_CODE_MAP t
USING (SELECT * FROM (VALUES
    ('TRIP_STATUS', 'SWIFTRIDE',   'CMP',            'COMPLETED'),
    ('TRIP_STATUS', 'SWIFTRIDE',   'NS',             'NO_SHOW'),
    ('TRIP_STATUS', 'SWIFTRIDE',   'CXL',            'CANCELLED'),
    ('TRIP_STATUS', 'MEDMOVE',     'COMP',           'COMPLETED'),
    ('TRIP_STATUS', 'MEDMOVE',     'NOSH',           'NO_SHOW'),
    ('TRIP_STATUS', 'MEDMOVE',     'CANC',           'CANCELLED'),
    ('TRIP_STATUS', 'CAREWHEELS',  'COMPLETED',      'COMPLETED'),
    ('TRIP_STATUS', 'CAREWHEELS',  'MEMBER_NO_SHOW', 'NO_SHOW'),
    ('TRIP_STATUS', 'CAREWHEELS',  'CANCELLED',      'CANCELLED'),
    ('TRIP_STATUS', 'TRANSITPLUS', 'Completed',      'COMPLETED'),
    ('TRIP_STATUS', 'TRANSITPLUS', 'No Show',        'NO_SHOW'),
    ('TRIP_STATUS', 'TRANSITPLUS', 'Cancelled',      'CANCELLED'),
    ('TRIP_MODE',   'SWIFTRIDE',   'AMB',            'AMBULATORY'),
    ('TRIP_MODE',   'SWIFTRIDE',   'WC',             'WHEELCHAIR'),
    ('TRIP_MODE',   'SWIFTRIDE',   'STR',            'STRETCHER'),
    ('TRIP_MODE',   'MEDMOVE',     'A',              'AMBULATORY'),
    ('TRIP_MODE',   'MEDMOVE',     'W',              'WHEELCHAIR'),
    ('TRIP_MODE',   'MEDMOVE',     'S',              'STRETCHER'),
    ('TRIP_MODE',   'CAREWHEELS',  'AMBULATORY',     'AMBULATORY'),
    ('TRIP_MODE',   'CAREWHEELS',  'WHEELCHAIR',     'WHEELCHAIR'),
    ('TRIP_MODE',   'CAREWHEELS',  'STRETCHER',      'STRETCHER'),
    ('TRIP_MODE',   'TRANSITPLUS', 'Ambulatory',     'AMBULATORY'),
    ('TRIP_MODE',   'TRANSITPLUS', 'Wheelchair',     'WHEELCHAIR'),
    ('TRIP_MODE',   'TRANSITPLUS', 'Stretcher',      'STRETCHER')
  ) AS v (CODE_TYPE, VENDOR_CODE, SOURCE_CODE, STANDARD_CODE)) s
ON t.CODE_TYPE = s.CODE_TYPE AND t.VENDOR_CODE = s.VENDOR_CODE AND t.SOURCE_CODE = s.SOURCE_CODE
WHEN MATCHED THEN UPDATE SET STANDARD_CODE = s.STANDARD_CODE, UPDATED_TS = SYSDATE()
WHEN NOT MATCHED THEN INSERT (CODE_TYPE, VENDOR_CODE, SOURCE_CODE, STANDARD_CODE)
     VALUES (s.CODE_TYPE, s.VENDOR_CODE, s.SOURCE_CODE, s.STANDARD_CODE);

-- =============================================================== CFG_COLUMN_MAP
-- Every feed maps VENDOR_CODE (a constant) and MARKET_CODE (3rd folder of the S3 key:
-- swiftride/trips/fl/2026-12-01/... -> FL) so the procedure never hard-codes them.
MERGE INTO CFG_COLUMN_MAP t
USING (SELECT * FROM (VALUES
 -- ---------------------------------------------------------- SwiftRide trips (CSV, local time)
 ('SWIFTRIDE_TRIPS',  'VENDOR_CODE',        1, $$'SWIFTRIDE'$$,                                    'TEXT',     NULL),
 ('SWIFTRIDE_TRIPS',  'MARKET_CODE',        2, $$UPPER(SPLIT_PART(s.SOURCE_FILE_NAME, '/', -3))$$,  'TEXT',     NULL),
 ('SWIFTRIDE_TRIPS',  'TRIP_ID',            3, $$s.TRIP_ID$$,                                      'TEXT',     NULL),
 ('SWIFTRIDE_TRIPS',  'LEG_NO',             4, $$s.LEG_NO$$,                                       'INTEGER',  NULL),
 ('SWIFTRIDE_TRIPS',  'MEMBER_ID',          5, $$s.MEMBER_ID$$,                                    'TEXT',     NULL),
 ('SWIFTRIDE_TRIPS',  'MEMBER_FIRST_NAME',  6, $$SPLIT_PART(s.MEMBER_NAME, ' ', 1)$$,              'TEXT',     NULL),
 ('SWIFTRIDE_TRIPS',  'MEMBER_LAST_NAME',   7, $$SUBSTR(s.MEMBER_NAME, POSITION(' ' IN s.MEMBER_NAME) + 1)$$, 'TEXT', NULL),
 ('SWIFTRIDE_TRIPS',  'MEMBER_DOB',         8, $$s.MEMBER_DOB$$,                                   'DATE',     'MM/DD/YYYY'),
 ('SWIFTRIDE_TRIPS',  'MEMBER_PHONE',       9, $$s.MEMBER_PHONE$$,                                 'PHONE',    NULL),
 ('SWIFTRIDE_TRIPS',  'SERVICE_DATE',      10, $$s.TRIP_DATE$$,                                    'DATE',     'MM/DD/YYYY'),
 ('SWIFTRIDE_TRIPS',  'PICKUP_TS_UTC',     11, $$s.TRIP_DATE || ' ' || s.PICKUP_TIME$$,            'TS_LOCAL', 'MM/DD/YYYY HH24:MI'),
 ('SWIFTRIDE_TRIPS',  'DROPOFF_TS_UTC',    12, $$s.TRIP_DATE || ' ' || s.DROPOFF_TIME$$,           'TS_LOCAL', 'MM/DD/YYYY HH24:MI'),
 ('SWIFTRIDE_TRIPS',  'PICKUP_ADDRESS',    13, $$s.PICKUP_ADDRESS$$,                               'TEXT',     NULL),
 ('SWIFTRIDE_TRIPS',  'DROPOFF_ADDRESS',   14, $$s.DROPOFF_ADDRESS$$,                              'TEXT',     NULL),
 ('SWIFTRIDE_TRIPS',  'MODE_CODE',         15, $$s.MODE$$,                                         'CODE',     'TRIP_MODE'),
 ('SWIFTRIDE_TRIPS',  'STATUS_CODE',       16, $$s.STATUS$$,                                       'CODE',     'TRIP_STATUS'),
 ('SWIFTRIDE_TRIPS',  'MILES',             17, $$s.MILES$$,                                        'DECIMAL',  '8,2'),
 -- ---------------------------------------------------------- MedMove trips (pipe, no header, local time)
 ('MEDMOVE_TRIPS',    'VENDOR_CODE',        1, $$'MEDMOVE'$$,                                      'TEXT',     NULL),
 ('MEDMOVE_TRIPS',    'MARKET_CODE',        2, $$UPPER(SPLIT_PART(s.SOURCE_FILE_NAME, '/', -3))$$,  'TEXT',     NULL),
 ('MEDMOVE_TRIPS',    'TRIP_ID',            3, $$s.TRIP_ID$$,                                      'TEXT',     NULL),
 ('MEDMOVE_TRIPS',    'LEG_NO',             4, $$s.LEG_NO$$,                                       'INTEGER',  NULL),
 ('MEDMOVE_TRIPS',    'MEMBER_ID',          5, $$s.MEMBER_ID$$,                                    'TEXT',     NULL),
 ('MEDMOVE_TRIPS',    'MEMBER_FIRST_NAME',  6, $$s.MEMBER_FIRST_NAME$$,                            'TEXT',     NULL),
 ('MEDMOVE_TRIPS',    'MEMBER_LAST_NAME',   7, $$s.MEMBER_LAST_NAME$$,                             'TEXT',     NULL),
 ('MEDMOVE_TRIPS',    'MEMBER_DOB',         8, $$s.MEMBER_DOB$$,                                   'DATE',     'YYYYMMDD'),
 ('MEDMOVE_TRIPS',    'MEMBER_PHONE',       9, $$s.MEMBER_PHONE$$,                                 'PHONE',    NULL),
 ('MEDMOVE_TRIPS',    'SERVICE_DATE',      10, $$s.SERVICE_DATE$$,                                 'DATE',     'YYYYMMDD'),
 ('MEDMOVE_TRIPS',    'PICKUP_TS_UTC',     11, $$s.SERVICE_DATE || s.PICKUP_TIME$$,                'TS_LOCAL', 'YYYYMMDDHH24MI'),
 ('MEDMOVE_TRIPS',    'DROPOFF_TS_UTC',    12, $$s.SERVICE_DATE || s.DROPOFF_TIME$$,               'TS_LOCAL', 'YYYYMMDDHH24MI'),
 ('MEDMOVE_TRIPS',    'PICKUP_ADDRESS',    13, $$s.PICKUP_ADDRESS$$,                               'TEXT',     NULL),
 ('MEDMOVE_TRIPS',    'DROPOFF_ADDRESS',   14, $$s.DROPOFF_ADDRESS$$,                              'TEXT',     NULL),
 ('MEDMOVE_TRIPS',    'MODE_CODE',         15, $$s.MODE$$,                                         'CODE',     'TRIP_MODE'),
 ('MEDMOVE_TRIPS',    'STATUS_CODE',       16, $$s.STATUS$$,                                       'CODE',     'TRIP_STATUS'),
 ('MEDMOVE_TRIPS',    'MILES',             17, $$s.MILES$$,                                        'DECIMAL',  '8,2'),
 -- ---------------------------------------------------------- CareWheels trips (JSON, one row per leg, times with offset)
 ('CAREWHEELS_TRIPS', 'VENDOR_CODE',        1, $$'CAREWHEELS'$$,                                   'TEXT',     NULL),
 ('CAREWHEELS_TRIPS', 'MARKET_CODE',        2, $$UPPER(SPLIT_PART(s.SOURCE_FILE_NAME, '/', -3))$$,  'TEXT',     NULL),
 ('CAREWHEELS_TRIPS', 'TRIP_ID',            3, $$s.RAW_DATA:tripId::STRING$$,                      'TEXT',     NULL),
 ('CAREWHEELS_TRIPS', 'LEG_NO',             4, $$l.value:legNumber::STRING$$,                      'INTEGER',  NULL),
 ('CAREWHEELS_TRIPS', 'MEMBER_ID',          5, $$s.RAW_DATA:member.memberId::STRING$$,             'TEXT',     NULL),
 ('CAREWHEELS_TRIPS', 'MEMBER_FIRST_NAME',  6, $$s.RAW_DATA:member.name.first::STRING$$,           'TEXT',     NULL),
 ('CAREWHEELS_TRIPS', 'MEMBER_LAST_NAME',   7, $$s.RAW_DATA:member.name.last::STRING$$,            'TEXT',     NULL),
 ('CAREWHEELS_TRIPS', 'MEMBER_DOB',         8, $$s.RAW_DATA:member.birthDate::STRING$$,            'DATE',     'YYYY-MM-DD'),
 ('CAREWHEELS_TRIPS', 'MEMBER_PHONE',       9, $$s.RAW_DATA:member.phone::STRING$$,                'PHONE',    NULL),
 ('CAREWHEELS_TRIPS', 'SERVICE_DATE',      10, $$LEFT(l.value:pickup.time::STRING, 10)$$,          'DATE',     'YYYY-MM-DD'),
 ('CAREWHEELS_TRIPS', 'PICKUP_TS_UTC',     11, $$l.value:pickup.time::STRING$$,                    'TS_OFFSET', NULL),
 ('CAREWHEELS_TRIPS', 'DROPOFF_TS_UTC',    12, $$l.value:dropoff.time::STRING$$,                   'TS_OFFSET', NULL),
 ('CAREWHEELS_TRIPS', 'PICKUP_ADDRESS',    13, $$l.value:pickup.address::STRING$$,                 'TEXT',     NULL),
 ('CAREWHEELS_TRIPS', 'DROPOFF_ADDRESS',   14, $$l.value:dropoff.address::STRING$$,                'TEXT',     NULL),
 ('CAREWHEELS_TRIPS', 'MODE_CODE',         15, $$s.RAW_DATA:serviceType::STRING$$,                 'CODE',     'TRIP_MODE'),
 ('CAREWHEELS_TRIPS', 'STATUS_CODE',       16, $$s.RAW_DATA:tripStatus::STRING$$,                  'CODE',     'TRIP_STATUS'),
 ('CAREWHEELS_TRIPS', 'MILES',             17, $$l.value:miles::STRING$$,                          'DECIMAL',  '8,2'),
 ('CAREWHEELS_TRIPS', 'DRIVER_ID',         18, $$s.RAW_DATA:driverId::STRING$$,                    'TEXT',     NULL),   -- new field from batch 3 (schema drift)
 -- ---------------------------------------------------------- TransitPlus trips (CSV + trailer, UTC)
 ('TRANSITPLUS_TRIPS','VENDOR_CODE',        1, $$'TRANSITPLUS'$$,                                  'TEXT',     NULL),
 ('TRANSITPLUS_TRIPS','MARKET_CODE',        2, $$UPPER(SPLIT_PART(s.SOURCE_FILE_NAME, '/', -3))$$,  'TEXT',     NULL),
 ('TRANSITPLUS_TRIPS','TRIP_ID',            3, $$s.TRIP_ID$$,                                      'TEXT',     NULL),
 ('TRANSITPLUS_TRIPS','LEG_NO',             4, $$s.LEG_NUMBER$$,                                   'INTEGER',  NULL),
 ('TRANSITPLUS_TRIPS','MEMBER_ID',          5, $$s.MEMBER_ID$$,                                    'TEXT',     NULL),
 ('TRANSITPLUS_TRIPS','MEMBER_FIRST_NAME',  6, $$SPLIT_PART(s.MEMBER_FULL_NAME, ',', 2)$$,         'TEXT',     NULL),   -- "Last, First"
 ('TRANSITPLUS_TRIPS','MEMBER_LAST_NAME',   7, $$SPLIT_PART(s.MEMBER_FULL_NAME, ',', 1)$$,         'TEXT',     NULL),
 ('TRANSITPLUS_TRIPS','MEMBER_DOB',         8, $$s.DATE_OF_BIRTH$$,                                'DATE',     'YYYY-MM-DD'),
 ('TRANSITPLUS_TRIPS','MEMBER_PHONE',       9, $$s.PHONE$$,                                        'PHONE',    NULL),
 ('TRANSITPLUS_TRIPS','SERVICE_DATE',      10, $$TO_VARCHAR(CONVERT_TIMEZONE('UTC', m.TIME_ZONE, TRY_TO_TIMESTAMP_NTZ(s.PICKUP_TS_UTC, 'YYYY-MM-DD HH24:MI:SS')), 'YYYY-MM-DD')$$, 'DATE', 'YYYY-MM-DD'),  -- local date of the UTC pickup
 ('TRANSITPLUS_TRIPS','PICKUP_TS_UTC',     11, $$s.PICKUP_TS_UTC$$,                                'TS_UTC',   'YYYY-MM-DD HH24:MI:SS'),
 ('TRANSITPLUS_TRIPS','DROPOFF_TS_UTC',    12, $$s.DROPOFF_TS_UTC$$,                               'TS_UTC',   'YYYY-MM-DD HH24:MI:SS'),
 ('TRANSITPLUS_TRIPS','PICKUP_ADDRESS',    13, $$s.PICKUP_ADDRESS$$,                               'TEXT',     NULL),
 ('TRANSITPLUS_TRIPS','DROPOFF_ADDRESS',   14, $$s.DROPOFF_ADDRESS$$,                              'TEXT',     NULL),
 ('TRANSITPLUS_TRIPS','MODE_CODE',         15, $$s.SERVICE_LEVEL$$,                                'CODE',     'TRIP_MODE'),
 ('TRANSITPLUS_TRIPS','STATUS_CODE',       16, $$s.TRIP_STATUS$$,                                  'CODE',     'TRIP_STATUS'),
 ('TRANSITPLUS_TRIPS','MILES',             17, $$s.DISTANCE_MILES$$,                               'DECIMAL',  '8,2'),
 -- ---------------------------------------------------------- invoices
 ('SWIFTRIDE_INVOICES',   'VENDOR_CODE',    1, $$'SWIFTRIDE'$$,                                    'TEXT',     NULL),
 ('SWIFTRIDE_INVOICES',   'MARKET_CODE',    2, $$UPPER(SPLIT_PART(s.SOURCE_FILE_NAME, '/', -3))$$,  'TEXT',     NULL),
 ('SWIFTRIDE_INVOICES',   'INVOICE_ID',     3, $$s.INVOICE_ID$$,                                   'TEXT',     NULL),
 ('SWIFTRIDE_INVOICES',   'TRIP_ID',        4, $$s.TRIP_ID$$,                                      'TEXT',     NULL),
 ('SWIFTRIDE_INVOICES',   'BILLED_AMOUNT',  5, $$s.BILLED_AMOUNT$$,                                'DECIMAL',  '10,2'),
 ('SWIFTRIDE_INVOICES',   'CURRENCY_CODE',  6, $$'USD'$$,                                          'TEXT',     NULL),
 ('SWIFTRIDE_INVOICES',   'BILLING_DATE',   7, $$s.BILLING_DATE$$,                                 'DATE',     'MM/DD/YYYY'),
 ('MEDMOVE_INVOICES',     'VENDOR_CODE',    1, $$'MEDMOVE'$$,                                      'TEXT',     NULL),
 ('MEDMOVE_INVOICES',     'MARKET_CODE',    2, $$UPPER(SPLIT_PART(s.SOURCE_FILE_NAME, '/', -3))$$,  'TEXT',     NULL),
 ('MEDMOVE_INVOICES',     'INVOICE_ID',     3, $$s.INVOICE_ID$$,                                   'TEXT',     NULL),
 ('MEDMOVE_INVOICES',     'TRIP_ID',        4, $$s.TRIP_ID$$,                                      'TEXT',     NULL),
 ('MEDMOVE_INVOICES',     'BILLED_AMOUNT',  5, $$s.AMOUNT$$,                                       'DECIMAL',  '10,2'),
 ('MEDMOVE_INVOICES',     'CURRENCY_CODE',  6, $$'USD'$$,                                          'TEXT',     NULL),
 ('MEDMOVE_INVOICES',     'BILLING_DATE',   7, $$s.BILL_DATE$$,                                    'DATE',     'YYYYMMDD'),
 ('CAREWHEELS_INVOICES',  'VENDOR_CODE',    1, $$'CAREWHEELS'$$,                                   'TEXT',     NULL),
 ('CAREWHEELS_INVOICES',  'MARKET_CODE',    2, $$UPPER(SPLIT_PART(s.SOURCE_FILE_NAME, '/', -3))$$,  'TEXT',     NULL),
 ('CAREWHEELS_INVOICES',  'INVOICE_ID',     3, $$s.RAW_DATA:invoiceId::STRING$$,                   'TEXT',     NULL),
 ('CAREWHEELS_INVOICES',  'TRIP_ID',        4, $$s.RAW_DATA:tripId::STRING$$,                      'TEXT',     NULL),
 ('CAREWHEELS_INVOICES',  'BILLED_AMOUNT',  5, $$s.RAW_DATA:billedAmount.value::STRING$$,          'DECIMAL',  '10,2'),
 ('CAREWHEELS_INVOICES',  'CURRENCY_CODE',  6, $$s.RAW_DATA:billedAmount.currency::STRING$$,       'TEXT',     NULL),
 ('CAREWHEELS_INVOICES',  'BILLING_DATE',   7, $$s.RAW_DATA:billingDate::STRING$$,                 'DATE',     'YYYY-MM-DD'),
 ('TRANSITPLUS_INVOICES', 'VENDOR_CODE',    1, $$'TRANSITPLUS'$$,                                  'TEXT',     NULL),
 ('TRANSITPLUS_INVOICES', 'MARKET_CODE',    2, $$UPPER(SPLIT_PART(s.SOURCE_FILE_NAME, '/', -3))$$,  'TEXT',     NULL),
 ('TRANSITPLUS_INVOICES', 'INVOICE_ID',     3, $$s.INVOICE_ID$$,                                   'TEXT',     NULL),
 ('TRANSITPLUS_INVOICES', 'TRIP_ID',        4, $$s.TRIP_ID$$,                                      'TEXT',     NULL),
 ('TRANSITPLUS_INVOICES', 'BILLED_AMOUNT',  5, $$s.BILLED_AMOUNT$$,                                'DECIMAL',  '10,2'),
 ('TRANSITPLUS_INVOICES', 'CURRENCY_CODE',  6, $$'USD'$$,                                          'TEXT',     NULL),
 ('TRANSITPLUS_INVOICES', 'BILLING_DATE',   7, $$s.BILLING_DATE$$,                                 'DATE',     'YYYY-MM-DD'),
 -- ---------------------------------------------------------- complaints
 ('SWIFTRIDE_COMPLAINTS',   'VENDOR_CODE',      1, $$'SWIFTRIDE'$$,                                    'TEXT',      NULL),
 ('SWIFTRIDE_COMPLAINTS',   'MARKET_CODE',      2, $$UPPER(SPLIT_PART(s.SOURCE_FILE_NAME, '/', -3))$$,  'TEXT',      NULL),
 ('SWIFTRIDE_COMPLAINTS',   'COMPLAINT_ID',     3, $$s.COMPLAINT_ID$$,                                 'TEXT',      NULL),
 ('SWIFTRIDE_COMPLAINTS',   'TRIP_ID',          4, $$s.TRIP_ID$$,                                      'TEXT',      NULL),
 ('SWIFTRIDE_COMPLAINTS',   'COMPLAINT_DATE',   5, $$s.COMPLAINT_DATE$$,                               'DATE',      'MM/DD/YYYY'),
 ('SWIFTRIDE_COMPLAINTS',   'DESCRIPTION',      7, $$s.DESCRIPTION$$,                                  'TEXT',      NULL),
 ('MEDMOVE_COMPLAINTS',     'VENDOR_CODE',      1, $$'MEDMOVE'$$,                                      'TEXT',      NULL),
 ('MEDMOVE_COMPLAINTS',     'MARKET_CODE',      2, $$UPPER(SPLIT_PART(s.SOURCE_FILE_NAME, '/', -3))$$,  'TEXT',      NULL),
 ('MEDMOVE_COMPLAINTS',     'COMPLAINT_ID',     3, $$s.COMPLAINT_ID$$,                                 'TEXT',      NULL),
 ('MEDMOVE_COMPLAINTS',     'TRIP_ID',          4, $$s.TRIP_ID$$,                                      'TEXT',      NULL),
 ('MEDMOVE_COMPLAINTS',     'COMPLAINT_DATE',   5, $$s.COMPLAINT_DATE$$,                               'DATE',      'YYYYMMDD'),
 ('MEDMOVE_COMPLAINTS',     'DESCRIPTION',      7, $$s.DESCRIPTION$$,                                  'TEXT',      NULL),
 ('CAREWHEELS_COMPLAINTS',  'VENDOR_CODE',      1, $$'CAREWHEELS'$$,                                   'TEXT',      NULL),
 ('CAREWHEELS_COMPLAINTS',  'MARKET_CODE',      2, $$UPPER(SPLIT_PART(s.SOURCE_FILE_NAME, '/', -3))$$,  'TEXT',      NULL),
 ('CAREWHEELS_COMPLAINTS',  'COMPLAINT_ID',     3, $$s.RAW_DATA:complaintId::STRING$$,                 'TEXT',      NULL),
 ('CAREWHEELS_COMPLAINTS',  'TRIP_ID',          4, $$s.RAW_DATA:tripId::STRING$$,                      'TEXT',      NULL),
 ('CAREWHEELS_COMPLAINTS',  'COMPLAINT_DATE',   5, $$LEFT(s.RAW_DATA:reportedAt::STRING, 10)$$,        'DATE',      'YYYY-MM-DD'),
 ('CAREWHEELS_COMPLAINTS',  'COMPLAINT_TS_UTC', 6, $$s.RAW_DATA:reportedAt::STRING$$,                  'TS_OFFSET', NULL),
 ('CAREWHEELS_COMPLAINTS',  'DESCRIPTION',      7, $$s.RAW_DATA:description::STRING$$,                 'TEXT',      NULL),
 ('TRANSITPLUS_COMPLAINTS', 'VENDOR_CODE',      1, $$'TRANSITPLUS'$$,                                  'TEXT',      NULL),
 ('TRANSITPLUS_COMPLAINTS', 'MARKET_CODE',      2, $$UPPER(SPLIT_PART(s.SOURCE_FILE_NAME, '/', -3))$$,  'TEXT',      NULL),
 ('TRANSITPLUS_COMPLAINTS', 'COMPLAINT_ID',     3, $$s.COMPLAINT_ID$$,                                 'TEXT',      NULL),
 ('TRANSITPLUS_COMPLAINTS', 'TRIP_ID',          4, $$s.TRIP_ID$$,                                      'TEXT',      NULL),
 ('TRANSITPLUS_COMPLAINTS', 'COMPLAINT_DATE',   5, $$TO_VARCHAR(CONVERT_TIMEZONE('UTC', m.TIME_ZONE, TRY_TO_TIMESTAMP_NTZ(s.COMPLAINT_TS_UTC, 'YYYY-MM-DD HH24:MI:SS')), 'YYYY-MM-DD')$$, 'DATE', 'YYYY-MM-DD'),
 ('TRANSITPLUS_COMPLAINTS', 'COMPLAINT_TS_UTC', 6, $$s.COMPLAINT_TS_UTC$$,                             'TS_UTC',    'YYYY-MM-DD HH24:MI:SS'),
 ('TRANSITPLUS_COMPLAINTS', 'DESCRIPTION',      7, $$s.DESCRIPTION$$,                                  'TEXT',      NULL),
 -- ---------------------------------------------------------- shared fleet reference
 ('REFERENCE_FLEET', 'VENDOR_CODE',    1, $$s.VENDOR_CODE$$,     'TEXT',    NULL),
 ('REFERENCE_FLEET', 'VENDOR_NAME',    2, $$s.VENDOR_NAME$$,     'TEXT',    NULL),
 ('REFERENCE_FLEET', 'VEHICLE_TYPE',   3, $$s.VEHICLE_TYPE$$,    'TEXT',    NULL),
 ('REFERENCE_FLEET', 'VEHICLE_COUNT',  4, $$s.VEHICLE_COUNT$$,   'INTEGER', NULL),
 ('REFERENCE_FLEET', 'MARKETS_SERVED', 5, $$s.MARKETS_SERVED$$,  'TEXT',    NULL)
  ) AS v (FEED_ID, TARGET_COLUMN, COLUMN_ORDER, SOURCE_EXPRESSION, CONVERSION_RULE, CONVERSION_ARG)) s
ON t.FEED_ID = s.FEED_ID AND t.TARGET_COLUMN = s.TARGET_COLUMN
WHEN MATCHED THEN UPDATE SET COLUMN_ORDER = s.COLUMN_ORDER, SOURCE_EXPRESSION = s.SOURCE_EXPRESSION,
     CONVERSION_RULE = s.CONVERSION_RULE, CONVERSION_ARG = s.CONVERSION_ARG, UPDATED_TS = SYSDATE()
WHEN NOT MATCHED THEN INSERT (FEED_ID, TARGET_COLUMN, COLUMN_ORDER, SOURCE_EXPRESSION, CONVERSION_RULE, CONVERSION_ARG)
     VALUES (s.FEED_ID, s.TARGET_COLUMN, s.COLUMN_ORDER, s.SOURCE_EXPRESSION, s.CONVERSION_RULE, s.CONVERSION_ARG);

-- =============================================================== CFG_DQ_RULE
-- Business keys (BUSINESS_KEY in CFG_FILE_FEED) are always checked for NULL by the framework;
-- duplicates, trailer counts and empty files are file-level checks, also built in.
MERGE INTO CFG_DQ_RULE t
USING (SELECT * FROM (VALUES
 ('DQ_TRIP_001', 'TRIP', NULL, 'NOT_NULL',     'MEMBER_ID',      NULL, 'REJECT', 'Every trip needs a member'),
 ('DQ_TRIP_002', 'TRIP', NULL, 'VALID_FORMAT', 'SERVICE_DATE',   NULL, 'REJECT', 'Service date must be a real date'),
 ('DQ_TRIP_003', 'TRIP', NULL, 'NOT_NULL',     'SERVICE_DATE',   NULL, 'REJECT', 'Service date is required'),
 ('DQ_TRIP_004', 'TRIP', NULL, 'VALID_FORMAT', 'PICKUP_TS_UTC',  NULL, 'REJECT', 'Pickup time must be readable'),
 ('DQ_TRIP_005', 'TRIP', NULL, 'VALID_FORMAT', 'DROPOFF_TS_UTC', NULL, 'REJECT', 'Drop-off time must be readable (empty is fine)'),
 ('DQ_TRIP_006', 'TRIP', NULL, 'VALID_FORMAT', 'MILES',          NULL, 'REJECT', 'Miles must be a number'),
 ('DQ_TRIP_007', 'TRIP', NULL, 'MIN_VALUE',    'MILES',          '0',  'REJECT', 'Miles cannot be negative'),
 ('DQ_TRIP_008', 'TRIP', NULL, 'CODE_MAPPED',  'STATUS_CODE',    NULL, 'REJECT', 'Trip status must be a known vendor code'),
 ('DQ_TRIP_009', 'TRIP', NULL, 'CODE_MAPPED',  'MODE_CODE',      NULL, 'REJECT', 'Mode must be a known vendor code'),
 ('DQ_TRIP_010', 'TRIP', NULL, 'EXPRESSION',   'DROPOFF_TS_UTC',
     $$DROPOFF_TS_UTC IS NULL OR DROPOFF_TS_UTC >= PICKUP_TS_UTC$$,  'REJECT', 'Drop-off cannot be before pickup'),
 ('DQ_TRIP_011', 'TRIP', NULL, 'EXPRESSION',   'MILES',
     $$NOT (STATUS_CODE = 'COMPLETED' AND MILES = 0)$$,              'WARN',   'A completed trip with 0 miles is suspicious'),
 ('DQ_TRIP_012', 'TRIP', NULL, 'VALID_FORMAT', 'MEMBER_DOB',     NULL, 'WARN',   'Birth date should be a real date'),
 ('DQ_INV_001',  'INVOICE', NULL, 'NOT_NULL',     'TRIP_ID',       NULL, 'REJECT', 'Every invoice belongs to a trip'),
 ('DQ_INV_002',  'INVOICE', NULL, 'VALID_FORMAT', 'BILLED_AMOUNT', NULL, 'REJECT', 'Amount must be a number'),
 ('DQ_INV_003',  'INVOICE', NULL, 'MIN_VALUE',    'BILLED_AMOUNT', '0',  'REJECT', 'Amount cannot be negative'),
 ('DQ_INV_004',  'INVOICE', NULL, 'VALID_FORMAT', 'BILLING_DATE',  NULL, 'REJECT', 'Billing date must be a real date'),
 ('DQ_CMP_001',  'COMPLAINT', NULL, 'NOT_NULL',     'TRIP_ID',        NULL, 'REJECT', 'Every complaint belongs to a trip'),
 ('DQ_CMP_002',  'COMPLAINT', NULL, 'VALID_FORMAT', 'COMPLAINT_DATE', NULL, 'REJECT', 'Complaint date must be a real date'),
 ('DQ_CMP_003',  'COMPLAINT', NULL, 'NOT_NULL',     'DESCRIPTION',    NULL, 'WARN',   'A complaint should have a description'),
 ('DQ_FLT_001',  'VENDOR_FLEET', NULL, 'VALID_FORMAT', 'VEHICLE_COUNT', NULL, 'REJECT', 'Vehicle count must be a whole number'),
 ('DQ_FLT_002',  'VENDOR_FLEET', NULL, 'MIN_VALUE',    'VEHICLE_COUNT', '0',  'REJECT', 'Vehicle count cannot be negative')
  ) AS v (RULE_ID, TARGET_TABLE, FEED_ID, RULE_TYPE, COLUMN_NAME, RULE_ARG, SEVERITY, DESCRIPTION)) s
ON t.RULE_ID = s.RULE_ID
WHEN MATCHED THEN UPDATE SET TARGET_TABLE = s.TARGET_TABLE, FEED_ID = s.FEED_ID, RULE_TYPE = s.RULE_TYPE,
     COLUMN_NAME = s.COLUMN_NAME, RULE_ARG = s.RULE_ARG, SEVERITY = s.SEVERITY, DESCRIPTION = s.DESCRIPTION,
     UPDATED_TS = SYSDATE()
WHEN NOT MATCHED THEN INSERT (RULE_ID, TARGET_TABLE, FEED_ID, RULE_TYPE, COLUMN_NAME, RULE_ARG, SEVERITY, DESCRIPTION)
     VALUES (s.RULE_ID, s.TARGET_TABLE, s.FEED_ID, s.RULE_TYPE, s.COLUMN_NAME, s.RULE_ARG, s.SEVERITY, s.DESCRIPTION);

-- =============================================================== summary
SELECT 'CFG_VENDOR' AS CONFIG_TABLE, COUNT(*) AS ROWS_ FROM CFG_VENDOR
UNION ALL SELECT 'CFG_MARKET',     COUNT(*) FROM CFG_MARKET
UNION ALL SELECT 'CFG_FILE_FEED',  COUNT(*) FROM CFG_FILE_FEED
UNION ALL SELECT 'CFG_COLUMN_MAP', COUNT(*) FROM CFG_COLUMN_MAP
UNION ALL SELECT 'CFG_CODE_MAP',   COUNT(*) FROM CFG_CODE_MAP
UNION ALL SELECT 'CFG_DQ_RULE',    COUNT(*) FROM CFG_DQ_RULE;
