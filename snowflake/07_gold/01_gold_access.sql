/* =============================================================================
   RideLake | 07_gold/01_gold_access.sql
   Access for dbt, which builds the GOLD layer (star schema: dimensions + facts).

   dbt runs as its own service role RL_DBT, with the least rights it needs:
     READ   SILVER (the clean Iceberg tables) and CONFIG (vendor + market lists)
     CREATE tables, dynamic tables and views in GOLD   -> RL_DBT owns everything in GOLD
   RL_DBT is granted to RL_RIDELAKE_ADMIN, so the admin (and the task graph, which runs
   as the admin) can refresh GOLD too.
   It can NOT touch RAW, SILVER, CONFIG or the framework.

   Readers of GOLD (they get SELECT on every GOLD table dbt creates, now and later):
     RL_ENGINEER, RL_ANALYST (and the market roles under it), RL_APP (Streamlit later)

   The tables themselves are built by dbt, not here: python ridelake.py dbt build
   Variable: <% db %>. Run as RL_RIDELAKE_ADMIN. Safe to re-run.
   ============================================================================= */

USE ROLE RL_RIDELAKE_ADMIN;

-- ---------------------------------------------------------------- dbt reads SILVER + CONFIG
GRANT USAGE  ON SCHEMA <% db %>.SILVER                           TO ROLE RL_DBT;
GRANT SELECT ON ALL ICEBERG TABLES    IN SCHEMA <% db %>.SILVER  TO ROLE RL_DBT;
GRANT SELECT ON FUTURE ICEBERG TABLES IN SCHEMA <% db %>.SILVER  TO ROLE RL_DBT;
GRANT USAGE  ON SCHEMA <% db %>.CONFIG                           TO ROLE RL_DBT;
GRANT SELECT ON ALL TABLES    IN SCHEMA <% db %>.CONFIG          TO ROLE RL_DBT;
GRANT SELECT ON FUTURE TABLES IN SCHEMA <% db %>.CONFIG          TO ROLE RL_DBT;

-- ---------------------------------------------------------------- dbt builds GOLD
-- GOLD facts, dimensions and reports are DYNAMIC TABLES (see dbt/dbt_project.yml)
GRANT USAGE, CREATE TABLE, CREATE VIEW, CREATE DYNAMIC TABLE ON SCHEMA <% db %>.GOLD TO ROLE RL_DBT;

-- A dynamic table follows its sources through CHANGE TRACKING (Snowflake remembers which
-- rows changed, so a refresh can process only those). Only the owner of a source table may
-- switch it on, and RL_DBT owns none of them: so the owner switches it on here.
ALTER ICEBERG TABLE <% db %>.SILVER.TRIP          SET CHANGE_TRACKING = TRUE;
ALTER ICEBERG TABLE <% db %>.SILVER.INVOICE       SET CHANGE_TRACKING = TRUE;
ALTER ICEBERG TABLE <% db %>.SILVER.COMPLAINT     SET CHANGE_TRACKING = TRUE;
ALTER ICEBERG TABLE <% db %>.SILVER.VENDOR_FLEET  SET CHANGE_TRACKING = TRUE;
ALTER TABLE <% db %>.CONFIG.CFG_VENDOR            SET CHANGE_TRACKING = TRUE;
ALTER TABLE <% db %>.CONFIG.CFG_MARKET            SET CHANGE_TRACKING = TRUE;

-- ---------------------------------------------------------------- who reads GOLD
GRANT USAGE  ON SCHEMA <% db %>.GOLD                    TO ROLE RL_ENGINEER;
GRANT USAGE  ON SCHEMA <% db %>.GOLD                    TO ROLE RL_ANALYST;
GRANT USAGE  ON SCHEMA <% db %>.GOLD                    TO ROLE RL_APP;
GRANT SELECT ON FUTURE TABLES IN SCHEMA <% db %>.GOLD   TO ROLE RL_ENGINEER;
GRANT SELECT ON FUTURE TABLES IN SCHEMA <% db %>.GOLD   TO ROLE RL_ANALYST;
GRANT SELECT ON FUTURE TABLES IN SCHEMA <% db %>.GOLD   TO ROLE RL_APP;
GRANT SELECT ON FUTURE DYNAMIC TABLES IN SCHEMA <% db %>.GOLD TO ROLE RL_ENGINEER;
GRANT SELECT ON FUTURE DYNAMIC TABLES IN SCHEMA <% db %>.GOLD TO ROLE RL_ANALYST;
GRANT SELECT ON FUTURE DYNAMIC TABLES IN SCHEMA <% db %>.GOLD TO ROLE RL_APP;
GRANT SELECT ON FUTURE VIEWS  IN SCHEMA <% db %>.GOLD   TO ROLE RL_ENGINEER;
GRANT SELECT ON FUTURE VIEWS  IN SCHEMA <% db %>.GOLD   TO ROLE RL_ANALYST;
GRANT SELECT ON FUTURE VIEWS  IN SCHEMA <% db %>.GOLD   TO ROLE RL_APP;
GRANT SELECT ON ALL TABLES    IN SCHEMA <% db %>.GOLD   TO ROLE RL_ENGINEER;
GRANT SELECT ON ALL TABLES    IN SCHEMA <% db %>.GOLD   TO ROLE RL_ANALYST;
GRANT SELECT ON ALL TABLES    IN SCHEMA <% db %>.GOLD   TO ROLE RL_APP;
