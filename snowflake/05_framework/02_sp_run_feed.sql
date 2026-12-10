/* =============================================================================
   RideLake | 05_framework/02_sp_run_feed.sql
   THE FRAMEWORK: one generic procedure that moves ONE feed from RAW to SILVER.
       CALL RIDELAKE_DEV.FRAMEWORK.SP_RUN_FEED('SWIFTRIDE_TRIPS');

   It contains NO vendor-specific logic. Everything vendor-specific is read from CONFIG
   and turned into SQL text, which is then executed (dynamic SQL).

   Steps (each sets v_step, so a failure says where it broke):
     1  read the feed's row from CFG_FILE_FEED
     2  stop early if the stream has no new rows
     3  turn CFG_COLUMN_MAP, CFG_DQ_RULE and the business key into SQL pieces
     4  create an empty work table STAGING.WRK_<feed> with the right columns
     --- BEGIN TRANSACTION: from here everything succeeds together or nothing happens ---
     5  copy the new rows from the stream into the work table, converted
        (reading the stream inside a committed DML is what moves the stream forward)
     6  nothing read? commit and stop (RAW itself is never modified)
     7  file check: count data rows per file, compare with the TRAILER line;
        JSON feeds: list the file's fields, flag fields never seen before (SCHEMA_DRIFT)
     8  drop trailer rows from the work table
     9  apply the DQ rules: REJECT_RULES / WARN_RULES arrays per row
    10  mark duplicates (same business key twice): keep the newest copy
    11  count everything; per file: % of rows rejected (above MAX_REJECT_PCT = HIGH_REJECT_RATE)
    12  rejected rows -> QUARANTINE.REJECTED_ROW (one row per failed rule)
    13  good rows -> MERGE into SILVER (insert new, update only if ROW_HASH changed)
    14  log the run in AUDIT.FRAMEWORK_RUN
     --- COMMIT ---
   On any error: ROLLBACK (stream not moved, so the rows are retried next run),
   log a FAILED run with the step and error message.

   Variable: <% db %>. Run as RL_RIDELAKE_ADMIN.
   ============================================================================= */

USE ROLE RL_RIDELAKE_ADMIN;

-- every run gets the next number: BATCH_ID 1, 2, 3 ... (unique across all feeds)
CREATE SEQUENCE IF NOT EXISTS <% db %>.FRAMEWORK.SEQ_BATCH_ID START = 1 INCREMENT = 1
  COMMENT = 'RideLake: BATCH_ID of each framework run';

