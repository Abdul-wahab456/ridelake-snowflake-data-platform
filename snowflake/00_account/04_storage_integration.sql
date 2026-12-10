/* =============================================================================
   RideLake | 00_account/04_storage_integration.sql
   Lets Snowflake read the S3 landing bucket by assuming an IAM role (no keys stored).
   Variables (filled by `python ridelake.py snowflake setup` from the AWS stack outputs):
     <% landing_bucket %>     e.g. ridelake-landing
     <% landing_role_arn %>   e.g. arn:aws:iam::123456789012:role/ridelake-snowflake-landing-role
   Run as: ACCOUNTADMIN.

   IMPORTANT: never CREATE OR REPLACE this integration. Replacing it creates a NEW
   external ID and breaks the IAM trust policy. IF NOT EXISTS keeps it stable.
   ============================================================================= */

USE ROLE ACCOUNTADMIN;

CREATE STORAGE INTEGRATION IF NOT EXISTS RIDELAKE_S3_INT
  TYPE                      = EXTERNAL_STAGE
  STORAGE_PROVIDER          = 'S3'
  ENABLED                   = TRUE
  STORAGE_AWS_ROLE_ARN      = '<% landing_role_arn %>'
  STORAGE_ALLOWED_LOCATIONS = ('s3://<% landing_bucket %>/')
  COMMENT                   = 'RideLake: read vendor files from the S3 landing bucket';

GRANT USAGE ON INTEGRATION RIDELAKE_S3_INT TO ROLE RL_RIDELAKE_ADMIN;

-- next: `python ridelake.py snowflake trust-values --write` copies
-- STORAGE_AWS_IAM_USER_ARN and STORAGE_AWS_EXTERNAL_ID into infra/aws/parameters.yaml
DESC INTEGRATION RIDELAKE_S3_INT;
