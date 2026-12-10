/* =============================================================================
   RideLake | 00_account/07_alert_email.sql
   Pipeline alert emails (task graph -> FRAMEWORK.SP_FINISH_RUN) use the same email
   integration as the cost alerts (06_budget.sql). This gives it:
     DEFAULT_RECIPIENTS  your verified Snowflake email, so the procedure needs no address
     DEFAULT_SUBJECT     the email subject
   and lets the project role use it.

   Variable: <% notify_email %> (read by ridelake.py with DESC USER; never stored here).
   Run as: ACCOUNTADMIN, after 06_budget.sql. Safe to re-run.
   ============================================================================= */

USE ROLE ACCOUNTADMIN;

ALTER NOTIFICATION INTEGRATION RIDELAKE_EMAIL_INT SET
  DEFAULT_RECIPIENTS = ('<% notify_email %>')
  DEFAULT_SUBJECT    = 'RideLake pipeline alert';

GRANT USAGE ON INTEGRATION RIDELAKE_EMAIL_INT TO ROLE RL_RIDELAKE_ADMIN;
