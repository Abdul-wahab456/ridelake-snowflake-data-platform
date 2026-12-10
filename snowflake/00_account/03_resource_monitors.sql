/* =============================================================================
   RideLake | 00_account/03_resource_monitors.sql
   Cost guardrails for WAREHOUSES, created before any data.
     No warning emails (removed on purpose: the account budget in 06_budget.sql is the
     only email). At 100 % the monitor suspends the warehouses (running queries finish;
     ADHOC: cancel them). Snowflake may still send its own notice when it suspends.
   A trial has $400 of credits; these quotas keep the project well inside it.

   Resource monitors only count warehouse credits. Serverless features (Snowpipe,
   serverless tasks, Cortex, ...) are covered by the account budget (06_budget.sql).

   Variable <% notify_user %> is still passed in by ridelake.py (the budget script uses it)
   but these monitors no longer use it.
   Run as: ACCOUNTADMIN. Safe to re-run (re-creating a monitor restarts its count
   for the current month, which is fine for a dev project).
   ============================================================================= */

USE ROLE ACCOUNTADMIN;

CREATE OR REPLACE RESOURCE MONITOR RM_RIDELAKE
  WITH CREDIT_QUOTA = 40  FREQUENCY = MONTHLY  START_TIMESTAMP = IMMEDIATELY
  TRIGGERS ON 100 PERCENT DO SUSPEND;

-- the ad hoc warehouse is the one most likely to run away: suspend immediately
CREATE OR REPLACE RESOURCE MONITOR RM_RIDELAKE_ADHOC
  WITH CREDIT_QUOTA = 10  FREQUENCY = MONTHLY  START_TIMESTAMP = IMMEDIATELY
  TRIGGERS ON 100 PERCENT DO SUSPEND_IMMEDIATE;

ALTER WAREHOUSE WH_RIDELAKE_ELT    SET RESOURCE_MONITOR = RM_RIDELAKE;
ALTER WAREHOUSE WH_RIDELAKE_DBT    SET RESOURCE_MONITOR = RM_RIDELAKE;
ALTER WAREHOUSE WH_RIDELAKE_APP    SET RESOURCE_MONITOR = RM_RIDELAKE;
ALTER WAREHOUSE WH_RIDELAKE_DEPLOY SET RESOURCE_MONITOR = RM_RIDELAKE;
ALTER WAREHOUSE WH_RIDELAKE_ADHOC  SET RESOURCE_MONITOR = RM_RIDELAKE_ADHOC;

-- COMPUTE_WH comes with every trial and is the CLI connection's warehouse. Left alone it has
-- no monitor and idles for 5 minutes after each command, so cap it and suspend it after 60 s.
ALTER WAREHOUSE IF EXISTS COMPUTE_WH SET AUTO_SUSPEND = 60 RESOURCE_MONITOR = RM_RIDELAKE;
