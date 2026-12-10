/* =============================================================================
   RideLake | 00_account/01_roles.sql
   Role hierarchy (RBAC). Access is granted to roles only, never to users.
   Run as: a user with ACCOUNTADMIN (uses USERADMIN, SECURITYADMIN, ACCOUNTADMIN)
   Safe to re-run.

     SYSADMIN
       └── RL_RIDELAKE_ADMIN            owns every project object, runs deployments
             ├── RL_ENGINEER            builds in DEV, reads PROD
             │     └── RL_ANALYST       reads GOLD, PHI masked
             │           └── RL_MARKET_<XX>   one per market, own rows only
             ├── RL_PIPELINE            service: tasks, pipes, procedures
             ├── RL_DBT                 service: dbt runs
             ├── RL_DEPLOY              service: GitHub Actions
             └── RL_APP                 Streamlit app owner
   ============================================================================= */

USE ROLE USERADMIN;

CREATE ROLE IF NOT EXISTS RL_RIDELAKE_ADMIN COMMENT = 'RideLake: owns all project objects, runs deployments';
CREATE ROLE IF NOT EXISTS RL_ENGINEER       COMMENT = 'RideLake: engineers - build in DEV, read PROD';
CREATE ROLE IF NOT EXISTS RL_PIPELINE       COMMENT = 'RideLake: service role for tasks, pipes and procedures';
CREATE ROLE IF NOT EXISTS RL_DBT            COMMENT = 'RideLake: service role for dbt runs (SILVER -> GOLD)';
CREATE ROLE IF NOT EXISTS RL_DEPLOY         COMMENT = 'RideLake: service role for GitHub Actions deployments';
CREATE ROLE IF NOT EXISTS RL_ANALYST        COMMENT = 'RideLake: analysts - read GOLD, PHI masked';
CREATE ROLE IF NOT EXISTS RL_APP            COMMENT = 'RideLake: Streamlit app owner';
CREATE ROLE IF NOT EXISTS RL_MARKET_TX      COMMENT = 'RideLake: Texas market users - own rows only';
CREATE ROLE IF NOT EXISTS RL_MARKET_FL      COMMENT = 'RideLake: Florida market users - own rows only';
CREATE ROLE IF NOT EXISTS RL_MARKET_GA      COMMENT = 'RideLake: Georgia market users - own rows only';
CREATE ROLE IF NOT EXISTS RL_MARKET_OH      COMMENT = 'RideLake: Ohio market users - own rows only';
CREATE ROLE IF NOT EXISTS RL_MARKET_AZ      COMMENT = 'RideLake: Arizona market users - own rows only';

USE ROLE SECURITYADMIN;

-- hierarchy: every project role rolls up to SYSADMIN through RL_RIDELAKE_ADMIN
GRANT ROLE RL_RIDELAKE_ADMIN TO ROLE SYSADMIN;
GRANT ROLE RL_ENGINEER       TO ROLE RL_RIDELAKE_ADMIN;
GRANT ROLE RL_PIPELINE       TO ROLE RL_RIDELAKE_ADMIN;
GRANT ROLE RL_DBT            TO ROLE RL_RIDELAKE_ADMIN;
GRANT ROLE RL_DEPLOY         TO ROLE RL_RIDELAKE_ADMIN;
GRANT ROLE RL_APP            TO ROLE RL_RIDELAKE_ADMIN;
GRANT ROLE RL_ANALYST        TO ROLE RL_ENGINEER;
GRANT ROLE RL_MARKET_TX      TO ROLE RL_ANALYST;
GRANT ROLE RL_MARKET_FL      TO ROLE RL_ANALYST;
GRANT ROLE RL_MARKET_GA      TO ROLE RL_ANALYST;
GRANT ROLE RL_MARKET_OH      TO ROLE RL_ANALYST;
GRANT ROLE RL_MARKET_AZ      TO ROLE RL_ANALYST;

-- the person running the setup becomes the project admin
SET RIDELAKE_SETUP_USER = CURRENT_USER();
GRANT ROLE RL_RIDELAKE_ADMIN TO USER IDENTIFIER($RIDELAKE_SETUP_USER);

USE ROLE ACCOUNTADMIN;

-- account-level privileges the project admin needs to own its objects
GRANT CREATE DATABASE        ON ACCOUNT TO ROLE RL_RIDELAKE_ADMIN;
GRANT CREATE WAREHOUSE       ON ACCOUNT TO ROLE RL_RIDELAKE_ADMIN;
GRANT EXECUTE TASK           ON ACCOUNT TO ROLE RL_RIDELAKE_ADMIN;
GRANT EXECUTE MANAGED TASK   ON ACCOUNT TO ROLE RL_RIDELAKE_ADMIN;
GRANT EXECUTE ALERT          ON ACCOUNT TO ROLE RL_RIDELAKE_ADMIN;
GRANT IMPORTED PRIVILEGES    ON DATABASE SNOWFLAKE TO ROLE RL_RIDELAKE_ADMIN;   -- ACCOUNT_USAGE for cost / health views
