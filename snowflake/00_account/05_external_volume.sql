/* =============================================================================
   RideLake | 00_account/05_external_volume.sql
   Where SILVER Iceberg tables write their Parquet + metadata files (your own S3 bucket).
   Variables (filled by `python ridelake.py snowflake setup` from the AWS stack outputs):
     <% iceberg_bucket %>     e.g. ridelake-iceberg
     <% iceberg_role_arn %>   e.g. arn:aws:iam::123456789012:role/ridelake-snowflake-iceberg-role
   Run as: ACCOUNTADMIN.

   IMPORTANT: never CREATE OR REPLACE this volume once tables use it (new external ID,
   broken trust policy). IF NOT EXISTS keeps it stable.
   ============================================================================= */

USE ROLE ACCOUNTADMIN;

CREATE EXTERNAL VOLUME IF NOT EXISTS RIDELAKE_ICEBERG_VOL
  STORAGE_LOCATIONS = (
    (
      NAME                 = 'ridelake-iceberg-s3'
      STORAGE_PROVIDER     = 'S3'
      STORAGE_BASE_URL     = 's3://<% iceberg_bucket %>/'
      STORAGE_AWS_ROLE_ARN = '<% iceberg_role_arn %>'
    )
  )
  ALLOW_WRITES = TRUE
  COMMENT      = 'RideLake: SILVER Iceberg table storage';

GRANT USAGE ON EXTERNAL VOLUME RIDELAKE_ICEBERG_VOL TO ROLE RL_RIDELAKE_ADMIN;
GRANT USAGE ON EXTERNAL VOLUME RIDELAKE_ICEBERG_VOL TO ROLE RL_PIPELINE;

-- STORAGE_LOCATION_1 holds STORAGE_AWS_IAM_USER_ARN and STORAGE_AWS_EXTERNAL_ID
DESC EXTERNAL VOLUME RIDELAKE_ICEBERG_VOL;
