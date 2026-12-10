/* =============================================================================
   RideLake | 05_framework/06_tasks.sql
   THE TASK GRAPH: runs the framework by itself, so nobody has to type "run".

   A TASK is Snowflake's alarm clock: "every N minutes, run this SQL".
   A TASK GRAPH is tasks linked in order: a child starts when its parent has finished.

       TSK_ROOT            every 5 minutes, ONLY IF any RAW stream has new rows
         |-- TSK_TRIP        SP_RUN_TARGET('TRIP')          4 trip feeds       +
         |-- TSK_INVOICE     SP_RUN_TARGET('INVOICE')       4 invoice feeds    | run at the
         |-- TSK_COMPLAINT   SP_RUN_TARGET('COMPLAINT')     4 complaint feeds  | same time
         `-- TSK_FLEET       SP_RUN_TARGET('VENDOR_FLEET')  1 fleet feed       +
               |
       TSK_GOLD            after ALL 4 above succeeded: refresh the GOLD dynamic tables
                           (SP_REFRESH_GOLD). One SILVER task failed? GOLD is NOT refreshed,
                           so nobody sees a report built on half-loaded data.
               |
       TSK_GOLD_TEST       after GOLD is refreshed: run the 43 dbt tests inside Snowflake
                           (EXECUTE DBT PROJECT ... ARGS = 'test'). A failing test makes this
                           task FAIL, and the finalizer logs it as a problem. Needs the dbt
                           project object: python ridelake.py snowflake gold-tests
       TSK_FINALIZE        after everything, even if a task failed (SP_FINISH_RUN):
                           file-arrival check for the days just processed, then every problem
                           of the run (rejects, bad files, missing files, failed tasks) is
                           written to OPS.ALERT_LOG. The email is OFF (send_email = FALSE in
                           05_sp_gold_alerts.sql); the account budget is the only email.

   TIMING, and why
     every 5 minutes  vendor files arrive once a day; Snowpipe needs about 1 minute to load
                      them; so SILVER is ready about 1-6 minutes after the upload. 1 minute
                      would be faster but buys nothing for daily files; 1 hour is too slow
                      to watch in a demo.
     WHEN ...         the condition is checked WITHOUT a warehouse. No new rows = the graph
                      does not start = no warehouse = no credits. The warehouse
                      (WH_RIDELAKE_ELT, 60 s auto-suspend, under resource monitor
                      RM_RIDELAKE) starts only when there really is new data.
     no overlap       a run still busy after 5 minutes? the next one is skipped, never
                      two at once (ALLOW_OVERLAPPING_EXECUTION = FALSE).
     3 failures       3 failed runs in a row = the root suspends itself, so a broken graph
                      does not burn credits every 5 minutes.
     30 min timeout   a child running longer than 30 minutes is stopped.

   The tasks are created SUSPENDED (switched off). Switch on / off:
       python ridelake.py snowflake tasks --on      (or --off, or --now to run once)
   By hand:
       SELECT SYSTEM$TASK_DEPENDENTS_ENABLE('RIDELAKE_DEV.FRAMEWORK.TSK_ROOT');   -- on (all tasks)
       ALTER TASK RIDELAKE_DEV.FRAMEWORK.TSK_ROOT SUSPEND;                        -- off
       EXECUTE TASK RIDELAKE_DEV.FRAMEWORK.TSK_ROOT;                              -- run once now
   History: SELECT * FROM TABLE(RIDELAKE_DEV.INFORMATION_SCHEMA.TASK_HISTORY()) ORDER BY SCHEDULED_TIME DESC;

   Variable: <% db %>. Run as RL_RIDELAKE_ADMIN (it has EXECUTE TASK, see 00_account/01_roles.sql).
   ============================================================================= */

USE ROLE RL_RIDELAKE_ADMIN;
USE SCHEMA <% db %>.FRAMEWORK;

-- a task graph can only be changed while its root is suspended
ALTER TASK IF EXISTS TSK_ROOT SUSPEND;

