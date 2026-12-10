/* =============================================================================
   RideLake | 08_apps/01_streamlit.sql
   The dashboard: a STREAMLIT app that Snowflake hosts (Streamlit in Snowflake).
   Its code is one Python file (apps/streamlit/streamlit_app.py) kept in a stage; Snowflake
   runs it with a ready-made session, so there is no server, password or hosting of your own.

   python ridelake.py snowflake app   does it all:
     1. this script, part 1: the stage for the code
     2. upload streamlit_app.py to the stage (snow stage copy)
     3. this script, part 2: the STREAMLIT object pointing at it
   Open it: Snowsight > Projects > Streamlit > RIDELAKE_DASHBOARD

   Queries of the app run on WH_RIDELAKE_APP (X-Small, under resource monitor RM_RIDELAKE).
   Variables: <% db %>, <% part %> (stage | app). Run as RL_RIDELAKE_ADMIN. Safe to re-run.
   ============================================================================= */

USE ROLE RL_RIDELAKE_ADMIN;

EXECUTE IMMEDIATE $$
BEGIN
    IF ('<% part %>' = 'stage') THEN
        CREATE STAGE IF NOT EXISTS <% db %>.APPS.STG_STREAMLIT
          DIRECTORY = (ENABLE = TRUE)
          COMMENT = 'RideLake: code of the Streamlit dashboard';
    ELSE
        CREATE OR REPLACE STREAMLIT <% db %>.APPS.RIDELAKE_DASHBOARD
          FROM '@<% db %>.APPS.STG_STREAMLIT'
          MAIN_FILE = 'streamlit_app.py'
          QUERY_WAREHOUSE = WH_RIDELAKE_APP
          RUNTIME_NAME = 'SYSTEM$WAREHOUSE_RUNTIME'   -- runs on the warehouse. Without this line new accounts get the
                                                      -- container runtime: needs pyproject.toml + a compute pool (costs extra)
          TITLE = 'RideLake dashboard (<% db %>)'
          COMMENT = 'RideLake: manager dashboard on GOLD + pipeline health';
    END IF;
    RETURN 'done: <% part %>';
END;
$$;
