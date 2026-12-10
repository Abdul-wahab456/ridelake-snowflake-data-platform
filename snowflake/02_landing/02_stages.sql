/* =============================================================================
   RideLake | 02_landing/02_stages.sql
   External stages: named pointers to folders in the S3 landing bucket, accessed through the
   storage integration (no AWS keys). One stage per vendor, with that vendor's file format as
   default; each pipe then reads one feed sub-folder (@STG_SWIFTRIDE/trips/).
   Plus one internal stage for practising PUT + COPY INTO by hand.
   Variables: <% db %>, <% landing_bucket %>, <% landing_prefix %>. Run as RL_RIDELAKE_ADMIN. Safe to re-run.

   landing_prefix keeps the environments apart in the ONE shared bucket:
     RIDELAKE_DEV   ''       s3://<bucket>/swiftride/...
     RIDELAKE_PROD  'prod/'  s3://<bucket>/prod/swiftride/...
   S3 sends one event per new file to the same Snowflake queue; each pipe only loads files under
   its own stage path, so DEV never loads prod/ files and PROD never loads DEV files.
   ============================================================================= */

USE ROLE RL_RIDELAKE_ADMIN;

CREATE STAGE IF NOT EXISTS <% db %>.LANDING.STG_SWIFTRIDE
  URL                 = 's3://<% landing_bucket %>/<% landing_prefix %>swiftride/'
  STORAGE_INTEGRATION = RIDELAKE_S3_INT
  FILE_FORMAT         = <% db %>.LANDING.FF_CSV_HEADER
  DIRECTORY           = (ENABLE = TRUE)
  COMMENT = 'RideLake: SwiftRide Health files (CSV + header)';

CREATE STAGE IF NOT EXISTS <% db %>.LANDING.STG_MEDMOVE
  URL                 = 's3://<% landing_bucket %>/<% landing_prefix %>medmove/'
  STORAGE_INTEGRATION = RIDELAKE_S3_INT
  FILE_FORMAT         = <% db %>.LANDING.FF_PIPE_NOHEADER
  DIRECTORY           = (ENABLE = TRUE)
  COMMENT = 'RideLake: MedMove Transit files (pipe, no header)';

CREATE STAGE IF NOT EXISTS <% db %>.LANDING.STG_CAREWHEELS
  URL                 = 's3://<% landing_bucket %>/<% landing_prefix %>carewheels/'
  STORAGE_INTEGRATION = RIDELAKE_S3_INT
  FILE_FORMAT         = <% db %>.LANDING.FF_JSON
  DIRECTORY           = (ENABLE = TRUE)
  COMMENT = 'RideLake: CareWheels files (NDJSON)';

CREATE STAGE IF NOT EXISTS <% db %>.LANDING.STG_TRANSITPLUS
  URL                 = 's3://<% landing_bucket %>/<% landing_prefix %>transitplus/'
  STORAGE_INTEGRATION = RIDELAKE_S3_INT
  FILE_FORMAT         = <% db %>.LANDING.FF_CSV_TRAILER
  DIRECTORY           = (ENABLE = TRUE)
  COMMENT = 'RideLake: TransitPlus NEMT files (CSV + trailer)';

CREATE STAGE IF NOT EXISTS <% db %>.LANDING.STG_REFERENCE
  URL                 = 's3://<% landing_bucket %>/<% landing_prefix %>reference/'
  STORAGE_INTEGRATION = RIDELAKE_S3_INT
  FILE_FORMAT         = <% db %>.LANDING.FF_CSV_HEADER
  DIRECTORY           = (ENABLE = TRUE)
  COMMENT = 'RideLake: shared reference files (vendor fleet)';

-- learning: snow stage copy <local file> @RIDELAKE_DEV.LANDING.STG_INTERNAL_PRACTICE, then COPY INTO by hand
CREATE STAGE IF NOT EXISTS <% db %>.LANDING.STG_INTERNAL_PRACTICE
  DIRECTORY = (ENABLE = TRUE)
  COMMENT   = 'RideLake: internal stage for manual PUT / COPY INTO practice';
