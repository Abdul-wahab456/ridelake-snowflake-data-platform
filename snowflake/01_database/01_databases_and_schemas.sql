/* =============================================================================
   RideLake | 01_database/01_databases_and_schemas.sql
   One database per environment, the same schemas in each: one schema per layer or job.
   Variable: <% db %>  = RIDELAKE_DEV or RIDELAKE_PROD (the runner creates both)
   Run as: RL_RIDELAKE_ADMIN, which then owns everything. Safe to re-run.
   Sensitive schemas (RAW, SILVER, QUARANTINE) use MANAGED ACCESS: only the owner
   role can grant on their objects.
   ============================================================================= */

USE ROLE RL_RIDELAKE_ADMIN;

CREATE DATABASE IF NOT EXISTS <% db %> COMMENT = 'RideLake NEMT data platform';

CREATE SCHEMA IF NOT EXISTS <% db %>.LANDING                        COMMENT = 'Ingestion plumbing: stages, file formats, pipes';
CREATE SCHEMA IF NOT EXISTS <% db %>.RAW        WITH MANAGED ACCESS COMMENT = 'Vendor data exactly as received + load metadata';
CREATE SCHEMA IF NOT EXISTS <% db %>.STAGING                        COMMENT = 'Intermediate transient tables during transformation';
CREATE SCHEMA IF NOT EXISTS <% db %>.CONFIG                         COMMENT = 'Framework instructions: feeds, column/code maps, DQ rules';
CREATE SCHEMA IF NOT EXISTS <% db %>.FRAMEWORK                      COMMENT = 'Framework code: procedures, UDFs, sequences, tasks';
CREATE SCHEMA IF NOT EXISTS <% db %>.QUARANTINE WITH MANAGED ACCESS COMMENT = 'Rows that failed data quality, with rule and reason';
CREATE SCHEMA IF NOT EXISTS <% db %>.AUDIT                          COMMENT = 'File audit, batch audit, error log';
CREATE SCHEMA IF NOT EXISTS <% db %>.SILVER     WITH MANAGED ACCESS COMMENT = 'Standardized canonical model (Iceberg)';
CREATE SCHEMA IF NOT EXISTS <% db %>.GOLD                           COMMENT = 'Business-ready data products (dbt, DT, MV, secure views)';
CREATE SCHEMA IF NOT EXISTS <% db %>.GOVERNANCE                     COMMENT = 'Tags, masking and row access policies';
CREATE SCHEMA IF NOT EXISTS <% db %>.APPS                           COMMENT = 'Streamlit app and Cortex AI outputs';
CREATE SCHEMA IF NOT EXISTS <% db %>.OPS                            COMMENT = 'Alerts, event table, cost and health views';

-- database-level access; schema and object grants come with each layer's scripts
GRANT USAGE ON DATABASE <% db %> TO ROLE RL_ENGINEER;
GRANT USAGE ON DATABASE <% db %> TO ROLE RL_PIPELINE;
GRANT USAGE ON DATABASE <% db %> TO ROLE RL_DBT;
GRANT USAGE ON DATABASE <% db %> TO ROLE RL_DEPLOY;
GRANT USAGE ON DATABASE <% db %> TO ROLE RL_APP;