-- ---------------------------------------------------------------- root: the alarm clock
-- One WHEN line per RAW stream (WHEN accepts only literal names, so a new feed means one
-- new line here). OR = "any of them has new rows".
CREATE OR REPLACE TASK TSK_ROOT
  WAREHOUSE                       = WH_RIDELAKE_ELT
  SCHEDULE                        = '5 MINUTE'
  ALLOW_OVERLAPPING_EXECUTION     = FALSE
  SUSPEND_TASK_AFTER_NUM_FAILURES = 3
  COMMENT = 'RideLake: every 5 minutes, start the RAW -> SILVER graph if any RAW stream has new rows'
WHEN SYSTEM$STREAM_HAS_DATA('<% db %>.RAW.STRM_SWIFTRIDE_TRIPS')
  OR SYSTEM$STREAM_HAS_DATA('<% db %>.RAW.STRM_SWIFTRIDE_INVOICES')
  OR SYSTEM$STREAM_HAS_DATA('<% db %>.RAW.STRM_SWIFTRIDE_COMPLAINTS')
  OR SYSTEM$STREAM_HAS_DATA('<% db %>.RAW.STRM_MEDMOVE_TRIPS')
  OR SYSTEM$STREAM_HAS_DATA('<% db %>.RAW.STRM_MEDMOVE_INVOICES')
  OR SYSTEM$STREAM_HAS_DATA('<% db %>.RAW.STRM_MEDMOVE_COMPLAINTS')
  OR SYSTEM$STREAM_HAS_DATA('<% db %>.RAW.STRM_CAREWHEELS_TRIPS')
  OR SYSTEM$STREAM_HAS_DATA('<% db %>.RAW.STRM_CAREWHEELS_INVOICES')
  OR SYSTEM$STREAM_HAS_DATA('<% db %>.RAW.STRM_CAREWHEELS_COMPLAINTS')
  OR SYSTEM$STREAM_HAS_DATA('<% db %>.RAW.STRM_TRANSITPLUS_TRIPS')
  OR SYSTEM$STREAM_HAS_DATA('<% db %>.RAW.STRM_TRANSITPLUS_INVOICES')
  OR SYSTEM$STREAM_HAS_DATA('<% db %>.RAW.STRM_TRANSITPLUS_COMPLAINTS')
  OR SYSTEM$STREAM_HAS_DATA('<% db %>.RAW.STRM_REFERENCE_FLEET')
AS
  -- the root only starts the graph; this note shows in TASK_HISTORY.RETURN_VALUE
  CALL SYSTEM$SET_RETURN_VALUE('new RAW rows found: starting RAW -> SILVER');

-- ---------------------------------------------------------------- children: one per SILVER table
-- Different SILVER tables, so they can safely run at the same time.
CREATE OR REPLACE TASK TSK_TRIP
  WAREHOUSE = WH_RIDELAKE_ELT  USER_TASK_TIMEOUT_MS = 1800000
  COMMENT = 'RideLake: trip feeds of all vendors -> SILVER.TRIP'
  AFTER TSK_ROOT
AS
  CALL <% db %>.FRAMEWORK.SP_RUN_TARGET('TRIP');

CREATE OR REPLACE TASK TSK_INVOICE
  WAREHOUSE = WH_RIDELAKE_ELT  USER_TASK_TIMEOUT_MS = 1800000
  COMMENT = 'RideLake: invoice feeds of all vendors -> SILVER.INVOICE'
  AFTER TSK_ROOT
AS
  CALL <% db %>.FRAMEWORK.SP_RUN_TARGET('INVOICE');

CREATE OR REPLACE TASK TSK_COMPLAINT
  WAREHOUSE = WH_RIDELAKE_ELT  USER_TASK_TIMEOUT_MS = 1800000
  COMMENT = 'RideLake: complaint feeds of all vendors -> SILVER.COMPLAINT'
  AFTER TSK_ROOT
AS
  CALL <% db %>.FRAMEWORK.SP_RUN_TARGET('COMPLAINT');