CREATE OR REPLACE PROCEDURE <% db %>.FRAMEWORK.SP_RUN_FEED(P_FEED_ID VARCHAR)
RETURNS VARIANT
LANGUAGE SQL
COMMENT = 'RideLake framework: process one feed RAW -> SILVER, driven by CONFIG'
EXECUTE AS OWNER          -- runs with RL_RIDELAKE_ADMIN's rights: callers need no RAW/SILVER access
AS
$$
DECLARE
    -- identity of this run
    v_run_id         VARCHAR;
    v_batch_id       VARCHAR;
    v_start_ts       TIMESTAMP_NTZ;
    v_step           VARCHAR DEFAULT '0 start';
    -- step 1: the feed
    v_raw_table      VARCHAR;
    v_stream         VARCHAR;
    v_target         VARCHAR;
    v_flatten        VARCHAR;
    v_bkey           VARCHAR;
    v_has_trailer    BOOLEAN;
    v_trl_marker     VARCHAR;
    v_trl_count      VARCHAR;
    v_max_rej_pct    NUMBER(5,2);
    v_is_json        NUMBER;      -- 1 = RAW table has a RAW_DATA VARIANT column (NDJSON feed)
    v_has_data       BOOLEAN;
    -- step 3: SQL pieces built from CONFIG
    v_src_cols       VARCHAR;     -- <expression>::VARCHAR AS <COL>__SRC, ...   (raw text)
    v_typed_cols     VARCHAR;     -- TRY_TO_DATE(r.<COL>__SRC, 'fmt') AS <COL>, ...   (converted)
    v_code_joins     VARCHAR;     -- LEFT JOIN CFG_CODE_MAP for every CODE column
    v_has_market     NUMBER;
    v_target_cols    VARCHAR;     -- COL1, COL2, ...
    v_set_cols       VARCHAR;     -- COL1 = s.COL1, ...           (MERGE update)
    v_ins_vals       VARCHAR;     -- s.COL1, s.COL2, ...          (MERGE insert)
    v_hash_expr      VARCHAR;     -- SHA2 over all business columns
    v_src_obj        VARCHAR;     -- OBJECT_CONSTRUCT of the source values (for QUARANTINE)
    v_key_checks     VARCHAR;     -- built-in rule: business key columns not NULL
    v_key_join       VARCHAR;     -- t.K1 = s.K1 AND ...
    v_key_part       VARCHAR;     -- K1, K2   (dedupe partition)
    v_reject_rules   VARCHAR;
    v_warn_rules     VARCHAR;
    -- steps 4-13: SQL text and names
    v_raw_fq         VARCHAR;
    v_wrk            VARCHAR;
    v_trailer_cols   VARCHAR;
    v_flatten_sql    VARCHAR;
    v_market_join    VARCHAR;
    v_select         VARCHAR;
    v_sql            VARCHAR;
    -- step 11/13: counts
    v_rows_read      NUMBER DEFAULT 0;
    v_rows_rejected  NUMBER DEFAULT 0;
    v_rows_warned    NUMBER DEFAULT 0;
    v_rows_dup       NUMBER DEFAULT 0;
    v_rows_ins       NUMBER DEFAULT 0;
    v_rows_upd       NUMBER DEFAULT 0;
    v_files          NUMBER DEFAULT 0;
    v_files_bad      NUMBER DEFAULT 0;     -- files with any CHECK_STATUS other than OK
    v_files_held     NUMBER DEFAULT 0;     -- ... of which trailer / high reject rate (data problem)
    v_files_drift    NUMBER DEFAULT 0;     -- ... of which new JSON fields only
    v_status         VARCHAR;
    v_err            VARCHAR;
    feed_not_found   EXCEPTION (-20001, 'Feed not found in CONFIG.CFG_FILE_FEED, or not active');
