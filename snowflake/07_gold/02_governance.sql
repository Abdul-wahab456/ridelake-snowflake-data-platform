/* =============================================================================
   RideLake | 07_gold/02_governance.sql
   Governance, kept simple: MARK the private columns with a TAG.

   A TAG is a label you stick on a table or column, e.g. PII = 'PHONE'. It changes nothing
   in the data; it lets you (and auditors) answer "where is personal data stored?" with
   one query instead of reading every table. It is also the hook for masking later:
   a masking policy can be attached to a TAG, and then covers every column with that tag.

   PII (personally identifiable information) in RideLake = the member's
       NAME (first + last), PHONE, DATE_OF_BIRTH
   Tagged here:   SILVER.TRIP           (Iceberg)
   Tagged by dbt: GOLD.DIM_MEMBER       (post-hook in dbt/models/marts/dim_member.sql,
                                         because dbt re-creates that table)

   Where is PII?  SELECT * FROM <% db %>.GOVERNANCE.V_PII_COLUMNS;
                  (ACCOUNT_USAGE, so up to 2 hours behind; right now, for one table:
                   SELECT * FROM TABLE(<% db %>.INFORMATION_SCHEMA.TAG_REFERENCES_ALL_COLUMNS(
                       '<% db %>.SILVER.TRIP', 'table'));)

   Tags need Enterprise edition (this account has it).
   Variable: <% db %>. Run as RL_RIDELAKE_ADMIN. Safe to re-run.
   ============================================================================= */

USE ROLE RL_RIDELAKE_ADMIN;

CREATE TAG IF NOT EXISTS <% db %>.GOVERNANCE.PII
  ALLOWED_VALUES 'NAME', 'PHONE', 'DATE_OF_BIRTH'
  COMMENT = 'RideLake: personal data of a member (patient)';

-- dbt tags DIM_MEMBER itself, so its role may use the tag
GRANT USAGE ON SCHEMA <% db %>.GOVERNANCE   TO ROLE RL_DBT;
GRANT APPLY ON TAG <% db %>.GOVERNANCE.PII  TO ROLE RL_DBT;

-- SILVER: the member columns of the trip table
ALTER ICEBERG TABLE <% db %>.SILVER.TRIP MODIFY COLUMN MEMBER_FIRST_NAME SET TAG <% db %>.GOVERNANCE.PII = 'NAME';
ALTER ICEBERG TABLE <% db %>.SILVER.TRIP MODIFY COLUMN MEMBER_LAST_NAME  SET TAG <% db %>.GOVERNANCE.PII = 'NAME';
ALTER ICEBERG TABLE <% db %>.SILVER.TRIP MODIFY COLUMN MEMBER_PHONE      SET TAG <% db %>.GOVERNANCE.PII = 'PHONE';
ALTER ICEBERG TABLE <% db %>.SILVER.TRIP MODIFY COLUMN MEMBER_DOB        SET TAG <% db %>.GOVERNANCE.PII = 'DATE_OF_BIRTH';

-- one place to see every tagged column of this database
CREATE OR REPLACE VIEW <% db %>.GOVERNANCE.V_PII_COLUMNS
  COMMENT = 'RideLake: every column tagged PII (from ACCOUNT_USAGE, up to 2 hours behind)'
AS
SELECT OBJECT_SCHEMA  AS SCHEMA_NAME,
       OBJECT_NAME    AS TABLE_NAME,
       COLUMN_NAME,
       TAG_VALUE      AS PII_TYPE
  FROM SNOWFLAKE.ACCOUNT_USAGE.TAG_REFERENCES
 WHERE TAG_DATABASE = '<% db %>' AND TAG_SCHEMA = 'GOVERNANCE' AND TAG_NAME = 'PII'
   AND OBJECT_DELETED IS NULL
 ORDER BY 1, 2, 3;
