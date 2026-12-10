# RideLake from scratch: everything we built, in order, explained

This is a **learning document**. It follows the project in the order it was built, from an empty Snowflake trial account to a running, automatic platform. For every step you get: what we wanted, what we built, **why**, how it works, how to check it, and what went wrong.

The reference manual with every command is [RIDELAKE_GUIDE.md](RIDELAKE_GUIDE.md). Read this file first; use the guide later to look things up.

**Contents**

0. [The project in one minute](#0-the-project-in-one-minute)
1. [Words you need (glossary)](#1-words-you-need-glossary)
2. [The big picture](#2-the-big-picture)
3. [Build, step by step](#3-build-step-by-step) (steps 1 to 17)
4. [What happens when a file arrives](#4-what-happens-when-a-file-arrives)
5. [Mistakes we made, and what each taught us](#5-mistakes-we-made-and-what-each-taught-us)
6. [What we did not do, and why](#6-what-we-did-not-do-and-why)
7. [Test yourself](#7-test-yourself)
8. [How to explain the project in 2 minutes](#8-how-to-explain-the-project-in-2-minutes)

---

## 0. The project in one minute

**RideLake** is a data platform for a made-up company that organises rides for patients (non-emergency medical transport, NEMT). Four vendors drive the patients. **Each vendor sends its own file format**, every day, for each US state it serves (Texas, Florida, Georgia, Ohio, Arizona).

The job: take those four different files and turn them into **one trusted dataset** that a manager can look at, and do it **automatically**, with checks, a log of everything, and alerts.

```
4 vendors, 4 file formats  →  S3  →  Snowflake  →  clean data  →  star schema  →  dashboard
```

All data is synthetic (made with a Python generator). Nothing is real.

---

## 1. Words you need (glossary)

Learn these first. Every later step uses them.

| Word | Simple meaning |
|---|---|
| **Account** | Your whole Snowflake. Everything lives inside it. |
| **Database / schema** | Folders for tables. A database holds schemas, a schema holds tables. `RIDELAKE_DEV.RAW.SWIFTRIDE_TRIPS` = database.schema.table. |
| **Warehouse** | The **computer** that runs your queries. It costs credits only while running, and it switches off by itself (auto-suspend). |
| **Role** | A set of permissions. You work "as" a role. The setup scripts create several `RL_` roles, but daily work uses **one role: `RL_RIDELAKE_ADMIN`** (`RL_DBT` is granted to it for the dbt run). |
| **S3** | Amazon's file storage (AWS). Files sit in a **bucket**. |
| **IAM role (AWS)** | Permission inside AWS. Snowflake "assumes" it to read your bucket, so you never give Snowflake a password. |
| **Storage integration** | Snowflake's side of that permission (a key to read a bucket). |
| **Stage** | A named pointer to a folder of files, e.g. "the SwiftRide folder in S3". |
| **File format** | Instructions for reading a file (CSV, pipe-separated, JSON). |
| **Snowpipe (pipe)** | A robot that loads every new file from a stage into a table, by itself. |
| **Stream** | A "what's new?" notebook on a table. It remembers which rows are new since you last read it. This is **CDC** (change data capture). |
| **Task** | An alarm clock: "run this SQL every N minutes". Tasks can be linked into a **task graph**. |
| **Stored procedure** | A program saved inside Snowflake (we wrote one in SQL). |
| **Transaction** | A group of changes that succeed together or not at all (commit / rollback). |
| **MERGE** | "Insert new rows, update changed rows" in one statement. |
| **Iceberg** | An open table format. The data files (Parquet) sit in **your** bucket, so other tools can read them too. |
| **External volume** | Snowflake's key to **write** Iceberg files into your bucket. |
| **Dynamic table** | A table where you write the `SELECT` once and Snowflake keeps it up to date. |
| **dbt** | A tool that turns `SELECT` files into tables, in the right order, and runs tests on them. |
| **Tag** | A label you stick on a column, e.g. "this is personal data". |
| **Streamlit** | Python web pages. In Snowflake they run inside Snowflake. |
| **CLI** | Command-line tool. We use the Snowflake CLI (`snow`) and AWS CLI (`aws`). |
| **Environment** | DEV is for practice, PROD is for real data. Both are in the same account with identical objects. Only the database name differs (`RIDELAKE_DEV` / `RIDELAKE_PROD`, the `<% db %>` placeholder in the scripts). PROD reads the `prod/` folder of the landing bucket. |
| **Medallion layers** | RAW (as received) → SILVER (clean) → GOLD (ready for reports). See below. |
| **Star schema** | `FCT_` tables hold events and numbers (trips, invoices, complaints). `DIM_` tables hold descriptions (who, where, when). This is the shape of GOLD. |
| **Config table** | A table that holds settings instead of code (which feed, which columns, which rules). Lives in the `CONFIG` schema (`CFG_VENDOR`, `CFG_MARKET`, ...). |
| **Quarantine** | A box for bad rows, kept together with the rule that rejected them. `QUARANTINE.REJECTED_ROW`. |
| **Audit tables** | The run log: what ran, which files arrived, and their status. `AUDIT.FRAMEWORK_RUN`, `FILE_CHECK`, `FILE_ARRIVAL`. |
| **Change tracking** | Snowflake remembers which rows changed, so a dynamic table can refresh only the changes (incremental). Switched on for the SILVER tables. |
| **Task graph finalizer** | A task that always runs last, even after a failure. `TSK_FINALIZE` does the arrival check and writes the problem log. |
| **Managed access schema** | A schema where only the schema owner decides who gets access. RAW, SILVER and QUARANTINE are like this. |
| **Notification integration** | Snowflake's permission to send email. `RIDELAKE_EMAIL_INT`; today only the account budget email uses it. |
| **Resource monitor** | A credit limit on a warehouse: warns or suspends it at a set percentage. `RM_RIDELAKE`, `RM_RIDELAKE_ADHOC`. |
| **Account budget** | The 50 credits/month limit. Snowflake emails you when it projects the month will pass it. Admin → Cost Management. |

### The layers (the "medallion" idea)

```
RAW     = exactly what the vendor sent (nothing changed, all text)      "the original"
SILVER  = clean, typed, one standard shape for all vendors               "the trusted copy"
GOLD    = reshaped for questions managers ask (star schema)              "the report-ready copy"
```

Why layers? If something is wrong later, you can always go back to RAW and replay. Each layer has one job.

### Where to see everything in Snowsight

| What | Where |
|---|---|
| Databases and schemas | Catalog → Database Explorer: `RIDELAKE_DEV`, `RIDELAKE_PROD` |
| Schemas inside each | LANDING, RAW, STAGING, AUDIT, QUARANTINE, SILVER, GOLD, CONFIG, FRAMEWORK, OPS, GOVERNANCE, APPS |
| Warehouses | Compute → Warehouses: `WH_RIDELAKE_ELT`, `_DBT`, `_APP`, `_ADHOC`, `_DEPLOY` |
| Roles | Admin → Users & Roles, or `SHOW ROLES LIKE 'RL_%';` |
| Where the files come from (S3) | `DESC STAGE <db>.LANDING.STG_SWIFTRIDE;` — the URL shows `s3://ridelake-landing1/...` |
| Pipes | `SHOW PIPES IN SCHEMA <db>.LANDING;` |
| Tasks | Data Pipeline → Tasks, or `SHOW TASKS IN DATABASE <db>;` |
| Dynamic tables | GOLD → a dynamic table → Refresh History and Graph tabs |
| Bad rows | QUARANTINE → REJECTED_ROW |
| Run log | AUDIT → FRAMEWORK_RUN, FILE_CHECK, FILE_ARRIVAL |
| Cost | Admin → Cost Management (account budget and resource monitors) |
| Dashboard | Projects → Streamlit → RideLake dashboard |

---

## 2. The big picture

```
 VENDORS                AWS                          SNOWFLAKE
 ───────                ───                          ─────────
 4 file formats  ──►  S3 landing bucket
                       ridelake-landing1
                          │ "new file" event (SQS)
                          ▼
                    ① SNOWPIPE ─────────────────►  RAW tables (13) + STREAMS (13)
                                                       │  task graph, every 5 min, only if new rows
                                                       ▼
                                          ② FRAMEWORK  (stored procedure + CONFIG rules)
                                              STAGING → rules → AUDIT log
                                                       ├──► QUARANTINE  (bad rows)
                                                       ▼
                       S3 iceberg bucket  ◄────  SILVER  (Iceberg tables, 4)
                       ridelake-iceberg1             │
                                                     ▼
                                          ③ GOLD  (dbt dynamic tables: star schema)
                                                     │
                                                     ▼
                                          ④ Streamlit dashboard  (+ problem log)
```

Two environments use the same code: **RIDELAKE_DEV** (workshop) and **RIDELAKE_PROD** (the real copy). A third, **RIDELAKE_TEST**, was used to rehearse and has been **removed** (only DEV and PROD remain).

---

## 3. Build, step by step

### Step 1. Design and test data

**Goal:** know what we are building before building it.

**What we built**
- A design document and a diagram.
- A Python generator, [sample-data/generate_vendor_files.py](../sample-data/generate_vendor_files.py), that writes **4 batches of fake vendor files** (109 files in total) using the Faker library. It is deterministic: running it again gives the same files.
- A manifest listing every file, its row count, and every **planted defect** (a deliberately bad row).

**The four vendors and their formats** (the heart of the project)

| Vendor | Format | Trip date looks like | Special |
|---|---|---|---|
| SwiftRide Health | CSV with a header line | `12/01/2026` | local times |
| MedMove Transit | pipe `|` separated, **no header** | `20261201` | 2 name columns |
| CareWheels | **JSON lines**, nested | `2026-12-01T10:37:00-07:00` | each trip has a list of legs |
| TransitPlus NEMT | CSV with a **TRAILER** line at the end | UTC timestamps | "Last, First" names; the trailer says how many rows to expect |

Plus one shared **reference file** (fleet size per vendor and vehicle type).

**The 4 batches**
- Batch 1: the first normal load.
- Batch 2: a day with **planted bad rows** (missing member, impossible date, negative miles, unknown status, duplicates). Used to show the quality checks working.
- Batches 3 and 4: clean normal days.

**Why:** you can only prove a pipeline catches problems if you know which problems you planted.

---

### Step 2. AWS: the buckets and permissions

**Goal:** a place for vendor files, a place for Snowflake to write Iceberg files, and safe permissions.

**What we built** (one CloudFormation file, [infra/aws/ridelake-aws.yaml](../infra/aws/ridelake-aws.yaml))
- **Two S3 buckets**: `ridelake-landing1` (vendor files in) and `ridelake-iceberg1` (SILVER data out).
- **Two IAM roles**: one that may only **read** the landing bucket, one that may **read and write** the Iceberg bucket.
- An **S3 event** that tells Snowflake when a file arrives (via SQS).
- A **30-day cleanup rule** on the landing bucket.
- An AWS budget (its alert email is optional and not set yet).

**Why two buckets:** different permissions (read-only vs read-write) and different lifetimes (landing files are temporary, Iceberg files are kept).

**Why region ap-south-1 (Mumbai):** the Snowflake account is in Mumbai. S3 events and Iceberg only work when both are in the same region. We first used us-east-1, then moved.

**Why three phases:** the roles must trust Snowflake's identity, but you only learn that identity *after* creating the Snowflake objects. So:
1. Create the stack with roles that trust your own account.
2. Create the Snowflake integration, read its IAM user and **external ID**, redeploy so the roles trust Snowflake.
3. After the pipes exist, copy their queue ARN into the stack so S3 can notify Snowflake.

---

### Step 3. Connect to Snowflake with a key pair

**What we did:** created an RSA key pair (`ridelake.py snowflake keygen`), put the **public** key on your Snowflake user, kept the **private** key in `~/.snowflake/keys/`, and made a CLI connection called **`ridelake`**.

**Why a key pair and not a password:** scripts and CI/CD can log in without typing a password or MFA code. The private key never goes into Git.

**Check:** `python ridelake.py snowflake check`.

---

### Step 4. Snowflake account objects

**Goal:** the foundation, created once for the whole account ([snowflake/00_account/](../snowflake/00_account/)).

| Object | What | Why |
|---|---|---|
| **12 roles** | `RL_RIDELAKE_ADMIN` owns everything; `RL_ENGINEER`, `RL_ANALYST`, `RL_PIPELINE`, `RL_DBT`, `RL_APP`, `RL_DEPLOY`, and 5 market roles | least privilege: each tool gets only what it needs |
| **5 warehouses** (all X-Small) | `ELT` (pipeline), `DBT`, `APP` (dashboard), `ADHOC`, `DEPLOY` | cost is visible per workload; one busy job can't slow another |
| **Resource monitors** | no email; **stops the warehouses at 100 %** | a trial has limited credits; this is the safety net |
| **Account budget** | 50 credits per month, email when the projection passes it | also covers serverless things (Snowpipe, tasks) |
| **Storage integration** `RIDELAKE_S3_INT` | permission to **read** the landing bucket | no AWS keys stored in Snowflake |
| **External volume** `RIDELAKE_ICEBERG_VOL` | permission to **write** Iceberg files | SILVER lives in your bucket |
| **Databases** `RIDELAKE_DEV`, `RIDELAKE_PROD` | each with 12 schemas: LANDING, RAW, STAGING, CONFIG, FRAMEWORK, QUARANTINE, AUDIT, SILVER, GOLD, GOVERNANCE, APPS, OPS | identical structure in both environments |

**How it is run:** every object is a SQL file, run by the Snowflake CLI in numbered order. Nothing was created by clicking in Snowsight, so the whole thing can be rebuilt in a new account with the same commands.

**The `<% db %>` placeholder:** the SQL files contain `<% db %>` instead of a database name. The CLI replaces it when you run `snow sql --filename file.sql -D db=RIDELAKE_DEV`. One set of files serves every environment. See the guide for the other placeholders.

---

### Step 5. LANDING and RAW: loading files automatically

**Goal:** a file dropped in S3 appears in a Snowflake table within about a minute, with no human action.

**What we built** (files in [snowflake/02_landing/](../snowflake/02_landing/) and [snowflake/03_raw/](../snowflake/03_raw/))

| # | Object | Count | Job |
|---|---|---|---|
| ① | **File formats** | 4 | how to read each vendor's files |
| ② | **Stages** | 5 | pointers to `s3://ridelake-landing1/<vendor>/` (uses the storage integration) |
| ③ | **RAW tables** | 13 | one per feed (4 vendors x 3 feeds + the reference file) |
| ④ | **Streams** | 13 | one per RAW table: "which rows are new?" |
| ⑤ | **Pipes** | 13 | `COPY INTO` the RAW table whenever a new file appears in the stage folder |
| ⑥ | **Grants** | | who can read RAW |

**How a pipe is "attached":** its text says `COPY INTO RAW.SWIFTRIDE_TRIPS FROM @STG_SWIFTRIDE/trips/ FILE_FORMAT = ...`. That one statement connects a stage folder, a file format and a table. S3 sends an event to a Snowflake queue; the queue wakes the pipe whose folder matches.

**RAW design decisions**
- **All columns are text (`VARCHAR`).** A bad value like `13/01/2026` still loads, and our quality rules catch it later. A typed table would reject the whole file.
- Extra columns record the **source file name**, the **line number** and the **load time**, so every row can be traced back.
- `ON_ERROR = SKIP_FILE`: a broken file is skipped and its first error shows in `COPY_HISTORY`.
- Pipes are created with `IF NOT EXISTS`, never replaced: re-creating a pipe resets its load history and could reload old files.

**Check:** `python ridelake.py aws upload 1`, wait a minute, then `python ridelake.py snowflake load-status --batch 1`. Batch 1 loaded 28 of 28 files.

---

### Step 6. CONFIG: the rules live in tables, not in code

**The problem:** the same fact looks different in every vendor's file.

| Same fact | SwiftRide | MedMove | CareWheels | TransitPlus |
|---|---|---|---|---|
| Status "completed" | `CMP` | `COMP` | `COMPLETED` | `Completed` |
| Member name | one column | two columns | JSON `name.first` | `Morales, Ashley` |

Without config you would write 13 programs full of `CASE` statements, and a new program for every new vendor.

**The idea:** write **one** generic program, and put the differences in tables. A new vendor means **new rows, not new code**. This is a *config-driven framework*.

**The 6 CONFIG tables** ([snowflake/04_config/](../snowflake/04_config/))

| Table | Rows | One row means |
|---|---|---|
| `CFG_VENDOR` | 5 | a vendor and how its times are written |
| `CFG_MARKET` | 5 | a state and its time zone (TX = Chicago, AZ = Phoenix) |
| `CFG_FILE_FEED` | 13 | a feed: its RAW table, stream, SILVER target, business key, expected markets |
| `CFG_COLUMN_MAP` | 128 | how one RAW column becomes one SILVER column (expression + conversion rule) |
| `CFG_CODE_MAP` | 24 | vendor code → standard code (`CMP` → `COMPLETED`) |
| `CFG_DQ_RULE` | 21 | a quality rule: `REJECT` (row goes to quarantine) or `WARN` (kept, flagged) |

The rows are loaded with **MERGE**, so re-running the script is safe. To change a rule, you edit the SQL file and redeploy, never the table by hand, so Git always shows the truth.

---

### Step 7. SILVER: clean data in Iceberg tables

**Goal:** one clean, typed table per entity for **all vendors together**.

**Tables:** `TRIP`, `INVOICE`, `COMPLAINT`, `VENDOR_FLEET` ([snowflake/06_silver/](../snowflake/06_silver/)).

**What Iceberg means here:** the tables are created with `CATALOG = 'SNOWFLAKE'` and our `EXTERNAL_VOLUME`. Snowflake manages the table, but the **data files (Parquet) and metadata are written to your bucket** `ridelake-iceberg1`. You can see them with `aws s3 ls`.

**Why Iceberg:** the data is not locked inside Snowflake. Another engine could read the same files. It also shows you understand open table formats.

**Every SILVER row has lineage columns:** `BATCH_ID`, source file name, and a `ROW_HASH` (a fingerprint of the business columns, used to detect real changes).

---

### Step 8. The framework: moving RAW to SILVER

**Goal:** one program that does the whole job for any feed, safely.

**Supporting tables**
- `AUDIT.FRAMEWORK_RUN`: one row per feed per run (rows read, rejected, inserted, updated, status, errors).
- `AUDIT.FILE_CHECK`: one row per vendor file (does the row count match the trailer? reject %? new JSON fields?).
- `AUDIT.FILE_ARRIVAL`: one row per **expected** file per day (received, late, missing, empty, failed).
- `QUARANTINE.REJECTED_ROW`: every rejected row with the rule, the file, the line number and all its values.

**The procedure `SP_RUN_FEED(feed)`, in plain steps**

1. Read the feed's rows from CONFIG.
2. Is there anything new in the stream? If not, stop (costs almost nothing).
3. **Turn CONFIG into SQL text** (dynamic SQL): the column map becomes `TRY_TO_DATE(...)`, `CONVERT_TIMEZONE(...)`, code joins, and the rules become checks.
4. Create an empty **STAGING** work table with the right columns.
5. `BEGIN TRANSACTION`.
6. Read the new rows from the stream into the work table. Keep both the original text and the converted value.
7. Check each file against its trailer row count (TransitPlus).
8. Remove trailer lines (they aren't data).
9. Apply the rules: each row gets a list of rules it broke.
10. **Duplicates**: same business key twice → keep the newest.
11. Count rows read, rejected, warned, duplicate.
12. **Rejected rows → QUARANTINE** (one line per broken rule).
13. **Good rows → SILVER with MERGE**: insert new rows; update only when the `ROW_HASH` really changed; otherwise leave the row alone.
14. Write the run into AUDIT.
15. `COMMIT`. **This is the moment the stream moves forward**, so the same rows are never processed twice. If anything fails: `ROLLBACK`, the stream stays where it was, and the rows are retried next time.

**Why a transaction plus a stream:** a stream only advances when the statement that read it commits. A failure therefore never loses or skips data.

**`TRY_` functions:** `TRY_TO_DATE('13/01/2026', ...)` returns NULL instead of failing. "The source had a value but the converted value is NULL" is exactly how the framework recognises a bad value.

**Other procedures**
- `SP_RUN_ALL()`: every active feed.
- `SP_RUN_TARGET('TRIP')`: all feeds that fill one SILVER table (used by the task graph).
- `SP_CHECK_FILE_ARRIVAL(date)`: which expected files came (reads `COPY_HISTORY`).
- `SP_RELOAD_FILE(key)`: force-load a file that a vendor resent under the same name (Snowpipe skips known names).

**Extra file-level checks:** reject-rate (more than 25 % rejected = suspicious file), schema drift (a JSON file with a field never seen before), trailer mismatch, missing/late files.

**Why `EXECUTE AS OWNER`:** the procedure runs with its owner's rights, so whoever calls it needs only permission to call it, not access to the tables behind it.

---

### Step 9. Rehearsing in a test database

**Problem:** batches 2 to 4 were saved for demos to your team lead and manager. Testing the framework on them would use them up.

**What we did:** built **RIDELAKE_TEST** (since removed) with the same scripts. The only difference: its pipes read from an internal stage (files put there with `PUT`) instead of S3. We replayed all four batches there.

**What batch 2 produced** (the planted problems, each caught by a named rule)

| Planted problem | Caught by |
|---|---|
| missing member id | `DQ_TRIP_001` → quarantine |
| date `13/01/2026` | `DQ_TRIP_002` → quarantine |
| unknown status `PND` | `DQ_TRIP_008` → quarantine |
| negative miles | `DQ_TRIP_007` → quarantine |
| drop-off before pickup | `DQ_TRIP_010` → quarantine |
| 0 miles on a completed trip | `DQ_TRIP_011` → warning only (row kept, flagged) |
| duplicate rows | deduplicated, older copy skipped |

Total: 6 rows rejected, 6 duplicates removed, 1 warning. Batches 3 and 4 ran clean.

**Lesson:** always rehearse in a copy. It later saved us again for the task graph, dynamic tables, alerts and the PROD change.

---

### Step 10. The task graph: running it automatically

**Problem:** Snowpipe loads RAW by itself, but someone still had to type "run" to move RAW to SILVER.

**What we built** ([05_framework/06_tasks.sql](../snowflake/05_framework/06_tasks.sql))

```
TSK_ROOT   every 5 minutes, ONLY IF any RAW stream has new rows
  ├── TSK_TRIP       SP_RUN_TARGET('TRIP')         ┐
  ├── TSK_INVOICE    SP_RUN_TARGET('INVOICE')      │ run at the same time
  ├── TSK_COMPLAINT  SP_RUN_TARGET('COMPLAINT')    │ (different tables)
  └── TSK_FLEET      SP_RUN_TARGET('VENDOR_FLEET') ┘
        └── TSK_GOLD     refresh GOLD, only after all 4 succeeded   (step 12)
              └── TSK_GOLD_TEST   run the 43 dbt tests inside Snowflake (step 12b)
TSK_FINALIZE  always last, even if something failed: arrival check + problem log (step 14)
```

**The timer and the CDC, together**
- **Timer:** the root runs every 5 minutes. It only *looks*.
- **CDC:** its `WHEN SYSTEM$STREAM_HAS_DATA(...)` asks the streams if anything is new. That check needs **no warehouse**, so a quiet day costs nothing.
- Only when something is new do the children start, and only then does a warehouse wake up.

**Settings and why**
- `ALLOW_OVERLAPPING_EXECUTION = FALSE`: never two runs at once.
- `SUSPEND_TASK_AFTER_NUM_FAILURES = 3`: a broken graph switches itself off instead of burning credits.
- 30-minute timeout per child.

**You control it:** `python ridelake.py snowflake tasks --on | --off | --now`.

---

### Step 11. GOLD: the star schema with dbt

**Why GOLD:** SILVER looks like the vendor files. Managers ask business questions ("completion rate per vendor in Texas?"). GOLD reshapes the data for that.

**Star schema**

```
              dim_date (WHEN)
                   │
dim_vendor ── fct_trip_leg ── dim_member
 (WHO)             │           (FOR WHOM)
              dim_market (WHERE)
```

- **Dimension** = describes things (few rows, many labels): vendor (4), market (5), member (76), date (730).
- **Fact** = what happened (one row per event, with numbers): trip leg (140), invoice (82), complaint (32).
- **Grain** = what one fact row means. Decide it first. `fct_trip_leg` = one leg of one trip.
- **Surrogate key** = one hash column to join on (`md5(vendor_code)`), made by a small macro.
- **Report** `rpt_vendor_daily` = vendor x market x day: trips, completion %, miles, money, complaints.

**What dbt gave us:** you write only a `SELECT`; dbt creates the table, builds in the right order (`ref()`), and runs **tests**.

**The 43 tests:** `unique` and `not_null` (keys), `relationships` (every fact points to a real dimension row), `accepted_values` (codes), and one custom test that GOLD has the same number of rows as SILVER.

**dbt runs as its own role `RL_DBT`** on its own warehouse: it can read SILVER and write GOLD, nothing else.

**Complaint category:** a keyword `CASE` sorts complaint text (Late pickup, Missed pickup, Driver behaviour, Vehicle condition, Billing, Dispatch, Compliment, Other). We wanted Snowflake's Cortex AI, but it is blocked on trial accounts.

---

### Step 12. Dynamic tables: GOLD that refreshes itself

**Change:** the GOLD models became **dynamic tables** (`materialized: dynamic_table`, `target_lag: downstream`).

**Why:**
- GOLD is pure reshaping, which is exactly a `SELECT`. No MERGE code to write.
- Snowflake updates **only the changed rows** where it can (we saw 1 changed trip rewrite 1 row).
- `downstream` means "do not refresh on your own, refresh when asked", so we control the moment.

**The new task `TSK_GOLD`** runs `SP_REFRESH_GOLD()` right after the four SILVER tasks all succeed. If one fails, GOLD is not refreshed, so nobody sees a report built on half the data.

**Step 12b: tests after every refresh.** Snowflake can run a dbt project itself. `python ridelake.py snowflake gold-tests` copies `dbt/` into Snowflake as a *dbt project object* (`FRAMEWORK.RIDELAKE_DBT`) and runs the tests once. The task **`TSK_GOLD_TEST`** (after `TSK_GOLD`) then runs `EXECUTE DBT PROJECT ... ARGS = 'test'` on every cycle. A failing test makes the task fail, and the finalizer writes the test's name to the problem log. Two lessons: Snowflake's built-in dbt is an older version (1.9) that does not know the `arguments:` test syntax, so the command rewrites that in a temporary copy; and after you change a test or model, run `gold-tests` again, because Snowflake keeps its own copy.

**Why not a dynamic table for RAW → SILVER:** that step needs quarantine, rules from CONFIG, duplicate handling, logging and per-feed logic. A single `SELECT` cannot do that, so it is a procedure.

**The rule of thumb**
```
Pure SELECT reshaping           → dynamic table      (GOLD)
Rules, rejects, logs, per-feed  → procedure + tasks  (RAW → SILVER)
Loading files                   → Snowpipe           (RAW)
```

**Details worth knowing**
- Dynamic tables follow their sources through **change tracking**; only a table's owner can switch it on, so the access script does it for SILVER and CONFIG.
- If you **change a model's SQL**, run `dbt build --full-refresh`. A plain `dbt build` only refreshes the old SQL (we found this by testing).
- `dim_date` stays an ordinary table: a fixed calendar never needs refreshing.

---

### Step 13. Governance: tagging personal data

Patient name, phone and date of birth are **PII** (personally identifiable information). We created a tag `GOVERNANCE.PII` and put it on those columns in SILVER and in `dim_member` (a dbt post-hook re-applies it every time dbt rebuilds the table).

**Why:** the first step of governance is knowing **where** personal data is. One query now answers it. The tag is also the hook for masking later.

**Why no masking or row access policies:** they work **per role** ("analysts see `***`"). This project has one user with one role who must see everything, so there is nobody to hide data from.

---

### Step 14. Alerts: problems are logged; the budget is the only email

`TSK_FINALIZE` runs `SP_FINISH_RUN` at the end of every graph run. It collects the problems of **that run only**:

- a feed ended with rejects, warnings or failure,
- a file failed a check (trailer, high reject rate, schema drift),
- an expected file is missing, late, empty or failed to load,
- a task failed.

No problems = nothing written. Problems = a row in `OPS.ALERT_LOG`, which the dashboard shows. The code can also send **one** email through a notification integration (to your verified Snowflake email, read at run time, never stored in the repository), but it is **switched off** (`send_email = FALSE`) on purpose: the only email the project sends is Snowflake's **account budget** alert (50 credits a month).

**Known gap:** if a vendor sends **nothing at all**, no run starts, so nothing is logged. A partly missing day is caught.

---

### Step 15. The dashboard

A **Streamlit in Snowflake** app, `RIDELAKE_DASHBOARD`, in the `APPS` schema ([apps/streamlit/streamlit_app.py](../apps/streamlit/streamlit_app.py)).

- **Business tab:** filters, trips, completion rate, billed amount, complaints per 100 trips, charts, vendor summary, complaint texts.
- **Pipeline health tab:** last run of every feed, expected files per day, rejected rows by rule, alert emails.
- It only **reads**, runs on `WH_RIDELAKE_APP`, and caches results for 5 minutes (button: "Refresh data now").
- Deploy: `python ridelake.py snowflake app`.

**A problem worth remembering:** new accounts create the app on the **container runtime**, which wants a `pyproject.toml` and a compute pool. We set `RUNTIME_NAME = 'SYSTEM$WAREHOUSE_RUNTIME'` so it runs on the warehouse instead.

---

### Step 16. PROD

**DEV** is the workshop, **PROD** the shop. Same code, different database.

- **One bucket, two folders:** DEV files at the top level, PROD files under `prod/`. Each pipe only loads files under its own stage path, so the two never mix. No AWS change was needed.
- **A bug we found first:** the framework read the market from a fixed position in the file path (`SPLIT_PART(path, '/', 3)`). A `prod/` folder in front would shift it. It now counts from the **end** (`-3`), so any prefix works. We tested the change in RIDELAKE_TEST before touching DEV or PROD.
- Deployed with the same commands plus `--db RIDELAKE_PROD`, and `dbt build --target prod`. Upload to PROD: `python ridelake.py aws upload 1 --env prod`.

---

### Step 17. Documentation

- [RIDELAKE_GUIDE.md](RIDELAKE_GUIDE.md): the reference manual (every command, every object, troubleshooting).
- This file: the learning path.
- [TEST_BATCHES.md](TEST_BATCHES.md): what is in each test batch.
- README.md: the overview and progress table.

---

## 4. What happens when a file arrives

Follow one SwiftRide trip file for Texas, step by step.

1. **You (or the vendor) upload** `swiftride/trips/tx/2026-12-02/swiftride_trips_tx_20261202.csv` to S3.
2. **S3** sends an "object created" event to Snowflake's queue.
3. **The pipe** for `swiftride/trips/` wakes up and runs its `COPY INTO RAW.SWIFTRIDE_TRIPS`. About 1 minute. Rows now sit in RAW, as text.
4. **The stream** on that RAW table now has new rows.
5. Within 5 minutes **`TSK_ROOT`** wakes, asks `SYSTEM$STREAM_HAS_DATA`, and gets "yes".
6. **`TSK_TRIP`** calls `SP_RUN_TARGET('TRIP')`, which calls `SP_RUN_FEED` for each trip feed.
7. **STAGING**: the new rows are copied to a work table with types converted (dates, times in UTC, codes mapped).
8. **Rules** run. Bad rows go to **QUARANTINE**, with the rule and the line number. Duplicates are marked.
9. **MERGE into SILVER**: new rows inserted, truly changed rows updated.
10. **AUDIT** gets a line: 15 read, 2 rejected, 13 inserted.
11. **`TSK_GOLD`** runs after all four SILVER tasks succeeded and refreshes the GOLD dynamic tables, rewriting only what changed.
12. **`TSK_GOLD_TEST`** runs the 43 dbt tests on the fresh GOLD. A failing test fails the task.
13. **`TSK_FINALIZE`** checks that every expected file for that day arrived and writes every problem (including a failed test) to the problem log. No email: the account budget is the only one.
14. **The dashboard** shows the new numbers (press "Refresh data now").

Total: about 6 minutes, and nobody typed anything after the upload.

---

## 5. Mistakes we made, and what each taught us

| What happened | Cause | Lesson |
|---|---|---|
| `ADD COLUMN IF NOT EXISTS ... DEFAULT` failed on an existing column | Snowflake refuses a default on a column that is already there | put the default in `CREATE`, not in the upgrade `ALTER` |
| Schema drift flagged on the very first load | an empty "files seen before" list made every field look new | handle the empty case explicitly (`IFF(COUNT(*)=0, NULL, ...)`) |
| First task run did only the root | **suspended child tasks are skipped**, even in a manual run | resume the children; only the root stays suspended |
| `BATCH_ID` failed (text vs number) | the RAW column is a number | use a sequence. The failed run proved rollback and FAILED logging work |
| Streams reported "new data" that wasn't | writing `BATCH_ID` back into RAW created changes | **never modify RAW** |
| Regenerated batch 1 was different | Faker's date of birth depends on today | anchor generated data to a fixed date |
| CLI crashed on box-drawing characters | Windows code page can't read them | keep SQL files ASCII-only |
| pip installed a beta dbt | newest version was a pre-release | pin versions (`dbt-core>=1.12,<1.13`) |
| `LISTAGG(..., CHR(10))` failed | the separator must be a constant | use the literal `'\n'` |
| A dbt model fix did not show up | dbt only **refreshes** an existing dynamic table with its old SQL | `dbt build --full-refresh` after changing SQL |
| Dynamic table creation failed | the role had no right to use the warehouse | the table's warehouse must be usable by its owner |
| Dashboard: "pyproject.toml does not exist" | Snowflake picked the container runtime | set `RUNTIME_NAME = 'SYSTEM$WAREHOUSE_RUNTIME'` |
| Cortex AI: "not available for trial accounts" | trial accounts can't use AI functions | keyword rules instead; swap in `AI_CLASSIFY` on a paid account |
| `prod/` folder would break the market lookup | a fixed path position was used | count from the end of the path (`-3`) |

**The big lessons**
1. Test in a copy first.
2. Never change the original data (RAW).
3. Make every step safe to run twice.
4. Put differences in config tables, not code.
5. A transaction plus a stream gives "nothing lost, nothing done twice".
6. Read the exact error message; it usually names the fix.

---

## 6. What we did not do, and why

| Item | Why |
|---|---|
| **Cortex AI** on complaints | blocked on trial accounts |
| **Masking and row access policies** | they need several roles; there is one user |
| **CI/CD** (GitHub Actions) | no team, and this folder is not a Git repository yet |
| **Data sharing** to another account | everything stays in one account |
| **DuckDB / PyIceberg reads** | not needed when everything stays in Snowflake |
| **Alert when a vendor sends nothing at all** | not built yet; a daily check would close it |

---

## 7. Test yourself

Try to answer without looking, then check against the sections above.

1. Why did we use two S3 buckets instead of one?
2. What is the difference between a storage integration and an external volume?
3. Why are all RAW columns `VARCHAR`?
4. What exactly does a pipe connect?
5. What does a stream remember, and when does it move forward?
6. Why does `TSK_ROOT` run every 5 minutes but cost nothing on a quiet day?
7. What is the difference between QUARANTINE and AUDIT?
8. What does `TRY_TO_DATE` do differently from `TO_DATE`, and why does the framework rely on it?
9. Why does `SP_RUN_FEED` use a transaction?
10. Why is GOLD a dynamic table but RAW → SILVER a procedure?
11. What is the grain of `fct_trip_leg`?
12. Why does `TSK_GOLD` wait for all four SILVER tasks?
13. What does `<% db %>` do, and who replaces it?
14. How are DEV and PROD kept apart in one bucket?
15. What do you do if a vendor resends a corrected file under the same name?

**Short answers**
1. Different permissions (read-only vs read-write) and different lifetimes.
2. Integration = **read** the landing bucket; external volume = **write** Iceberg files.
3. So bad values still load; the rules catch them later instead of the whole file failing.
4. A stage folder, a file format and a RAW table, through one `COPY INTO`.
5. Which rows are new; it moves forward only when the statement that read it commits.
6. The `WHEN` check on the streams needs no warehouse; the warehouse starts only when there is new data.
7. QUARANTINE = the bad rows themselves; AUDIT = the summary of what each run and file did.
8. It returns NULL instead of an error; "had a value, converted to NULL" marks a bad value.
9. So a failure rolls everything back and the stream stays put; nothing is lost or half-written.
10. GOLD is pure reshaping (a `SELECT`); RAW → SILVER needs rejects, rules, logs and per-feed logic.
11. One leg of one trip.
12. So a report never shows half-loaded data.
13. A placeholder for the database name; the Snowflake CLI replaces it from `-D db=...`, which `ridelake.py` fills from `--db`.
14. DEV reads the top level, PROD reads `prod/`; each pipe only loads files under its own stage path.
15. `python ridelake.py snowflake reload-file <s3 key>` (forced reload).

---

## 8. How to explain the project in 2 minutes

> "RideLake is an end-to-end data platform on Snowflake and AWS for four transport vendors who each send a different file format.
>
> Files land in S3. Snowpipe loads them into RAW tables, as received, within a minute. A task graph checks the streams every five minutes, and only if there is new data it runs my **config-driven framework**: one stored procedure that reads column mappings, code maps and quality rules from CONFIG tables, so a new vendor means new rows, not new code.
>
> Bad rows go to a quarantine table with the exact rule and line; good rows are merged into clean **Iceberg** tables in SILVER, and every run and file is logged in an audit schema. A dbt star schema, built as **dynamic tables**, refreshes right after SILVER, only for the changed rows, with 43 tests. A Streamlit dashboard inside Snowflake shows the business view and the pipeline health, and every problem is logged for review.
>
> The same code deploys to DEV and PROD through a placeholder for the database name. I rehearsed every change in a separate test database first (later removed; DEV is now the place to try changes)."