CREATE OR REPLACE TASK TSK_FLEET
  WAREHOUSE = WH_RIDELAKE_ELT  USER_TASK_TIMEOUT_MS = 1800000
  COMMENT = 'RideLake: reference fleet file -> SILVER.VENDOR_FLEET'
  AFTER TSK_ROOT
AS
  CALL <% db %>.FRAMEWORK.SP_RUN_TARGET('VENDOR_FLEET');

-- ---------------------------------------------------------------- GOLD: after all of SILVER
-- AFTER with 4 parents = starts only when all 4 SUCCEEDED.
CREATE OR REPLACE TASK TSK_GOLD
  WAREHOUSE = WH_RIDELAKE_ELT  USER_TASK_TIMEOUT_MS = 1800000
  COMMENT = 'RideLake: SILVER is loaded -> refresh the GOLD dynamic tables (dbt star schema)'
  AFTER TSK_TRIP, TSK_INVOICE, TSK_COMPLAINT, TSK_FLEET
AS
  CALL <% db %>.FRAMEWORK.SP_REFRESH_GOLD();

-- ---------------------------------------------------------------- GOLD tests: after the refresh
-- The dbt tests (unique, not null, relationships, accepted values, trip legs = SILVER) run on the
-- fresh GOLD tables. They are checks only: they change no data. A failing test = this task fails
-- = SP_FINISH_RUN writes "task failed ... <test name>" to OPS.ALERT_LOG (dashboard: Pipeline health).
-- The dbt project object is created by: python ridelake.py snowflake gold-tests
CREATE OR REPLACE TASK TSK_GOLD_TEST
  WAREHOUSE = WH_RIDELAKE_DBT  USER_TASK_TIMEOUT_MS = 1800000
  COMMENT = 'RideLake: GOLD is refreshed -> run the dbt tests inside Snowflake'
  AFTER TSK_GOLD
AS
  EXECUTE DBT PROJECT <% db %>.FRAMEWORK.RIDELAKE_DBT ARGS = 'test';

-- ---------------------------------------------------------------- finalizer: always last
-- FINALIZE = runs when all the others are done, even if one failed (like "finally" in Python).
-- It looks at everything that happened since this graph run started (UTC, like the audit tables).
CREATE OR REPLACE TASK TSK_FINALIZE
  WAREHOUSE = WH_RIDELAKE_ELT  USER_TASK_TIMEOUT_MS = 1800000
  COMMENT = 'RideLake: after each graph run: file-arrival check, then log every problem of the run'
  FINALIZE = TSK_ROOT
AS
  CALL <% db %>.FRAMEWORK.SP_FINISH_RUN(
      CONVERT_TIMEZONE('UTC', SYSTEM$TASK_RUNTIME_INFO('CURRENT_TASK_GRAPH_ORIGINAL_SCHEDULED_TIMESTAMP')::TIMESTAMP_LTZ)::TIMESTAMP_NTZ);

-- ---------------------------------------------------------------- access
-- engineers may look at the tasks and their history (not change them)
GRANT MONITOR ON ALL TASKS IN SCHEMA <% db %>.FRAMEWORK TO ROLE RL_ENGINEER;

-- ---------------------------------------------------------------- on / off
-- Children, TSK_GOLD, TSK_GOLD_TEST and finalizer: RESUMED (a suspended child is skipped, even in a manual run).
-- They never start on their own: only when the root runs.
ALTER TASK TSK_TRIP      RESUME;
ALTER TASK TSK_INVOICE   RESUME;
ALTER TASK TSK_COMPLAINT RESUME;
ALTER TASK TSK_FLEET     RESUME;
ALTER TASK TSK_GOLD      RESUME;
ALTER TASK TSK_GOLD_TEST RESUME;
ALTER TASK TSK_FINALIZE  RESUME;
-- Root (the alarm clock): stays SUSPENDED on purpose. So after a deploy nothing runs by
-- itself until you say so:
--   python ridelake.py snowflake tasks --now    run the graph once (schedule stays off)
--   python ridelake.py snowflake tasks --on     switch the 5-minute schedule on
