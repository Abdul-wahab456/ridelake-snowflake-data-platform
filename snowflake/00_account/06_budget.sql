/* =============================================================================
   RideLake | 00_account/06_budget.sql
   Account budget: a monthly spending limit for EVERYTHING in the account
   (warehouses + Snowpipe + serverless tasks + Cortex + storage-related services).
   Snowflake projects the month's spend and emails you when the projection passes
   the limit. A budget only warns; it never suspends anything (the resource monitors
   in 03_resource_monitors.sql do the hard stop for warehouses).

   Variables:
     <% notify_email %>   the verified email of your Snowflake user (ridelake.py reads it
                          with DESC USER, so it is never written into this repository)
     <% budget_credits %> monthly limit in credits
   Run as: ACCOUNTADMIN. Safe to re-run.
   ============================================================================= */

USE ROLE ACCOUNTADMIN;

-- an email notification integration may only send to verified emails of account users
CREATE NOTIFICATION INTEGRATION IF NOT EXISTS RIDELAKE_EMAIL_INT
  TYPE = EMAIL
  ENABLED = TRUE
  ALLOWED_RECIPIENTS = ('<% notify_email %>')
  COMMENT = 'RideLake: cost alert emails (account budget)';
ALTER NOTIFICATION INTEGRATION RIDELAKE_EMAIL_INT SET ALLOWED_RECIPIENTS = ('<% notify_email %>');

-- the budget runs inside the SNOWFLAKE application, which needs to use the integration
GRANT USAGE ON INTEGRATION RIDELAKE_EMAIL_INT TO APPLICATION SNOWFLAKE;

CALL SNOWFLAKE.LOCAL.ACCOUNT_ROOT_BUDGET!ACTIVATE();
CALL SNOWFLAKE.LOCAL.ACCOUNT_ROOT_BUDGET!SET_SPENDING_LIMIT(<% budget_credits %>);
CALL SNOWFLAKE.LOCAL.ACCOUNT_ROOT_BUDGET!SET_EMAIL_NOTIFICATIONS('RIDELAKE_EMAIL_INT', '<% notify_email %>');
CALL SNOWFLAKE.LOCAL.ACCOUNT_ROOT_BUDGET!GET_SPENDING_LIMIT();