BEGIN
    v_run_id   := UUID_STRING();
    SELECT <% db %>.FRAMEWORK.SEQ_BATCH_ID.NEXTVAL::VARCHAR INTO :v_batch_id;
    v_start_ts := SYSDATE();

    -- ---------------------------------------------------------------- 1 the feed
    v_step := '1 read feed config';
    SELECT RAW_TABLE, STREAM_NAME, TARGET_TABLE, FLATTEN_PATH, BUSINESS_KEY,
           HAS_TRAILER, TRAILER_MARKER_COLUMN, TRAILER_COUNT_COLUMN, COALESCE(MAX_REJECT_PCT, 25)
      INTO :v_raw_table, :v_stream, :v_target, :v_flatten, :v_bkey,
           :v_has_trailer, :v_trl_marker, :v_trl_count, :v_max_rej_pct
      FROM <% db %>.CONFIG.CFG_FILE_FEED
     WHERE FEED_ID = :P_FEED_ID AND IS_ACTIVE;
    IF (v_raw_table IS NULL) THEN
        RAISE feed_not_found;
    END IF;
    SELECT COUNT(*) INTO :v_is_json
      FROM <% db %>.INFORMATION_SCHEMA.COLUMNS
     WHERE TABLE_SCHEMA = 'RAW' AND TABLE_NAME = :v_raw_table AND COLUMN_NAME = 'RAW_DATA';

    -- ---------------------------------------------------------------- 2 anything new?
    v_step := '2 check stream';
    v_sql := '<% db %>.RAW.' || v_stream;
    SELECT SYSTEM$STREAM_HAS_DATA(:v_sql) INTO :v_has_data;
    IF (NOT v_has_data) THEN
        RETURN OBJECT_CONSTRUCT('feed', P_FEED_ID, 'status', 'NO_NEW_DATA');
    END IF;

    -- ---------------------------------------------------------------- 3 CONFIG -> SQL pieces
    v_step := '3 build SQL from config';
    SELECT
        LISTAGG('(' || SOURCE_EXPRESSION || ')::VARCHAR AS ' || TARGET_COLUMN || '__SRC', ', ')
            WITHIN GROUP (ORDER BY COLUMN_ORDER),
        LISTAGG(CASE CONVERSION_RULE
            WHEN 'TEXT'      THEN 'NULLIF(TRIM(r.' || TARGET_COLUMN || '__SRC), '''')'
            WHEN 'INTEGER'   THEN 'TRY_TO_NUMBER(r.' || TARGET_COLUMN || '__SRC)'
            WHEN 'DECIMAL'   THEN 'TRY_TO_DECIMAL(r.' || TARGET_COLUMN || '__SRC, ' || CONVERSION_ARG || ')'
            WHEN 'DATE'      THEN 'TRY_TO_DATE(r.' || TARGET_COLUMN || '__SRC, ''' || CONVERSION_ARG || ''')'
            WHEN 'TS_LOCAL'  THEN 'CONVERT_TIMEZONE(mk.TIME_ZONE, ''UTC'', TRY_TO_TIMESTAMP_NTZ(r.' || TARGET_COLUMN || '__SRC, ''' || CONVERSION_ARG || '''))'
            WHEN 'TS_UTC'    THEN 'TRY_TO_TIMESTAMP_NTZ(r.' || TARGET_COLUMN || '__SRC, ''' || CONVERSION_ARG || ''')'
            WHEN 'TS_OFFSET' THEN 'CONVERT_TIMEZONE(''UTC'', TRY_TO_TIMESTAMP_TZ(r.' || TARGET_COLUMN || '__SRC))::TIMESTAMP_NTZ'
            WHEN 'PHONE'     THEN 'NULLIF(REGEXP_REPLACE(r.' || TARGET_COLUMN || '__SRC, ''[^0-9]'', ''''), '''')'
            WHEN 'CODE'      THEN 'cm_' || TARGET_COLUMN || '.STANDARD_CODE'
          END || ' AS ' || TARGET_COLUMN, ', ') WITHIN GROUP (ORDER BY COLUMN_ORDER),
        LISTAGG(IFF(CONVERSION_RULE = 'CODE',
            'LEFT JOIN <% db %>.CONFIG.CFG_CODE_MAP cm_' || TARGET_COLUMN
            || ' ON cm_' || TARGET_COLUMN || '.CODE_TYPE = ''' || CONVERSION_ARG || ''''
            || ' AND cm_' || TARGET_COLUMN || '.VENDOR_CODE = r.VENDOR_CODE__SRC'
            || ' AND cm_' || TARGET_COLUMN || '.SOURCE_CODE = TRIM(r.' || TARGET_COLUMN || '__SRC)', NULL), ' ')
            WITHIN GROUP (ORDER BY COLUMN_ORDER),
        MAX(IFF(TARGET_COLUMN = 'MARKET_CODE', 1, 0)),
        LISTAGG(TARGET_COLUMN, ', ') WITHIN GROUP (ORDER BY COLUMN_ORDER),
        LISTAGG(TARGET_COLUMN || ' = s.' || TARGET_COLUMN, ', ') WITHIN GROUP (ORDER BY COLUMN_ORDER),
        LISTAGG('s.' || TARGET_COLUMN, ', ') WITHIN GROUP (ORDER BY COLUMN_ORDER),
        'SHA2(CONCAT_WS(''|'', '
            || LISTAGG('COALESCE(TO_VARCHAR(' || TARGET_COLUMN || '), ''~'')', ', ') WITHIN GROUP (ORDER BY COLUMN_ORDER)
            || '))',
        'OBJECT_CONSTRUCT_KEEP_NULL('
            || LISTAGG('''' || TARGET_COLUMN || ''', ' || TARGET_COLUMN || '__SRC', ', ') WITHIN GROUP (ORDER BY COLUMN_ORDER)
            || ')'
      INTO :v_src_cols, :v_typed_cols, :v_code_joins, :v_has_market, :v_target_cols,
           :v_set_cols, :v_ins_vals, :v_hash_expr, :v_src_obj
      FROM <% db %>.CONFIG.CFG_COLUMN_MAP
     WHERE FEED_ID = :P_FEED_ID;

    -- business key: built-in NOT NULL rule, MERGE join, dedupe partition
    SELECT LISTAGG('IFF(' || TRIM(VALUE) || ' IS NULL, ''FW_KEY_NOT_NULL'', NULL)', ', '),
           LISTAGG('t.' || TRIM(VALUE) || ' = s.' || TRIM(VALUE), ' AND '),
           LISTAGG(TRIM(VALUE), ', ')
      INTO :v_key_checks, :v_key_join, :v_key_part
      FROM TABLE(SPLIT_TO_TABLE(:v_bkey, ','));

    -- DQ rules of the target table whose column this feed maps
    SELECT LISTAGG(IFF(SEVERITY = 'REJECT', 'IFF(' || FAIL_CONDITION || ', ''' || RULE_ID || ''', NULL)', NULL), ', ')
               WITHIN GROUP (ORDER BY RULE_ID),
           LISTAGG(IFF(SEVERITY = 'WARN',   'IFF(' || FAIL_CONDITION || ', ''' || RULE_ID || ''', NULL)', NULL), ', ')
               WITHIN GROUP (ORDER BY RULE_ID)
      INTO :v_reject_rules, :v_warn_rules
      FROM (SELECT RULE_ID, SEVERITY,
                   CASE RULE_TYPE
                     WHEN 'NOT_NULL'     THEN COLUMN_NAME || ' IS NULL'
                     WHEN 'VALID_FORMAT' THEN '(NULLIF(TRIM(' || COLUMN_NAME || '__SRC), '''') IS NOT NULL AND ' || COLUMN_NAME || ' IS NULL)'
                     WHEN 'CODE_MAPPED'  THEN '(NULLIF(TRIM(' || COLUMN_NAME || '__SRC), '''') IS NOT NULL AND ' || COLUMN_NAME || ' IS NULL)'
                     WHEN 'MIN_VALUE'    THEN COLUMN_NAME || ' < ' || RULE_ARG
                     WHEN 'EXPRESSION'   THEN 'NOT COALESCE((' || RULE_ARG || '), TRUE)'   -- cannot evaluate = pass
                   END AS FAIL_CONDITION
              FROM <% db %>.CONFIG.CFG_DQ_RULE
             WHERE TARGET_TABLE = :v_target
               AND IS_ACTIVE
               AND (FEED_ID IS NULL OR FEED_ID = :P_FEED_ID)
               AND COLUMN_NAME IN (SELECT TARGET_COLUMN FROM <% db %>.CONFIG.CFG_COLUMN_MAP WHERE FEED_ID = :P_FEED_ID));

    -- the SELECT that converts RAW rows; {SRC} becomes the RAW table (step 4) or the stream (step 5)
    v_raw_fq       := '<% db %>.RAW.' || v_raw_table;
    v_wrk          := '<% db %>.STAGING.WRK_' || P_FEED_ID;
    v_trailer_cols := IFF(v_has_trailer,
                          'COALESCE(s.' || v_trl_marker || ', '''') = ''TRAILER'' AS _IS_TRAILER, s.' || v_trl_count || '::VARCHAR AS _TRAILER_COUNT',
                          'FALSE AS _IS_TRAILER, NULL::VARCHAR AS _TRAILER_COUNT');
    v_flatten_sql  := IFF(v_flatten IS NULL, '', ', LATERAL FLATTEN(INPUT => s.' || v_flatten || ', OUTER => TRUE) l');
    v_market_join  := IFF(v_has_market > 0, ' LEFT JOIN <% db %>.CONFIG.CFG_MARKET mk ON mk.MARKET_CODE = r.MARKET_CODE__SRC', '');
    v_select := 'SELECT SEQ8() AS _WRK_ID, r.*, ' || v_typed_cols
             || ', FALSE AS IS_DUPLICATE, TRUE AS _FILE_TRAILER_OK, ARRAY_CONSTRUCT() AS REJECT_RULES, ARRAY_CONSTRUCT() AS WARN_RULES'
             || ' FROM (SELECT ' || v_src_cols || ', s.SOURCE_FILE_NAME, s.SOURCE_ROW_NUM, s.LOAD_TS AS RAW_LOAD_TS, ' || v_trailer_cols
             || ' FROM {SRC} s LEFT JOIN <% db %>.CONFIG.CFG_MARKET m ON m.MARKET_CODE = UPPER(SPLIT_PART(s.SOURCE_FILE_NAME, ''/'', -3))'
             || v_flatten_sql || ') r' || v_market_join || ' ' || COALESCE(v_code_joins, '');

    -- ---------------------------------------------------------------- 4 empty work table
    v_step := '4 create work table';
    v_sql := 'CREATE OR REPLACE TRANSIENT TABLE ' || v_wrk || ' AS ' || REPLACE(v_select, '{SRC}', v_raw_fq) || ' LIMIT 0';
    EXECUTE IMMEDIATE :v_sql;      -- DDL: must run before the transaction (DDL would commit it)

    BEGIN TRANSACTION;

    -- ---------------------------------------------------------------- 5 stream -> work table
    v_step := '5 read stream';
    v_sql := 'INSERT INTO ' || v_wrk || ' ' || REPLACE(v_select, '{SRC}', '<% db %>.RAW.' || v_stream);
    EXECUTE IMMEDIATE :v_sql;

    -- ---------------------------------------------------------------- 6 anything read?
    -- RAW is never modified (it stays exactly as received). Note: any UPDATE on a RAW table
    -- makes SYSTEM$STREAM_HAS_DATA say TRUE without giving rows, so such a run reads 0 rows:
    -- commit (moves the stream past it) and stop without logging an empty run.
    v_step := '6 check rows read';
    SELECT COUNT(*) INTO :v_rows_read FROM IDENTIFIER(:v_wrk);
    IF (v_rows_read = 0) THEN
        COMMIT;
        RETURN OBJECT_CONSTRUCT('feed', P_FEED_ID, 'status', 'NO_NEW_DATA');
    END IF;

    -- ---------------------------------------------------------------- 7 file check
    v_step := '7 file check';
    INSERT INTO <% db %>.AUDIT.FILE_CHECK
          (RUN_ID, BATCH_ID, FEED_ID, SOURCE_FILE_NAME, RAW_LOAD_TS, DATA_ROWS, TRAILER_ROW_COUNT, CHECK_STATUS, CHECKED_TS)
    SELECT :v_run_id, :v_batch_id, :P_FEED_ID, SOURCE_FILE_NAME, MIN(RAW_LOAD_TS),
           COUNT(DISTINCT IFF(_IS_TRAILER, NULL, SOURCE_ROW_NUM))              AS DATA_ROWS,
           MAX(IFF(_IS_TRAILER, TRY_TO_NUMBER(_TRAILER_COUNT), NULL))          AS TRAILER_ROWS,
           CASE WHEN NOT :v_has_trailer          THEN 'OK'
                WHEN COUNT_IF(_IS_TRAILER) = 0   THEN 'TRAILER_MISSING'
                WHEN TRAILER_ROWS = DATA_ROWS    THEN 'OK'
                ELSE 'TRAILER_MISMATCH' END,
           SYSDATE()
      FROM IDENTIFIER(:v_wrk)
     GROUP BY SOURCE_FILE_NAME;

    UPDATE IDENTIFIER(:v_wrk) w
       SET _FILE_TRAILER_OK = (f.CHECK_STATUS = 'OK')
      FROM <% db %>.AUDIT.FILE_CHECK f
     WHERE f.RUN_ID = :v_run_id AND f.SOURCE_FILE_NAME = w.SOURCE_FILE_NAME;

    -- schema drift (JSON feeds): the fields in each new file vs every field this feed sent
    -- before (all other files already in RAW). First file ever = the baseline, nothing flagged.
    -- The rows still load (the mapping ignores unknown fields); the alert says "look at this".
    IF (v_is_json > 0) THEN
        UPDATE <% db %>.AUDIT.FILE_CHECK f
           SET JSON_KEYS       = k.KEYS,
               NEW_JSON_FIELDS = IFF(h.KNOWN IS NULL, ARRAY_CONSTRUCT(), ARRAY_EXCEPT(k.KEYS, h.KNOWN)),
               CHECK_STATUS    = IFF(f.CHECK_STATUS = 'OK' AND h.KNOWN IS NOT NULL
                                     AND ARRAY_SIZE(ARRAY_EXCEPT(k.KEYS, h.KNOWN)) > 0,
                                     'SCHEMA_DRIFT', f.CHECK_STATUS)
          FROM (SELECT SOURCE_FILE_NAME, ARRAY_UNION_AGG(OBJECT_KEYS(RAW_DATA)) AS KEYS
                  FROM IDENTIFIER(:v_raw_fq)
                 WHERE SOURCE_FILE_NAME IN (SELECT SOURCE_FILE_NAME FROM <% db %>.AUDIT.FILE_CHECK WHERE RUN_ID = :v_run_id)
                 GROUP BY SOURCE_FILE_NAME) k,
               (SELECT IFF(COUNT(*) = 0, NULL, ARRAY_UNION_AGG(OBJECT_KEYS(RAW_DATA))) AS KNOWN   -- no history = NULL
                  FROM IDENTIFIER(:v_raw_fq)
                 WHERE SOURCE_FILE_NAME NOT IN (SELECT SOURCE_FILE_NAME FROM <% db %>.AUDIT.FILE_CHECK WHERE RUN_ID = :v_run_id)) h
         WHERE f.RUN_ID = :v_run_id AND f.SOURCE_FILE_NAME = k.SOURCE_FILE_NAME;
    END IF;

    -- ---------------------------------------------------------------- 8 trailer rows are not data
    v_step := '8 remove trailer rows';
    DELETE FROM IDENTIFIER(:v_wrk) WHERE _IS_TRAILER;

    -- ---------------------------------------------------------------- 9 DQ rules
    v_step := '9 apply DQ rules';
    v_sql := 'UPDATE ' || v_wrk || ' SET '
          || 'REJECT_RULES = ARRAY_CAT(ARRAY_CONSTRUCT_COMPACT(' || v_key_checks
          ||     ', IFF(NOT _FILE_TRAILER_OK, ''FW_TRAILER_MISMATCH'', NULL)), ARRAY_CONSTRUCT_COMPACT(' || COALESCE(v_reject_rules, '') || ')), '
          || 'WARN_RULES = ARRAY_CONSTRUCT_COMPACT(' || COALESCE(v_warn_rules, '') || ')';
    EXECUTE IMMEDIATE :v_sql;

    -- ---------------------------------------------------------------- 10 duplicates
    v_step := '10 mark duplicates';
    v_sql := 'UPDATE ' || v_wrk || ' w SET IS_DUPLICATE = TRUE FROM ('
          || 'SELECT _WRK_ID FROM ' || v_wrk || ' WHERE ARRAY_SIZE(REJECT_RULES) = 0 '
          || 'QUALIFY ROW_NUMBER() OVER (PARTITION BY ' || v_key_part
          || ' ORDER BY RAW_LOAD_TS DESC, SOURCE_FILE_NAME DESC, SOURCE_ROW_NUM DESC) > 1) d '
          || 'WHERE w._WRK_ID = d._WRK_ID';
    EXECUTE IMMEDIATE :v_sql;

    -- ---------------------------------------------------------------- 11 counts
    v_step := '11 count';
    SELECT COUNT(*),
           COUNT_IF(ARRAY_SIZE(REJECT_RULES) > 0),
           COUNT_IF(ARRAY_SIZE(REJECT_RULES) = 0 AND NOT IS_DUPLICATE AND ARRAY_SIZE(WARN_RULES) > 0),
           COUNT_IF(IS_DUPLICATE),
           COUNT(DISTINCT SOURCE_FILE_NAME)
      INTO :v_rows_read, :v_rows_rejected, :v_rows_warned, :v_rows_dup, :v_files
      FROM IDENTIFIER(:v_wrk);

    -- per file: how many data lines were rejected? Above the feed's MAX_REJECT_PCT the file
    -- itself looks broken (e.g. columns swapped): HIGH_REJECT_RATE, so someone checks the layout.
    UPDATE <% db %>.AUDIT.FILE_CHECK f
       SET ROWS_REJECTED = r.REJ,
           REJECT_PCT    = ROUND(100 * r.REJ / NULLIF(f.DATA_ROWS, 0), 2),
           CHECK_STATUS  = IFF(f.CHECK_STATUS IN ('OK', 'SCHEMA_DRIFT')
                               AND 100 * r.REJ / NULLIF(f.DATA_ROWS, 0) > :v_max_rej_pct,
                               'HIGH_REJECT_RATE', f.CHECK_STATUS)
      FROM (SELECT SOURCE_FILE_NAME, COUNT(DISTINCT IFF(ARRAY_SIZE(REJECT_RULES) > 0, SOURCE_ROW_NUM, NULL)) AS REJ
              FROM IDENTIFIER(:v_wrk) GROUP BY SOURCE_FILE_NAME) r
     WHERE f.RUN_ID = :v_run_id AND f.SOURCE_FILE_NAME = r.SOURCE_FILE_NAME;

    SELECT COUNT_IF(CHECK_STATUS <> 'OK'),
           COUNT_IF(CHECK_STATUS IN ('TRAILER_MISSING', 'TRAILER_MISMATCH', 'HIGH_REJECT_RATE')),
           COUNT_IF(CHECK_STATUS = 'SCHEMA_DRIFT')
      INTO :v_files_bad, :v_files_held, :v_files_drift
      FROM <% db %>.AUDIT.FILE_CHECK WHERE RUN_ID = :v_run_id;

    -- ---------------------------------------------------------------- 12 rejected -> QUARANTINE
    v_step := '12 quarantine';
    v_sql := 'INSERT INTO <% db %>.QUARANTINE.REJECTED_ROW (RUN_ID, BATCH_ID, FEED_ID, TARGET_TABLE, SOURCE_FILE_NAME, '
          || 'SOURCE_ROW_NUM, RULE_ID, RULE_TYPE, COLUMN_NAME, RULE_DESCRIPTION, FAILED_VALUE, SOURCE_VALUES, REJECTED_TS) '
          || 'SELECT ''' || v_run_id || ''', ''' || v_batch_id || ''', ''' || P_FEED_ID || ''', ''' || v_target || ''', '
          || 'x.SOURCE_FILE_NAME, x.SOURCE_ROW_NUM, x.RULE_ID_, COALESCE(d.RULE_TYPE, ''BUILT_IN''), d.COLUMN_NAME, '
          || 'COALESCE(d.DESCRIPTION, IFF(x.RULE_ID_ = ''FW_TRAILER_MISMATCH'', '
          ||     '''File trailer count does not match its data rows: whole file rejected'', ''A business key column is empty'')), '
          || 'GET(x.SRC_OBJ, d.COLUMN_NAME)::VARCHAR, x.SRC_OBJ, SYSDATE() '
          || 'FROM (SELECT w.SOURCE_FILE_NAME, w.SOURCE_ROW_NUM, f.VALUE::VARCHAR AS RULE_ID_, ' || v_src_obj || ' AS SRC_OBJ '
          ||       'FROM ' || v_wrk || ' w, LATERAL FLATTEN(INPUT => w.REJECT_RULES) f) x '
          || 'LEFT JOIN <% db %>.CONFIG.CFG_DQ_RULE d ON d.RULE_ID = x.RULE_ID_';
    EXECUTE IMMEDIATE :v_sql;

    -- ---------------------------------------------------------------- 13 good rows -> SILVER
    v_step := '13 merge into SILVER';
    v_sql := 'MERGE INTO <% db %>.SILVER.' || v_target || ' t USING ('
          || 'SELECT ' || v_target_cols || ', ' || v_hash_expr || ' AS ROW_HASH, '
          || 'NULLIF(ARRAY_TO_STRING(WARN_RULES, '',''), '''') AS DQ_WARNINGS, SOURCE_FILE_NAME, SOURCE_ROW_NUM, RAW_LOAD_TS '
          || 'FROM ' || v_wrk || ' WHERE ARRAY_SIZE(REJECT_RULES) = 0 AND NOT IS_DUPLICATE) s '
          || 'ON ' || v_key_join || ' '
          || 'WHEN MATCHED AND t.ROW_HASH IS DISTINCT FROM s.ROW_HASH THEN UPDATE SET ' || v_set_cols
          || ', ROW_HASH = s.ROW_HASH, DQ_WARNINGS = s.DQ_WARNINGS, SOURCE_FILE_NAME = s.SOURCE_FILE_NAME, '
          || 'SOURCE_ROW_NUM = s.SOURCE_ROW_NUM, RAW_LOAD_TS = s.RAW_LOAD_TS, BATCH_ID = ''' || v_batch_id || ''', UPDATED_TS = SYSDATE() '
          || 'WHEN NOT MATCHED THEN INSERT (' || v_target_cols
          || ', ROW_HASH, DQ_WARNINGS, SOURCE_FILE_NAME, SOURCE_ROW_NUM, RAW_LOAD_TS, BATCH_ID, INSERTED_TS, UPDATED_TS) '
          || 'VALUES (' || v_ins_vals || ', s.ROW_HASH, s.DQ_WARNINGS, s.SOURCE_FILE_NAME, s.SOURCE_ROW_NUM, s.RAW_LOAD_TS, '''
          || v_batch_id || ''', SYSDATE(), SYSDATE())';
    EXECUTE IMMEDIATE :v_sql;
    SELECT "number of rows inserted", "number of rows updated"
      INTO :v_rows_ins, :v_rows_upd
      FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()));

    -- ---------------------------------------------------------------- 14 log the run
    v_step := '14 audit';
    v_status := CASE WHEN v_rows_rejected > 0 OR v_files_held > 0 THEN 'SUCCESS_WITH_REJECTS'
                     WHEN v_files_drift > 0                        THEN 'SUCCESS_WITH_WARNINGS'
                     ELSE 'SUCCESS' END;
    INSERT INTO <% db %>.AUDIT.FRAMEWORK_RUN
          (RUN_ID, BATCH_ID, FEED_ID, TARGET_TABLE, STATUS, FILES_PROCESSED, FILES_FAILED_CHECK,
           ROWS_READ, ROWS_REJECTED, ROWS_WARNED, ROWS_DUPLICATE, ROWS_INSERTED, ROWS_UPDATED, ROWS_UNCHANGED,
           START_TS, END_TS)
    VALUES (:v_run_id, :v_batch_id, :P_FEED_ID, :v_target, :v_status, :v_files, :v_files_bad,
            :v_rows_read, :v_rows_rejected, :v_rows_warned, :v_rows_dup, :v_rows_ins, :v_rows_upd,
            :v_rows_read - :v_rows_rejected - :v_rows_dup - :v_rows_ins - :v_rows_upd,
            :v_start_ts, SYSDATE());

    COMMIT;

    RETURN OBJECT_CONSTRUCT('feed', P_FEED_ID, 'status', v_status, 'batch_id', v_batch_id,
                            'files', v_files, 'files_failed_check', v_files_bad, 'files_schema_drift', v_files_drift,
                            'read', v_rows_read, 'rejected', v_rows_rejected, 'warned', v_rows_warned,
                            'duplicates', v_rows_dup, 'inserted', v_rows_ins, 'updated', v_rows_upd);

EXCEPTION
    WHEN OTHER THEN
        ROLLBACK;                                  -- stream not consumed: the rows are retried next run
        v_err := SQLERRM;
        INSERT INTO <% db %>.AUDIT.FRAMEWORK_RUN
              (RUN_ID, BATCH_ID, FEED_ID, TARGET_TABLE, STATUS, START_TS, END_TS, ERROR_STEP, ERROR_MESSAGE)
        VALUES (:v_run_id, :v_batch_id, :P_FEED_ID, :v_target, 'FAILED', :v_start_ts, SYSDATE(), :v_step, :v_err);
        RETURN OBJECT_CONSTRUCT('feed', P_FEED_ID, 'status', 'FAILED', 'step', v_step, 'error', v_err);
END;
$$;
