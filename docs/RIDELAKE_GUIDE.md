# RideLake: the complete guide

This is the one document for the RideLake project. It records what has been built so far, how to set it up from a fresh clone, how every piece works, and how to keep costs under control.

**Other documents:**
- [VENDOR_FILE_FORMATS.md](VENDOR_FILE_FORMATS.md): column layouts and codes for each vendor.
- [TEST_BATCHES.md](TEST_BATCHES.md): the 4 test batches, written by the data generator.
- [../architecture/ridelake_architecture_v2.drawio](../architecture/ridelake_architecture_v2.drawio): the architecture diagram (open with draw.io / diagrams.net).

> **New to the project?** Read [RIDELAKE_FROM_SCRATCH.md](RIDELAKE_FROM_SCRATCH.md) first: every step in build order, explained from zero. This guide is the reference manual.

## Contents

1. [Project in one minute](#1-project-in-one-minute)
2. [What has been built so far](#2-what-has-been-built-so-far)
3. [Setup from a fresh clone](#3-setup-from-a-fresh-clone)
4. [AWS side](#4-aws-side)
5. [Connecting to Snowflake](#5-connecting-to-snowflake)
6. [Snowflake account objects](#6-snowflake-account-objects)
7. [LANDING and RAW: how a file is loaded](#7-landing-and-raw-how-a-file-is-loaded)
   - [7b. CONFIG: the rules that drive RAW → SILVER](#7b-config-the-rules-that-drive-raw--silver)
   - [7c. SILVER: clean data in Apache Iceberg tables](#7c-silver-clean-data-in-apache-iceberg-tables)
   - [7d. The framework: the code that moves RAW → SILVER](#7d-the-framework-the-code-that-moves-raw--silver)
   - [7e. Task graph: the framework runs by itself](#7e-task-graph-the-framework-runs-by-itself)
   - [7f. GOLD: star schema with dbt](#7f-gold-star-schema-with-dbt)
   - [7g. Governance: tags on personal data](#7g-governance-tags-on-personal-data)
   - [7h. Alerts: problems are logged; the budget is the only email](#7h-alerts-problems-are-logged-the-budget-is-the-only-email)
   - [7i. Dashboard: Streamlit in Snowflake](#7i-dashboard-streamlit-in-snowflake)
   - [7j. DEV and PROD](#7j-dev-and-prod)
8. [Two AWS accounts: yours and Snowflake's](#8-two-aws-accounts-yours-and-snowflakes)
9. [Cost control and bill alerts](#9-cost-control-and-bill-alerts)
10. [Tools and technologies](#10-tools-and-technologies)
11. [Command reference](#11-command-reference)
12. [Troubleshooting](#12-troubleshooting)
13. [Security rules](#13-security-rules)
14. [What comes next](#14-what-comes-next)

---

## 1. Project in one minute

RideLake collects ride data from four fictional non-emergency medical transportation (NEMT) vendors. Each vendor sends trips, invoices and complaints in its own file format for each US state it serves. RideLake loads the files into Snowflake, cleans them into one trusted model, and serves them to dashboards, AI functions and partner accounts.

```
vendor files ─► AWS S3 ─► Snowpipe ─► RAW ─► config-driven framework ─► SILVER (Iceberg) ─► GOLD (dbt)
                                                                                     └─► Streamlit, Cortex AI,
                                                                                         Data Sharing, DuckDB
```

| Vendor | Format | Markets |
|---|---|---|
| SwiftRide Health | CSV with header | TX, FL |
| MedMove Transit | pipe-delimited, no header | GA, OH |
| CareWheels | JSON (one object per line) | AZ, TX |
| TransitPlus | CSV with a `TRAILER,<row count>` last line | FL, GA, OH |

All data is synthetic. No real members, patients or companies.

---

## 2. What has been built so far

| # | Milestone | Status |
|---|---|---|
| 1 | Design document, architecture diagram (v2: numbered data flow + tech stack page) | ✅ |
| 2 | Sample data: Python + Faker generator, 109 files in **4 test batches** (batch 2 has planted bad rows; 1, 3, 4 are clean days) | ✅ |
| 3 | GitHub-ready repository: one CLI tool `ridelake.py`, `.gitignore` for secrets, docs | ✅ |
| 4 | AWS with CloudFormation in **ap-south-1 (Mumbai)**: 2 S3 buckets, 2 IAM roles, S3 → Snowpipe event | ✅ |
| 5 | Snowflake CLI connection with **key-pair authentication**; VS Code Snowflake extension | ✅ |
| 6 | Snowflake account: 12 roles, 5 warehouses, resource monitors, storage integration, external volume, DEV + PROD databases (12 schemas each) | ✅ |
| 7 | LANDING + RAW: 4 file formats, 6 stages, 13 RAW tables, 13 streams, 13 auto-ingest pipes, grants | ✅ |
| 8 | **Batch 1 loaded end to end: 28 of 28 files, row counts match the manifest** | ✅ |
| 9 | Cost control: warehouses suspend at 100 % (no emails), account budget email for all services, `snowflake cost` report | ✅ |
| 10 | Framework config: 6 `CFG_*` tables (13 feeds, 128 column mappings, 24 codes, 21 DQ rules), tested on batch 1 with 0 failed conversions | ✅ |
| 11 | SILVER Apache Iceberg tables: TRIP, INVOICE, COMPLAINT, VENDOR_FLEET, files in `ridelake-iceberg1` | ✅ |
| 12 | Framework: AUDIT + QUARANTINE tables, `SP_RUN_FEED` / `SP_RUN_ALL`; **batch 1 in SILVER** (265 rows, 0 rejected) | ✅ |
| 12b | Batches 2–4 rehearsed in a separate test database `RIDELAKE_TEST` (since removed) (all batch-2 problems caught); extra file checks: reject rate, schema drift, missing files, forced reload | ✅ |
| 12c | Demos in DEV: batch 2 for the team lead, batches 3–4 for the manager (runbook in section 7d) | ⏳ you |
| 12d | Task graph: 7 tasks run the framework by themselves every 5 minutes when new data arrives (section 7e) | ✅ |
| 13a | GOLD with dbt: star schema (4 dimensions, 3 facts, 1 report) as **dynamic tables**, 43 tests all passing (section 7f) | ✅ |
| 13b | Auto GOLD: task `TSK_GOLD` refreshes GOLD right after SILVER, so upload → report is fully automatic (section 7e) | ✅ |
| 13b2 | Auto GOLD tests: task `TSK_GOLD_TEST` runs the 43 dbt tests inside Snowflake after every GOLD refresh; a failure goes to the problem log | ✅ |
| 13c | Governance: personal columns tagged `PII` in SILVER and GOLD (section 7g) | ✅ |
| 13d | Alerts: problems of each run (rejects, bad or missing files, failed tasks) are logged and shown on the dashboard; the only email is the account budget (section 7h) | ✅ |
| 13e | Streamlit dashboard in Snowflake: business tab + pipeline health tab (section 7i) | ✅ |
| 13f | Cortex AI on complaint texts | ❌ blocked: Snowflake allows no AI functions on trial accounts (keyword rules instead, section 7f) |
| 13g | **PROD** deployed: same code, own database `RIDELAKE_PROD`, own folder `prod/` in the landing bucket (section 7j) | ✅ |
| – | CI/CD, data sharing, DuckDB | skipped on purpose: one person (section 14) |

### Decisions taken along the way, and why

| Decision | Why |
|---|---|
| Two buckets, `ridelake-landing1` and `ridelake-iceberg1`, instead of one bucket with folders | Separate IAM roles: Snowflake may only **read** vendor files but must **write** Iceberg files. Separate lifecycle: landing files are deleted after 30 days, Iceberg files are kept. |
| No account ID in bucket names; a suffix digit (`1`) instead | Cleaner names. The suffix was needed because S3 needs up to an hour to release a deleted bucket name. |
| AWS moved from us-east-1 to **ap-south-1** | The Snowflake trial account is in AWS Mumbai. S3 events and Iceberg volumes only work in the same region. |
| One Python tool (`ridelake.py`) instead of bash scripts | Works the same in PowerShell, Git Bash, macOS and Linux (`bash` inside PowerShell starts WSL, which can't see the Windows AWS CLI). |
| Snowflake CLI + SQL files, not clicks in Snowsight | Everything is in Git and can be rebuilt in a new account with the same commands. |
| Key-pair authentication for the CLI | No password in files, no MFA prompt for scripts, the same method CI/CD will use. |
| RAW columns all `VARCHAR` | Bad values still load and the framework's data-quality rules catch them. A typed table would reject the whole file. |
| `CREATE ... IF NOT EXISTS` for integration, volume and pipes | Re-creating them changes the external ID (AWS then rejects Snowflake) or resets pipe load history. |

### Problems met and solved

| Problem | Fix |
|---|---|
| `aws: command not found` when running `bash deploy.sh` in PowerShell | Replaced the bash scripts with `ridelake.py` |
| CloudFormation `409 conflicting conditional operation` on the buckets | The bucket names were still being released after deleting the us-east-1 stack. Added `BucketSuffix: "1"`. |
| `JWT token is invalid` / connection not configured | The public key must be set on the user (`ALTER USER ... SET RSA_PUBLIC_KEY`) and the connection saved with `snow connection add` |
| `Bulk grant on objects of type PIPE ... is restricted` | Pipes need one `GRANT MONITOR ON PIPE` per pipe |
| `COMPUTE_WH` used 5.6 credits with no limit | Put it under resource monitor `RM_RIDELAKE` and set auto-suspend to 60 s |

---

## 3. Setup from a fresh clone

**Time:** about 45 minutes the first time. **Cost:** free tiers plus a few cents of S3. Run every command from the project root.

```
 Step 0  Prerequisites
 Step 1  Python environment
 Step 2  Sample data                      python ridelake.py generate
 Step 3  AWS stack, phase 1               python ridelake.py aws deploy
 Step 4  Snowflake CLI connection         python ridelake.py snowflake keygen / check
 Step 5  Snowflake account setup          python ridelake.py snowflake setup
 Step 6  AWS trust for Snowflake (ph. 2)  python ridelake.py snowflake trust-values --write
                                          python ridelake.py aws deploy
                                          python ridelake.py snowflake verify
 Step 7  LANDING + RAW, first load (ph.3) python ridelake.py snowflake landing
                                          python ridelake.py aws deploy
                                          python ridelake.py aws upload 1
                                          python ridelake.py snowflake load-status --batch 1
```

### Step 0: Prerequisites

| You need | Check |
|---|---|
| Python 3.10+ | `python --version` |
| AWS CLI v2, configured once with `aws configure` | `aws sts get-caller-identity` |
| AWS user with S3, IAM, CloudFormation and Budgets rights | |
| Snowflake trial account: **Enterprise** edition, on **AWS** | signup.snowflake.com |

**AWS and Snowflake must be in the same region.** Find the Snowflake region with `SELECT CURRENT_REGION();` (for example `AWS_AP_SOUTH_1` = `ap-south-1`) and put it in `infra/aws/parameters.yaml` as `AwsRegion`. The tool passes it to every AWS command, so your AWS CLI's default region stays unchanged.

> On Windows, use **PowerShell** or **Git Bash**. Don't use `bash` inside PowerShell: it starts WSL, which can't see the Windows AWS CLI.

### Step 1: Python environment

```bash
python -m venv .venv
# PowerShell: .venv\Scripts\Activate.ps1   Git Bash: source .venv/Scripts/activate   macOS/Linux: source .venv/bin/activate
pip install -r requirements.txt          # Faker + Snowflake CLI (snow)
python ridelake.py --help
```

### Step 2: Sample data

`python ridelake.py generate` writes 110 files into `sample-data/batches/`. The run is deterministic (seed 42), so you get the same files every time. The batches are listed in [TEST_BATCHES.md](TEST_BATCHES.md):

| Batch | Tests |
|---|---|
| 1 initial load | clean baseline, every vendor and market |
| 2 row-level DQ | bad dates, negative miles, unknown codes, duplicates |
| 3 clean day | a normal day: new trips added next to the earlier days |
| 4 clean day | another normal day, for the final demo |

### Step 3: AWS stack, phase 1

`python ridelake.py aws deploy`. The first run copies `parameters.example.yaml` to `parameters.yaml` (git-ignored). Set `AwsRegion` there first. Section [4](#4-aws-side) explains the stack.

### Step 4: Snowflake CLI connection

```bash
python ridelake.py snowflake keygen --account ORGNAME-ACCOUNTNAME --user YOUR_LOGIN_NAME
```

Then follow its two printed steps:
1. Run `ALTER USER ... SET RSA_PUBLIC_KEY='...'` in Snowsight.
2. Run `snow connection add ...` in the terminal.

Test the connection with `python ridelake.py snowflake check`. Details are in section [5](#5-connecting-to-snowflake).

### Step 5: Snowflake account setup

`python ridelake.py snowflake setup` reads the bucket names and role ARNs from the AWS stack, then runs the SQL files in order. See section [6](#6-snowflake-account-objects).

### Step 6: AWS trust for Snowflake (phase 2)

```bash
python ridelake.py snowflake trust-values --write   # Snowflake's IAM user + external IDs -> parameters.yaml
python ridelake.py aws deploy                       # roles now trust Snowflake
python ridelake.py snowflake verify                 # Iceberg: "success": true; landing: no error
```

### Step 7: LANDING + RAW and the first load (phase 3)

```bash
python ridelake.py snowflake landing                 # file formats, stages, RAW tables, streams, pipes; saves the SQS ARN
python ridelake.py aws deploy                        # S3 object-created events -> Snowpipe
python ridelake.py aws upload 1                      # test batch 1
python ridelake.py snowflake load-status --batch 1   # about 1 minute later: loaded rows vs manifest
```

Expected result: `files: 28 | loaded as expected: 28 | different / failed: 0`.

---

## 4. AWS side

Everything on AWS is defined in one CloudFormation template, [infra/aws/ridelake-aws.yaml](../infra/aws/ridelake-aws.yaml). Your values go in `infra/aws/parameters.yaml`, which is git-ignored. Nothing is created by hand in the console.

### What the stack creates

| Resource | Name | Purpose |
|---|---|---|
| S3 bucket | `ridelake-landing1` | Vendor files land here. Files are deleted after 30 days, public access is blocked, and the bucket is encrypted. |
| S3 event notification | on the landing bucket | `s3:ObjectCreated:*` → Snowflake's SQS queue → Snowpipe |
| IAM role | `ridelake-snowflake-landing-role` | Read and list the landing bucket. Snowflake uses it through the storage integration. |
| S3 bucket | `ridelake-iceberg1` | SILVER Iceberg Parquet + metadata files. Kept even if the stack is deleted. |
| IAM role | `ridelake-snowflake-iceberg-role` | Read, write, delete and list the Iceberg bucket. Snowflake uses it through the external volume. |
| AWS Budget | `ridelake-monthly` | Email at 50 %, 80 %, 100 % actual and 100 % forecast of $5. Only created if `BudgetEmail` is set. |

Bucket names are `<ProjectPrefix>-landing<BucketSuffix>`. S3 names are global, so if a name is taken, change `BucketSuffix` or `ProjectPrefix`.

### Parameters

| Parameter | Phase | Filled by |
|---|---|---|
| `AwsRegion` (tool setting) | 1 | you: the Snowflake region |
| `ProjectPrefix`, `BucketSuffix`, `LandingRetentionDays`, `MonthlyBudgetUsd`, `BudgetEmail` | 1 | you (defaults are fine) |
| `SnowflakeIamUserArn`, `LandingExternalId`, `IcebergExternalId` | 2 | `snowflake trust-values --write` |
| `SnowpipeSqsArn` | 3 | `snowflake landing` (from `SHOW PIPES`) |

### The 3 deployment phases

Snowflake and AWS each need a value from the other, so the same stack is deployed three times, with more parameters filled in each time:

| Phase | Result |
|---|---|
| 1 | Buckets and roles exist; the roles trust only your own account |
| 2 | The roles trust Snowflake's IAM user with the right external IDs |
| 3 | New files in the landing bucket trigger Snowpipe |

### Uploading test batches

```bash
python ridelake.py aws upload 1                  # clean baseline
python ridelake.py aws upload 2                  # row-level DQ problems
python ridelake.py aws upload 3                  # clean day
python ridelake.py aws upload 4                  # clean day
```

Only the contents of each batch's `files/` folder are uploaded, so the S3 paths look like real deliveries (`swiftride/trips/tx/2026-12-01/...`).

To restart the test from batch 1:
1. Empty the bucket: `aws s3 rm s3://ridelake-landing1/ --recursive`.
2. Truncate the RAW tables.
3. Re-create the pipes, which forget loaded file names only after 14 days.

### Tear down (end of project)

```bash
aws s3 rm s3://ridelake-landing1/ --recursive
aws cloudformation delete-stack --stack-name ridelake-aws --region ap-south-1
aws s3 rb s3://ridelake-iceberg1 --force        # the Iceberg bucket is kept on purpose; delete it last
```

---

## 5. Connecting to Snowflake

### What you need from Snowflake

| Item | RideLake value | Where to find it |
|---|---|---|
| Account identifier | `ORGNAME-ACCOUNTNAME` (`ORGNAME-ACCOUNTNAME`) | Snowsight → your name → Account → View account details |
| Login name | `YOUR_LOGIN_NAME` | Same page, or `SELECT CURRENT_USER();` |
| Role | `ACCOUNTADMIN` for setup; later `RL_ENGINEER` | `SHOW GRANTS TO USER <user>;` |
| Warehouse | `COMPUTE_WH` | `SHOW WAREHOUSES;` |
| Region | `AWS_AP_SOUTH_1` | `SELECT CURRENT_REGION();` |

Use the account **identifier**, not the old account locator (`ABC12345`).

### Authentication methods

| Method | Use it for |
|---|---|
| Password + MFA | Snowsight in the browser |
| **Key pair (JWT)**, used here | CLI, VS Code, Python, dbt, CI/CD service users |
| Programmatic access token (PAT) | Tools that only accept a password field (DuckDB/PyIceberg later) |
| SSO (`externalbrowser`) / OAuth | Company single sign-on, BI tools |

```
 Your PC                                         Snowflake
 ridelake_admin.p8 (PRIVATE, never leaves) ─signs login─► user YOUR_LOGIN_NAME
 ridelake_admin.pub (public)                              RSA_PUBLIC_KEY = MIIBIjAN...  checks ✔
```

### The steps (the same in any project)

```bash
# 1. key pair on your PC  ->  ~/.snowflake/keys/ridelake_admin.p8 + .pub
python ridelake.py snowflake keygen --account ORGNAME-ACCOUNTNAME --user YOUR_LOGIN_NAME
#    (without the tool: openssl genrsa 2048 | openssl pkcs8 -topk8 -inform PEM -out rsa_key.p8 -nocrypt
#                       openssl rsa -in rsa_key.p8 -pubout -out rsa_key.pub)
```

```sql
-- 2. public key on the user (Snowsight, ACCOUNTADMIN). Paste the .pub content without BEGIN/END lines.
ALTER USER YOUR_LOGIN_NAME SET RSA_PUBLIC_KEY='MIIBIjANBgkq...';
```

```bash
# 3. named connection, saved to ~/.snowflake/config.toml
snow connection add --connection-name ridelake --account ORGNAME-ACCOUNTNAME --user YOUR_LOGIN_NAME \
  --authenticator SNOWFLAKE_JWT --private-key "C:/Users/<you>/.snowflake/keys/ridelake_admin.p8" \
  --role ACCOUNTADMIN --warehouse COMPUTE_WH --no-interactive
# 4. test
snow connection test -c ridelake
python ridelake.py snowflake check
```

`config.toml` holds no password, only the **path** to the key. It lives in your home folder, outside the repository. The CLI, Python, Snowpark and VS Code can all use the same named connection:

```toml
[connections.ridelake]
account          = "ORGNAME-ACCOUNTNAME"
user             = "YOUR_LOGIN_NAME"
role             = "ACCOUNTADMIN"
warehouse        = "COMPUTE_WH"
authenticator    = "SNOWFLAKE_JWT"
private_key_file = "C:/Users/<you>/.snowflake/keys/ridelake_admin.p8"
```

### VS Code

- **Terminal:** `snow sql -c ridelake -q "SELECT CURRENT_USER()"` or `snow sql -c ridelake -f <file>.sql`.
- **Snowflake extension** (`snowflake.snowflake-vsc`):
  1. Add `"snowflake.connectionsConfigFile": "C:\\Users\\<you>\\.snowflake\\config.toml"` to your VS Code user settings, then reload the window. The `ridelake` connection now appears at sign-in.
  2. Use **Ctrl+Enter** to run one statement, **Ctrl+Shift+Enter** to run the whole file. The object explorer shows databases, schemas, tables, stages and pipes.
  3. The `<% variable %>` placeholders in RideLake's SQL files are only filled in by the CLI (`-D`). Run those files with `ridelake.py`, not the extension.

### Python

```python
import snowflake.connector
conn = snowflake.connector.connect(connection_name="ridelake")
```

### Rules for real projects

- One user per person and one service user per tool.
- Daily work as `RL_ENGINEER`, not ACCOUNTADMIN.
- Private keys never go into Git, chat or email.
- To rotate a key without downtime, set `RSA_PUBLIC_KEY_2`, switch to the new key, then `UNSET RSA_PUBLIC_KEY`.

---

## 6. Snowflake account objects

Every object is defined in SQL under [snowflake/](../snowflake/) and run in numbered order by the Snowflake CLI (`snow sql -f <file> -D name=value -c ridelake`):

```
snowflake/
├── 00_account/                       account-level, shared by DEV and PROD
│   ├── 01_roles.sql                  12 roles + hierarchy
│   ├── 02_warehouses.sql             5 X-Small warehouses
│   ├── 03_resource_monitors.sql      warehouse credit limits + email alerts      (var: notify_user)
│   ├── 04_storage_integration.sql    RIDELAKE_S3_INT    (vars: landing_bucket, landing_role_arn)
│   ├── 05_external_volume.sql        RIDELAKE_ICEBERG_VOL (vars: iceberg_bucket, iceberg_role_arn)
│   └── 06_budget.sql                 account budget + email integration (vars: notify_email, budget_credits)
├── 01_database/
│   └── 01_databases_and_schemas.sql  RIDELAKE_DEV / RIDELAKE_PROD + 12 schemas   (var: db)
├── 02_landing/                       (vars: db, landing_bucket)
│   ├── 01_file_formats.sql
│   └── 02_stages.sql
├── 03_raw/
│   ├── 01_raw_tables.sql
│   ├── 02_streams.sql
│   ├── 03_pipes.sql
│   └── 04_grants.sql
├── 04_config/                        python ridelake.py snowflake config   (var: db)
│   ├── 01_config_tables.sql          6 CFG_* tables + read grants
│   └── 02_config_data.sql            the configuration rows (MERGE, safe to re-run)
├── 05_framework/                     python ridelake.py snowflake framework   (var: db)
│   ├── 01_audit_quarantine_tables.sql   AUDIT.FRAMEWORK_RUN, AUDIT.FILE_CHECK, QUARANTINE.REJECTED_ROW
│   ├── 02_sp_run_feed.sql            SEQ_BATCH_ID + SP_RUN_FEED: one feed RAW -> SILVER
│   └── 03_sp_run_all.sql             SP_RUN_ALL: every active feed + grants
└── 06_silver/                        python ridelake.py snowflake silver   (var: db)
    └── 01_silver_tables.sql          4 Iceberg tables: TRIP, INVOICE, COMPLAINT, VENDOR_FLEET + grants
```

Why two folders? `00_account` holds objects that belong to the **whole account** and exist once. `01_database` onward is run **once per database** (`-D db=RIDELAKE_DEV`, then `RIDELAKE_PROD`), so DEV and PROD have identical structures. Every script is safe to run again.

### Roles

```
SYSADMIN
  └── RL_RIDELAKE_ADMIN            owns every project object (granted to you)
        ├── RL_ENGINEER
        │     └── RL_ANALYST
        │           └── RL_MARKET_TX / FL / GA / OH / AZ   (later: each sees only its market)
        ├── RL_PIPELINE            runs the framework
        ├── RL_DBT                 runs dbt
        ├── RL_DEPLOY              CI/CD
        └── RL_APP                 Streamlit app
```

### Warehouses (all X-Small, created suspended)

| Warehouse | Workload | Auto-suspend | Used by |
|---|---|---|---|
| `WH_RIDELAKE_ELT` | procedures, MERGE, tasks | 60 s | RL_PIPELINE |
| `WH_RIDELAKE_DBT` | dbt runs | 60 s | RL_DBT |
| `WH_RIDELAKE_APP` | Streamlit (multi-cluster 1–2) | 300 s | RL_APP |
| `WH_RIDELAKE_ADHOC` | exploration, incidents | 60 s | RL_ENGINEER, RL_ANALYST |
| `WH_RIDELAKE_DEPLOY` | CI/CD | 60 s | RL_DEPLOY |

### Schemas (in each database)

`LANDING`, `RAW`, `STAGING`, `CONFIG`, `FRAMEWORK`, `QUARANTINE`, `AUDIT`, `SILVER`, `GOLD`, `GOVERNANCE`, `APPS`, `OPS`. RAW, QUARANTINE and SILVER are **managed access**: only the schema owner can grant access to their objects.

### Storage integration: the key to read the landing bucket

`RIDELAKE_S3_INT` is Snowflake's permission to read `ridelake-landing1` without storing any AWS keys. It holds the ARN of your IAM role. Snowflake's IAM user **assumes** that role, and AWS allows it because the role trusts that user and the **external ID** matches. All stages use it.

### External volume: the key to write Iceberg tables

`RIDELAKE_ICEBERG_VOL` works the same way for `ridelake-iceberg1`, but Snowflake **writes** there too. SILVER Iceberg tables keep their data and metadata files in that bucket. See section [8](#8-two-aws-accounts-yours-and-snowflakes).

| | Storage integration | External volume |
|---|---|---|
| Bucket | ridelake-landing1 | ridelake-iceberg1 |
| Snowflake does | **read** vendor files | **write + read** Iceberg files |
| Used by | stages, pipes | SILVER Iceberg tables |

> **Never `CREATE OR REPLACE` the integration or the volume.** It generates a new external ID, and AWS then rejects Snowflake. If you must, run `snowflake trust-values --write` and `aws deploy` afterwards.

Resource monitors and the budget are covered in section [9](#9-cost-control-and-bill-alerts).

---

## 7. LANDING and RAW: how a file is loaded

```
 YOUR AWS ACCOUNT                         SNOWFLAKE (RIDELAKE_DEV)
 S3 ridelake-landing1/swiftride/trips/
        │ ① S3 event notification ──► ② SQS queue (Snowflake's AWS account)
        │                                     ▼
        │                              ③ PIPE_SWIFTRIDE_TRIPS  (Snowpipe, AUTO_INGEST)
        │◄── ④ STORAGE INTEGRATION ───────────┤  its COPY INTO reads the file through
        │                              ⑤ STAGE STG_SWIFTRIDE        (where the files are)
        │                              ⑥ FILE FORMAT FF_CSV_HEADER  (how to read them)
        │                                     ▼
        │                              ⑦ RAW.SWIFTRIDE_TRIPS        (+ audit columns)
        │                                     ▼
        │                              ⑧ STREAM RAW.STRM_SWIFTRIDE_TRIPS (new rows)
        │                                     ▼
        │                              RAW → SILVER framework (next)
        └─ ⑨ GRANTS decide which role may see each object
```

### ① + ② S3 event notification and SQS: "a new file arrived"

- Your bucket has an event rule (`s3:ObjectCreated:*`) that sends a message for every new file. It's defined in the template's `NotificationConfiguration` block.
- The message goes to an SQS queue that **Snowflake owns, in Snowflake's AWS account**. You won't see it in your SQS console. Its ARN is the `notification_channel` in `SHOW PIPES`.
- There's one queue per Snowflake account, shared by all 13 pipes. Snowflake routes each message to a pipe by matching the file path with the pipe's stage folder.

### ③ Pipe (Snowpipe): "load it"

A pipe is a **saved `COPY INTO`** that Snowflake runs automatically when a message arrives. It uses serverless compute, so no warehouse is needed. Code: [snowflake/03_raw/03_pipes.sql](../snowflake/03_raw/03_pipes.sql).

- 13 pipes, one per feed folder. For example, `PIPE_SWIFTRIDE_TRIPS` reads `@STG_SWIFTRIDE/trips/`.
- `ON_ERROR = SKIP_FILE`: a broken file is skipped as a whole and its error shows in `COPY_HISTORY`.
- A pipe remembers loaded file names for **14 days**, so a file is never loaded twice by accident.
- Files uploaded before the event rule existed are loaded with `ALTER PIPE <name> REFRESH;`.

### ④ Storage integration: "permission to read"

A stage can't read S3 by itself. It uses `RIDELAKE_S3_INT` (section 6).

### ⑤ Stage: "where the files are"

A stage is a **named pointer to a folder**. It stores no data and doesn't read files on its own. It combines a location (`s3://ridelake-landing1/swiftride/`), access (`RIDELAKE_S3_INT`) and a default file format. Code: [snowflake/02_landing/02_stages.sql](../snowflake/02_landing/02_stages.sql).

```sql
LIST @RIDELAKE_DEV.LANDING.STG_SWIFTRIDE;                          -- list files
SELECT * FROM DIRECTORY(@RIDELAKE_DEV.LANDING.STG_SWIFTRIDE);      -- file list as a table
SELECT $1, $2, METADATA$FILENAME FROM @RIDELAKE_DEV.LANDING.STG_SWIFTRIDE/trips/ LIMIT 10;  -- peek inside
```

There are 5 external stages (4 vendors + reference data) and 1 internal stage, `STG_INTERNAL_PRACTICE`, for practising `PUT` + `COPY INTO`.

### ⑥ File format: "how to read the files"

**We write the file formats ourselves; they aren't detected automatically.** Snowflake can guess with `INFER_SCHEMA`, but a real pipeline defines them explicitly, so a changed vendor file fails loudly instead of loading wrongly. Code: [snowflake/02_landing/01_file_formats.sql](../snowflake/02_landing/01_file_formats.sql).

| File format | Vendor | Rules |
|---|---|---|
| `FF_CSV_HEADER` | SwiftRide, reference | comma, skip 1 header line, `"` quotes |
| `FF_PIPE_NOHEADER` | MedMove | `\|` delimiter, no header |
| `FF_JSON` | CareWheels | JSON, one object per line |
| `FF_CSV_TRAILER` | TransitPlus | comma + header; `ERROR_ON_COLUMN_COUNT_MISMATCH = FALSE` because the `TRAILER,<n>` line has only 2 columns |

### ⑦ RAW tables: "the data exactly as received"

There are 13 tables: 4 vendors × (trips, invoices, complaints), plus `REFERENCE_FLEET`. Code: [snowflake/03_raw/01_raw_tables.sql](../snowflake/03_raw/01_raw_tables.sql).

- **Every column is `VARCHAR`**, so a bad date or a negative mileage still loads. The framework catches it later and sends it to QUARANTINE.
- **CareWheels** JSON is stored whole in one `VARIANT` column, `RAW_DATA`, so a new field like `driverId` never breaks the load.
- **TransitPlus** trailer rows are loaded too, and the framework checks the count.
- **Audit columns** make every row traceable:

| Column | Filled by | Example |
|---|---|---|
| `SOURCE_FILE_NAME` | pipe (`METADATA$FILENAME`) | `swiftride/trips/fl/2026-12-01/swiftride_trips_fl_20261201.csv` (full S3 key, so the 3rd folder is the market) |
| `SOURCE_ROW_NUM` | pipe (`METADATA$FILE_ROW_NUMBER`) | `7` |
| `LOAD_TS` | pipe (`METADATA$START_SCAN_TIME`) | when the file was loaded |
| `BATCH_ID`, `UPDATED_TS` | not used (left NULL) | RAW is never modified: updating it would make the streams report false "new data". The run that processed a file is in `AUDIT.FILE_CHECK`, and every SILVER row has its own `BATCH_ID`. |

### ⑧ Streams: change data capture

A stream is change data capture on a **table**. It works on new **rows**, not on files. It's like a bookmark: it returns every row added since the last time a DML statement (`INSERT`, `MERGE`) consumed it. A plain `SELECT` doesn't move the bookmark. Code: [snowflake/03_raw/02_streams.sql](../snowflake/03_raw/02_streams.sql).

- Our streams are `APPEND_ONLY`, because RAW only receives inserts, and that's cheaper.
- `SYSTEM$STREAM_HAS_DATA('...STRM_SWIFTRIDE_TRIPS')` returns TRUE when there's work to do. Tasks use it to skip empty runs.

### ⑨ Grants: "who may do what"

Nobody sees an object until their **role** has a privilege on it. Code: [snowflake/03_raw/04_grants.sql](../snowflake/03_raw/04_grants.sql).

| Grant | Meaning |
|---|---|
| `USAGE ON SCHEMA` | may enter the schema |
| `SELECT ON ALL TABLES / STREAMS IN SCHEMA` | may read the tables and streams that exist now |
| `USAGE ON STAGE` (external) / `READ, WRITE` (internal) | may list and read files |
| `MONITOR ON PIPE` | may see pipe status, but can't change the pipe |

| Role | Gets | Why |
|---|---|---|
| `RL_PIPELINE` | RAW tables + streams (read) | the framework reads RAW |
| `RL_ENGINEER` | RAW, stages, file formats, pipe status | troubleshooting |
| `RL_ANALYST` | nothing in RAW | RAW holds unmasked personal data; analysts use GOLD |

Pipes don't allow bulk grants (`ON ALL PIPES`), so there's one line per pipe.

### How to check each step

| Question | Command |
|---|---|
| Did S3 send the message? | `SELECT SYSTEM$PIPE_STATUS('RIDELAKE_DEV.LANDING.PIPE_SWIFTRIDE_TRIPS');` → `lastReceivedMessageTimestamp` |
| Which files loaded or failed? | `python ridelake.py snowflake load-status --batch 1` (uses `COPY_HISTORY`) |
| Are the files in the stage? | `LIST @RIDELAKE_DEV.LANDING.STG_SWIFTRIDE;` |
| Rows in RAW? | `SELECT SOURCE_FILE_NAME, COUNT(*) FROM RIDELAKE_DEV.RAW.SWIFTRIDE_TRIPS GROUP BY 1;` |
| New rows waiting? | `SELECT SYSTEM$STREAM_HAS_DATA('RIDELAKE_DEV.RAW.STRM_SWIFTRIDE_TRIPS');` |
| Who can see a table? | `SHOW GRANTS ON TABLE RIDELAKE_DEV.RAW.SWIFTRIDE_TRIPS;` |

### If a file doesn't load

Read `SYSTEM$PIPE_STATUS` from top to bottom:

| What you see | Meaning | Fix |
|---|---|---|
| `lastReceivedMessageTimestamp` empty or old | S3 never sent the message | Check S3 → bucket → Properties → Event notifications: is the rule there, with the right ARN and region? |
| Message received, but `lastForwardedFilePath` isn't your file | The file path doesn't match any pipe's stage folder | Fix the upload path or the stage URL |
| Forwarded, but no rows | The COPY failed | `COPY_HISTORY` → `FIRST_ERROR_MESSAGE` |
| `executionState: PAUSED` | The pipe was paused | `ALTER PIPE ... SET PIPE_EXECUTION_PAUSED = FALSE;` |

**If the bucket already has an event rule on the same folder** (for example, another team's Lambda), S3 refuses a second one ("Configuration is ambiguously defined"). Use SNS fan-out instead:
1. Point the S3 event at your own SNS topic.
2. Run `SELECT SYSTEM$GET_AWS_SNS_IAM_POLICY('<topic arn>');` and add the policy it returns to the topic.
3. Create the pipe with `AWS_SNS_TOPIC = '<topic arn>'`.

---

## 7b. CONFIG: the rules that drive RAW → SILVER

### Why config tables

The four vendors send the same business facts in four shapes:

| Same fact | SwiftRide | MedMove | CareWheels | TransitPlus |
|---|---|---|---|---|
| Trip date | `12/01/2026` | `20261201` | inside `2026-12-01T10:37:00-07:00` | UTC timestamp; the local date must be calculated |
| Member name | `Julie Wall` | 2 columns | JSON `name.first` / `name.last` | `Morales, Ashley` |
| Status "completed" | `CMP` | `COMP` | `COMPLETED` | `Completed` |

Without config, you'd write 13 procedures full of `CASE` statements, and new code for every new vendor. With config, **one generic procedure** reads these differences from tables. A new vendor means **new rows, not new code**: that's the "config-driven framework". The config is built **before** SILVER and the procedures because it's the specification. It says what SILVER looks like and how each RAW column becomes a SILVER column.

### The 6 tables (`RIDELAKE_DEV.CONFIG`)

| Table | Rows | One row = |
|---|---|---|
| `CFG_VENDOR` | 5 | a vendor: file format, how its times are expressed (`LOCAL`, `OFFSET`, `UTC`) |
| `CFG_MARKET` | 5 | a state and its time zone (`TX` → `America/Chicago`, `AZ` → `America/Phoenix`) |
| `CFG_FILE_FEED` | 13 | a feed: RAW table, stream, SILVER target, business key, JSON array to flatten, trailer columns, expected markets |
| `CFG_COLUMN_MAP` | 128 | one SILVER column of one feed: `SOURCE_EXPRESSION` + `CONVERSION_RULE` + `CONVERSION_ARG` |
| `CFG_CODE_MAP` | 24 | a vendor code → standard code (`CMP` → `COMPLETED`, `W` → `WHEELCHAIR`) |
| `CFG_DQ_RULE` | 21 | a quality check: `REJECT` (row goes to QUARANTINE) or `WARN` (row kept, issue logged) |

### How a column map row works

```
FEED_ID            TARGET_COLUMN   SOURCE_EXPRESSION                 CONVERSION_RULE  CONVERSION_ARG
SWIFTRIDE_TRIPS    PICKUP_TS_UTC   s.TRIP_DATE || ' ' || s.PICKUP_TIME   TS_LOCAL      MM/DD/YYYY HH24:MI
```

In words: "take the trip date and pickup time from the RAW row, read them with this format as **local market time**, and convert to UTC". In `SOURCE_EXPRESSION`, `s` is the RAW row, `l` is one element of the flattened JSON array (CareWheels legs), and `m` is the market row (for its time zone).

| Conversion rule | SQL the framework generates |
|---|---|
| `TEXT` | `NULLIF(TRIM(v), '')` |
| `INTEGER` / `DECIMAL` | `TRY_TO_NUMBER(v)` / `TRY_TO_DECIMAL(v, p, s)` |
| `DATE` | `TRY_TO_DATE(v, format)` |
| `TS_LOCAL` | `CONVERT_TIMEZONE(m.TIME_ZONE, 'UTC', TRY_TO_TIMESTAMP_NTZ(v, format))` |
| `TS_UTC` | `TRY_TO_TIMESTAMP_NTZ(v, format)` |
| `TS_OFFSET` | `CONVERT_TIMEZONE('UTC', TRY_TO_TIMESTAMP_TZ(v))` |
| `PHONE` | `REGEXP_REPLACE(v, '[^0-9]', '')` |
| `CODE` | `LEFT JOIN CFG_CODE_MAP` on type + vendor + source code |

The `TRY_` functions return NULL instead of failing. So "the source had a value but the converted value is NULL" means the value was bad, and that's exactly what the `VALID_FORMAT` and `CODE_MAPPED` rules detect.

### Data quality rules and the planted defects they catch

| Planted defect (batch) | Rule |
|---|---|
| missing MEMBER_ID (2) | `DQ_TRIP_001` NOT_NULL → REJECT |
| invalid date `13/01/2026` (2) | `DQ_TRIP_002` VALID_FORMAT → REJECT |
| negative MILES (2) | `DQ_TRIP_007` MIN_VALUE 0 → REJECT |
| unknown status `PND`, `DRIVER_CANCELLED_LATE` (2) | `DQ_TRIP_008` CODE_MAPPED → REJECT |
| drop-off before pickup (2) | `DQ_TRIP_010` EXPRESSION → REJECT |
| 0 miles on a completed trip (2) | `DQ_TRIP_011` EXPRESSION → WARN |
| duplicate rows in a file (2) | built into the framework: deduplication on `BUSINESS_KEY`, newest copy kept |

### How to do it by hand (without the tool)

1. **Deploy:** `snow sql -f snowflake/04_config/01_config_tables.sql -D db=RIDELAKE_DEV -c ridelake`, then the same command with `02_config_data.sql`. Or run `python ridelake.py snowflake config`, which does both.
2. **Change a rule:** edit the row in `02_config_data.sql`, then deploy again. `MERGE` updates the existing rows. Don't edit config tables directly in Snowsight: the next deploy would overwrite the change, and Git would no longer show the truth.
3. **Retire a row:** set `IS_ACTIVE = FALSE` rather than deleting it.
4. **Add a vendor:** add 1 `CFG_VENDOR` row, 3 `CFG_FILE_FEED` rows, its column map rows and code map rows. You need no new procedures, just a RAW table, stream and pipe for each feed (section 7).
5. **Inspect it in Snowsight:**
   ```sql
   SELECT * FROM RIDELAKE_DEV.CONFIG.CFG_COLUMN_MAP WHERE FEED_ID = 'SWIFTRIDE_TRIPS' ORDER BY COLUMN_ORDER;
   SELECT * FROM RIDELAKE_DEV.CONFIG.CFG_DQ_RULE ORDER BY RULE_ID;
   ```

**Tested:** SQL was built from the config for all 13 feeds and run on batch 1 in RAW, with **0 failed conversions**. Examples: SwiftRide FL `13:28` local → `18:28 UTC`; CareWheels 29 JSON trips → 37 leg rows; TransitPlus trailer rows excluded.

---

## 7c. SILVER: clean data in Apache Iceberg tables

```
RAW (messy, one table per vendor feed)  ──framework follows CONFIG──►  SILVER (clean, one table per entity)
RAW.SWIFTRIDE_TRIPS ┐
RAW.MEDMOVE_TRIPS   ├──────────────────────────────────────────────►  SILVER.TRIP
RAW.CAREWHEELS_TRIPS│
RAW.TRANSITPLUS_TRIPS┘
```

CONFIG is **not** part of SILVER. RAW is the ingredients, CONFIG is the recipe book, and SILVER is the cooked meal. Data flows only RAW → SILVER; CONFIG tells the framework how.

| SILVER table | One row = | Key (unique) | Fed by |
|---|---|---|---|
| `TRIP` | one leg of a trip | `VENDOR_CODE, TRIP_ID, LEG_NO` | 4 trip feeds |
| `INVOICE` | one invoice | `VENDOR_CODE, INVOICE_ID` | 4 invoice feeds |
| `COMPLAINT` | one complaint | `VENDOR_CODE, COMPLAINT_ID` | 4 complaint feeds |
| `VENDOR_FLEET` | vehicles of one type for one vendor | `VENDOR_CODE, VEHICLE_TYPE` | the fleet reference file |

**Business columns** are the `TARGET_COLUMN`s in `CFG_COLUMN_MAP`, now with real types: `DATE`, `TIMESTAMP_NTZ(6)` in UTC, and `NUMBER`. **Framework columns** are on every table:

| Column | Purpose |
|---|---|
| `ROW_HASH` | hash of the business columns: when a file is re-sent, only rows that really changed are updated |
| `DQ_WARNINGS` | `WARN` rules the row failed (kept anyway), e.g. `DQ_TRIP_011` |
| `SOURCE_FILE_NAME`, `SOURCE_ROW_NUM`, `RAW_LOAD_TS` | lineage: which file and line it came from, when it arrived |
| `BATCH_ID` | which framework run wrote it |
| `INSERTED_TS`, `UPDATED_TS` | when the row was created and last changed |

### Why Iceberg

```sql
CREATE ICEBERG TABLE TRIP (...)
  CATALOG         = 'SNOWFLAKE'              -- Snowflake keeps track of which files form the table
  EXTERNAL_VOLUME = 'RIDELAKE_ICEBERG_VOL'   -- files are written to YOUR bucket ridelake-iceberg1
  BASE_LOCATION   = 'RIDELAKE_DEV/silver/trip';
```

- In Snowflake you use it like any table: `SELECT`, `MERGE`, Time Travel, grants.
- The files are open **Parquet** (data) + **JSON/Avro** (metadata) in your own S3 bucket, so DuckDB, Spark or PyIceberg can read SILVER without Snowflake.
- Iceberg types: timestamps must be `TIMESTAMP_NTZ(6)`; whole numbers use `NUMBER(10,0)` or `NUMBER(19,0)`.

### What you see in S3

```
s3://ridelake-iceberg1/RIDELAKE_DEV/silver/trip.vRfBNKWo/metadata/00000-....metadata.json   ← created with the table
s3://ridelake-iceberg1/RIDELAKE_DEV/silver/trip.vRfBNKWo/data/....parquet                   ← appears with the first rows
```

Snowflake adds a random suffix (`.vRfBNKWo`) so a re-created table never overwrites old files. Every write creates a new metadata file, called a **snapshot**. That's how Iceberg does time travel.

### Access

SILVER is a **managed access** schema owned by `RL_RIDELAKE_ADMIN`:
- `RL_PIPELINE` can read and write SILVER, because the framework loads it.
- `RL_ENGINEER` can read it.
- Analysts get nothing here. SILVER holds names, birth dates and phone numbers, so analysts will use masked GOLD views. Iceberg tables use their own grant keyword: `GRANT ... ON ALL ICEBERG TABLES IN SCHEMA ...`.

### Check it

```sql
SHOW ICEBERG TABLES IN SCHEMA RIDELAKE_DEV.SILVER;
DESC TABLE RIDELAKE_DEV.SILVER.TRIP;
SELECT COUNT(*) FROM RIDELAKE_DEV.SILVER.TRIP;      -- 0 until the framework runs
```
```bash
aws s3 ls s3://ridelake-iceberg1/ --recursive --region ap-south-1
```

---

## 7d. The framework: the code that moves RAW → SILVER

```
RAW ──stream (new rows only)──► SP_RUN_FEED ──good rows──► SILVER (Iceberg)
                                    │  ▲      └─bad rows──► QUARANTINE.REJECTED_ROW
                                    │  └── reads CONFIG (column map, codes, time zones, DQ rules)
                                    └────► AUDIT.FRAMEWORK_RUN + AUDIT.FILE_CHECK (what happened)
```

The framework is **code we wrote**: one stored procedure, `FRAMEWORK.SP_RUN_FEED(feed_id)`. It has **no vendor-specific logic**. It reads the feed's CONFIG rows, turns them into SQL text, and executes that SQL (dynamic SQL). `SP_RUN_ALL()` calls it for every active feed. Code: [snowflake/05_framework/](../snowflake/05_framework/).

### What SP_RUN_FEED does, step by step

| Step | What | How |
|---|---|---|
| 1 | Read the feed | `SELECT ... FROM CFG_FILE_FEED WHERE FEED_ID = ...`: RAW table, stream, SILVER target, key, trailer settings |
| 2 | Anything new? | `SYSTEM$STREAM_HAS_DATA`. If not, return `NO_NEW_DATA` (costs almost nothing) |
| 3 | **CONFIG → SQL** | `LISTAGG` over `CFG_COLUMN_MAP` builds the column list. `CONVERSION_RULE = 'DATE'` becomes `TRY_TO_DATE(x, 'MM/DD/YYYY')`, `CODE` becomes a `LEFT JOIN CFG_CODE_MAP`, and each `CFG_DQ_RULE` becomes a check such as `MILES < 0` |
| 4 | Work table | `STAGING.WRK_<feed>`: an empty transient table with exactly the right columns. Created **before** the transaction, because DDL would commit it |
| — | `BEGIN TRANSACTION` | from here on, everything succeeds together or nothing happens |
| 5 | Read the stream | `INSERT INTO WRK SELECT <converted columns> FROM RAW.STRM_<feed>`. Each row keeps its raw text (`COL__SRC`) **and** its converted value (`COL`) |
| 6 | Nothing read? | commit and stop (RAW is never modified) |
| 7 | File check | rows per file vs the `TRAILER,<n>` line → `AUDIT.FILE_CHECK` (`OK`, `TRAILER_MISMATCH`, `TRAILER_MISSING`) |
| 8 | Drop trailer rows | they aren't data |
| 9 | Apply DQ rules | each row gets `REJECT_RULES` and `WARN_RULES` arrays, e.g. `["DQ_TRIP_007"]`. There are two built-in rules: business key not NULL, and file trailer OK |
| 10 | Duplicates | same business key twice → keep the newest copy, mark the others `IS_DUPLICATE` |
| 11 | Count | rows read, rejected, warned, duplicates |
| 12 | Rejected → QUARANTINE | one row per failed rule: file, line, rule, description, failed value, all source values |
| 13 | Good → SILVER | `MERGE` on the business key: **insert** new rows; **update** only when `ROW_HASH` (a fingerprint of all business columns) changed; otherwise leave the row alone |
| 14 | Log | one row in `AUDIT.FRAMEWORK_RUN` |
| — | `COMMIT` | **this moves the stream forward**, so the same rows are never processed twice |
| on error | `ROLLBACK` | nothing is half-written, the stream isn't moved (rows retried next run), and a `FAILED` row records the step and error |

**Why a stream + transaction:** a stream only moves forward when a DML statement that reads it **commits**. If anything fails, the rollback leaves the stream where it was, so no data is lost or skipped.

**`BATCH_ID`** is the next number from `FRAMEWORK.SEQ_BATCH_ID`, written on every SILVER row the run inserted or changed. Numbers are unique but can have gaps (1, 101, 102...): that's how Snowflake sequences work.

**`EXECUTE AS OWNER`:** the procedure runs with `RL_RIDELAKE_ADMIN`'s rights. `RL_PIPELINE` (and the scheduled task later) only needs `USAGE` on the procedure, not access to RAW or SILVER.

### Run it

```bash
python ridelake.py snowflake framework                    # deploy (tables + procedures)
python ridelake.py snowflake run                          # all feeds
python ridelake.py snowflake run --feed SWIFTRIDE_TRIPS   # one feed
```
```sql
CALL RIDELAKE_DEV.FRAMEWORK.SP_RUN_ALL();
CALL RIDELAKE_DEV.FRAMEWORK.SP_RUN_FEED('SWIFTRIDE_TRIPS');
```

### Check what happened

```sql
SELECT * FROM RIDELAKE_DEV.AUDIT.FRAMEWORK_RUN ORDER BY START_TS DESC;            -- one row per run
SELECT * FROM RIDELAKE_DEV.AUDIT.FILE_CHECK ORDER BY CHECKED_TS DESC;            -- one row per file
SELECT * FROM RIDELAKE_DEV.QUARANTINE.REJECTED_ROW ORDER BY REJECTED_TS DESC;    -- bad rows and why
SELECT * FROM RIDELAKE_DEV.STAGING.WRK_SWIFTRIDE_TRIPS;                          -- last run's work table (debugging)
SELECT MARKET_CODE, COUNT(*) FROM RIDELAKE_DEV.SILVER.TRIP WHERE STATUS_CODE = 'COMPLETED' GROUP BY 1;
```

### Result for batch 1

| | TRIP | INVOICE | COMPLAINT | VENDOR_FLEET |
|---|---|---|---|---|
| Rows in SILVER | 140 (CW 37, MM 26, SR 24, TP 53) | 82 | 32 | 11 |
| Rejected | 0 | 0 | 0 | 0 |

- All 9 TransitPlus trailers matched.
- A second run returned `NO_NEW_DATA` for all 13 feeds and changed nothing.
- S3 now has Parquet `data/` files next to each table's `metadata/` snapshots.

**Problems found while testing, and their fixes:**
1. `BATCH_ID` was text but RAW's column is a number. Fixed with a sequence. That failed run also proved the rollback and FAILED logging work.
2. Writing `BATCH_ID` back to RAW made the streams report false "new data". Fixed: RAW is never modified.

### Extra safety checks (file level)

Row rules catch bad **rows**. These four checks catch bad **files**. They're already built, so you don't need them for the demos. They're here so you know what they are.

| Check | What it answers | Where to look |
|---|---|---|
| **Reject rate** | "Is most of this file bad?" If more than `CFG_FILE_FEED.MAX_REJECT_PCT` (25 %) of a file's rows are rejected, the file is marked `HIGH_REJECT_RATE`. That usually means wrong column order. | `AUDIT.FILE_CHECK.REJECT_PCT`, `CHECK_STATUS` |
| **Schema drift** (JSON feeds) | "Did the vendor add a new field?" The fields in the new file are compared with every field sent before. A new one is marked `SCHEMA_DRIFT`; the rows still load. | `AUDIT.FILE_CHECK.NEW_JSON_FIELDS` |
| **File arrival** | "Did every expected file come today?" (feed × market × day vs `COPY_HISTORY`) | `python ridelake.py snowflake check-files --date 2026-12-02` → `AUDIT.FILE_ARRIVAL` |
| **Forced reload** | "The vendor resent a fixed file with the same name." Snowpipe skips names it already loaded, so this runs the pipe's COPY for that one file with `FORCE = TRUE`. | `python ridelake.py snowflake reload-file <s3 key>` |

### How it was tested without using the demo batches

A separate database, **`RIDELAKE_TEST`** (since removed; only DEV and PROD remain), was built with the same scripts. The only difference is that its pipes read from an internal stage (files put there by `PUT`) instead of S3. Batches 1 → 4 were replayed there. DEV and the S3 bucket still hold only batch 1, so batches 2–4 are fresh for the demos.

Batch 2 in TEST, which is what you'll see in DEV:

| Planted problem | Caught by | Result |
|---|---|---|
| SR0001100 missing member | `DQ_TRIP_001` | QUARANTINE |
| SR0001086 date `13/01/2026` | `DQ_TRIP_002/003/004/005` | QUARANTINE (1 row, 4 reasons) |
| SR0001162 status `PND` | `DQ_TRIP_008` | QUARANTINE |
| CW-2026-01166 status `DRIVER_CANCELLED_LATE` | `DQ_TRIP_008` | QUARANTINE |
| 400001118 miles `-21.2` | `DQ_TRIP_007` | QUARANTINE |
| 400001134 drop-off before pickup | `DQ_TRIP_010` | QUARANTINE |
| TP001188 completed with 0 miles | `DQ_TRIP_011` (WARN) | kept in SILVER, `DQ_WARNINGS = DQ_TRIP_011` |
| 6 duplicate rows in TransitPlus files | dedupe on business key | 6 skipped, newest copy kept |

Totals: **6 rows rejected, 6 duplicates, 1 warning.** Every other row reached SILVER.

### Demo runbook

**Team lead: batch 2 (bad rows)**

```bash
python ridelake.py aws upload 2                       # 27 files to S3 -> Snowpipe loads them by itself
python ridelake.py snowflake load-status --batch 2    # about 1 minute later: 27 files loaded
python ridelake.py snowflake tasks --now              # task graph runs RAW -> SILVER (or wait, if --on)
python ridelake.py snowflake tasks                    # about 1 minute later: every task SUCCEEDED
python ridelake.py snowflake check-files --date 2026-12-02
```

Then show the results in Snowsight:

```sql
SELECT FEED_ID, RULE_ID, COLUMN_NAME, FAILED_VALUE, RULE_DESCRIPTION, SOURCE_FILE_NAME, SOURCE_ROW_NUM
  FROM RIDELAKE_DEV.QUARANTINE.REJECTED_ROW ORDER BY FEED_ID;               -- the bad rows and why
SELECT TRIP_ID, LEG_NO, MILES, DQ_WARNINGS FROM RIDELAKE_DEV.SILVER.TRIP
 WHERE DQ_WARNINGS IS NOT NULL;                                              -- kept, but flagged
SELECT FEED_ID, STATUS, ROWS_READ, ROWS_REJECTED, ROWS_DUPLICATE, ROWS_INSERTED
  FROM RIDELAKE_DEV.AUDIT.FRAMEWORK_RUN ORDER BY START_TS DESC LIMIT 13;     -- the run log
```

What to say: *"The vendor files loaded as received. The framework read the rules from CONFIG and sent 6 bad rows to QUARANTINE with the exact rule, file and line. It removed 6 duplicates and flagged 1 suspicious trip. Nothing bad reached SILVER, and nothing was lost."*

Also show the dashboard's **Pipeline health** tab (section 7i): the rejected rows by rule, and the logged problems of the run.

**Manager: batches 3 and 4 (normal days)**

Before this demo switch the schedule on (`python ridelake.py snowflake tasks --on`). Then you only upload: Snowpipe loads RAW, the task graph moves it to SILVER within 5 minutes, and nobody types `run`. Run the same commands with `3` / `2026-12-03`, then `4` / `2026-12-04`. Every run is `SUCCESS`, QUARANTINE gets no new rows, and SILVER grows day by day:

```sql
SELECT SERVICE_DATE, VENDOR_CODE, COUNT(*) FROM RIDELAKE_DEV.SILVER.TRIP GROUP BY 1, 2 ORDER BY 1, 2;
```

Then open the dashboard (**Snowsight → Projects → Streamlit → RIDELAKE_DASHBOARD**): the new day is already in the **Business** tab, because `TSK_GOLD` refreshed GOLD by itself. The Pipeline health tab shows no new problems, because nothing went wrong. Afterwards: `python ridelake.py snowflake tasks --off`.

What to say: *"One generic procedure handles 4 vendors in 3 file formats. Every day goes from S3 to clean Iceberg tables to the star schema to this dashboard automatically, with an audit trail of every run and an email if anything goes wrong."*


## 7e. Task graph: the framework runs by itself

**Why:** Snowpipe loads RAW automatically, but until now someone had to type `snowflake run` to move RAW → SILVER. With a task graph, Snowflake does that step on a schedule. The pipeline is hands-free from the vendor file to SILVER.

- **Task**: Snowflake's alarm clock, "every N minutes run this SQL". It runs inside Snowflake; your PC can be off.
- **Task graph**: tasks linked in order. A child starts when its parent has finished.

```
TSK_ROOT  every 5 minutes, WHEN any of the 13 RAW streams has new rows
  |-- TSK_TRIP        CALL SP_RUN_TARGET('TRIP')          4 trip feeds        \
  |-- TSK_INVOICE     CALL SP_RUN_TARGET('INVOICE')       4 invoice feeds      | at the same time
  |-- TSK_COMPLAINT   CALL SP_RUN_TARGET('COMPLAINT')     4 complaint feeds    | (different tables)
  `-- TSK_FLEET       CALL SP_RUN_TARGET('VENDOR_FLEET')  1 fleet feed        /
          |
TSK_GOLD      after ALL 4 succeeded: CALL SP_REFRESH_GOLD()   (refresh the GOLD dynamic tables)
  |
TSK_GOLD_TEST after TSK_GOLD: EXECUTE DBT PROJECT ... ARGS='test'  (the 43 dbt tests, inside Snowflake)
TSK_FINALIZE  last, even if a task failed: CALL SP_FINISH_RUN(...)
              = did every file come? + ONE email if anything went wrong (section 7h)
```

So the whole flow is automatic:

```
upload -> S3 -> Snowpipe -> RAW -> STAGING -> AUDIT / QUARANTINE -> SILVER -> GOLD -> dashboard
  you    '-------------------------------- automatic ---------------------------------'
```

**Why TSK_GOLD waits for all 4:** a task with several parents (`AFTER TSK_TRIP, TSK_INVOICE, ...`) starts only when **all** of them succeeded. If one SILVER task fails, GOLD is not refreshed, so nobody sees a report built on half-loaded data. GOLD runs only when new data arrived, not every 5 minutes.

Files: [05_framework/06_tasks.sql](../snowflake/05_framework/06_tasks.sql) (the tasks), [05_framework/05_sp_gold_alerts.sql](../snowflake/05_framework/05_sp_gold_alerts.sql) (`SP_REFRESH_GOLD`, `SP_FINISH_RUN`).

### The timing logic

| Setting | Value | Why |
|---|---|---|
| `SCHEDULE` | 5 minutes | Files come once a day and Snowpipe needs about 1 minute, so SILVER is ready 1–6 minutes after an upload. Every minute gains nothing for daily files; every hour is too slow for a demo. |
| `WHEN SYSTEM$STREAM_HAS_DATA(...)` | any of 13 streams | The check runs **without a warehouse**. No new rows = nothing starts = no credits. The 12 × 24 = 288 checks a day are free; only real runs use `WH_RIDELAKE_ELT`. |
| `ALLOW_OVERLAPPING_EXECUTION` | FALSE | If a run is still busy after 5 minutes, the next one is skipped. There are never two at once. |
| `SUSPEND_TASK_AFTER_NUM_FAILURES` | 3 | 3 failed runs in a row switch the root off, so a broken graph doesn't burn credits every 5 minutes. |
| `USER_TASK_TIMEOUT_MS` | 30 minutes | A child stuck longer than that is stopped. |
| Warehouse | `WH_RIDELAKE_ELT` | X-Small, suspends after 60 s, watched by resource monitor `RM_RIDELAKE` (no email, stop at 100 %). |

**What makes it safe to run again and again:** each feed runs in its own transaction. A failed feed rolls back and its stream doesn't move, so the same rows are simply tried again on the next run. `SP_RUN_TARGET` raises an error if any feed failed. That makes the task show **FAILED** in the history, while the feeds that worked stay saved.

### On, off, run now

After a deploy the children are **on** (they wait for the root) and the root is **off**, so nothing runs by itself until you decide.

```bash
python ridelake.py snowflake tasks          # state of the 7 tasks + the last runs
python ridelake.py snowflake tasks --now    # run the graph once now (schedule stays off)
python ridelake.py snowflake tasks --on     # switch the 5-minute schedule on
python ridelake.py snowflake tasks --off    # switch it off again (do this after a demo)
```

By hand in Snowsight:

```sql
SELECT SYSTEM$TASK_DEPENDENTS_ENABLE('RIDELAKE_DEV.FRAMEWORK.TSK_ROOT');   -- on (root + children)
ALTER TASK RIDELAKE_DEV.FRAMEWORK.TSK_ROOT SUSPEND;                        -- off
EXECUTE TASK RIDELAKE_DEV.FRAMEWORK.TSK_ROOT;                              -- run once now
SELECT NAME, STATE, SCHEDULED_TIME, ERROR_MESSAGE
  FROM TABLE(RIDELAKE_DEV.INFORMATION_SCHEMA.TASK_HISTORY())
 WHERE DATABASE_NAME = 'RIDELAKE_DEV' ORDER BY SCHEDULED_TIME DESC;       -- history
```

In Snowsight you can also see the graph as a picture: **Monitoring → Task History**, or Data → RIDELAKE_DEV → FRAMEWORK → Tasks → TSK_ROOT → **Graph**.

### Tested in RIDELAKE_TEST (database since removed)

One new file was loaded and the graph started with `EXECUTE TASK`. Root (3 s) → the 4 children started at the same second → finalizer, all **SUCCEEDED**.

**Problem found:** in the first try only the root ran. A **suspended child is skipped**, even in a manual run. Fixed: the deploy script resumes the children and keeps only the root suspended.

**TSK_GOLD and the problem log, tested the same way:** a batch-2 file with bad rows was force-loaded again. All 7 tasks **SUCCEEDED**, GOLD was refreshed, and the finalizer logged the problems (at that time it also emailed them; the email is now switched off). A changed SILVER row reached `FCT_TRIP_LEG` with an **incremental** refresh (only that 1 row was rewritten).

**Problem found:** `LISTAGG(..., CHR(10))` failed: the separator of `LISTAGG` must be a constant. Fixed with `'\n'`.


## 7f. GOLD: star schema with dbt

**Why GOLD:** SILVER is clean, but it's shaped like the vendor files (one table per file type). Managers ask business questions instead: "How many trips did each vendor complete in Texas last week? How much did we pay? How many complaints?" GOLD reshapes the data for exactly those questions.

### Star schema: facts and dimensions

```
                 dim_date (WHEN)
                       |
dim_vendor (WHO) -- fct_trip_leg -- dim_member (FOR WHOM)
                       |
                 dim_market (WHERE)

fct_invoice and fct_complaint use the same dimensions.
```

| Kind | Meaning | RideLake tables |
|---|---|---|
| **Dimension** (`dim_`) | describes WHO / WHAT / WHERE / WHEN. Few rows, many text columns. | `dim_vendor` (4), `dim_market` (5), `dim_member` (76), `dim_date` (730 days) |
| **Fact** (`fct_`) | WHAT HAPPENED: one row per event, with keys to the dimensions and numbers to add up | `fct_trip_leg` (140), `fct_invoice` (82), `fct_complaint` (32) |
| **Report** (`rpt_`) | ready-made answer built from facts + dimensions | `rpt_vendor_daily` (vendor × market × day) |

Words to know:
- **Grain**: what one row of a fact means. `fct_trip_leg` = one leg of one trip. Decide the grain first; everything else follows from it.
- **Surrogate key**: one hashed key column per dimension (`vendor_key = md5(vendor_code)`). The fact computes the same hash, so the two always join. Macro: `dbt/macros/surrogate_key.sql`.
- **Degenerate dimension**: an id or code kept in the fact because it needs no table of its own (`trip_id`, `status_code`).
- **Measures**: the numbers: `miles`, `ride_minutes`, `billed_amount`, and 0/1 flags (`is_completed`), so `SUM(is_completed)` = completed legs.
- **Type 1 dimension**: `dim_member` keeps only the latest details (a new phone number overwrites the old one). Type 2 would keep the history; it isn't needed here.

### What dbt does

dbt (data build tool) turns `SELECT` files into tables. You write **only the SELECT**; dbt creates the table, works out the build order from `ref()`, and runs the tests.

```
dbt/
  dbt_project.yml      settings: staging = ephemeral, marts and reports = DYNAMIC TABLES (dim_date = table)
  profiles.yml         connection: role RL_DBT, warehouse WH_RIDELAKE_DBT (no secrets: filled by ridelake.py)
  macros/              surrogate_key, generate_schema_name (everything goes into schema GOLD)
  models/staging/      _sources.yml + stg_* : one per SILVER/CONFIG table, just picks + renames columns
  models/marts/        dim_* and fct_* + _marts.yml (descriptions and tests)
  models/reports/      rpt_vendor_daily
  tests/               assert_gold_trip_legs_match_silver.sql (GOLD rows = SILVER rows)
```

- `{{ source('silver','trip') }}` → `RIDELAKE_DEV.SILVER.TRIP` (a table dbt reads but doesn't build).
- `{{ ref('stg_trip') }}` → another dbt model. dbt builds it first.
- **Ephemeral** staging models create no object in Snowflake; dbt pastes their SQL into the models that use them.

### Dynamic tables: GOLD that refreshes itself

The facts, dimensions and the report are **dynamic tables**: a table that Snowflake keeps up to date from its `SELECT`. In `dbt_project.yml`:

```yaml
marts:
  +materialized: dynamic_table
  +target_lag: downstream            # don't refresh on your own, wait until asked
  +snowflake_warehouse: WH_RIDELAKE_DBT
  +refresh_mode: AUTO                # incremental (only changed rows) when possible
```

- dbt still **creates** them (code in Git, tests, docs). Snowflake **refreshes** them.
- `target_lag: downstream` + task `TSK_GOLD` = GOLD refreshes right after SILVER, only when new data came.
- **Incremental** where possible: a changed trip rewrites 1 row of `FCT_TRIP_LEG`, not the whole table. `dim_member` and the report do a full refresh (they use window functions and `current_date()`), which is tiny here.
- `dim_date` stays a plain table: a fixed calendar never needs a refresh.
- **Change tracking**: a dynamic table follows its sources through change tracking. Only a table's owner can switch it on, so `07_gold/01_gold_access.sql` switches it on for the SILVER and CONFIG tables.
- **Refresh by hand:** `CALL RIDELAKE_DEV.FRAMEWORK.SP_REFRESH_GOLD();` or `ALTER DYNAMIC TABLE RIDELAKE_DEV.GOLD.FCT_TRIP_LEG REFRESH;`
- History: `SELECT * FROM TABLE(RIDELAKE_DEV.INFORMATION_SCHEMA.DYNAMIC_TABLE_REFRESH_HISTORY()) ORDER BY DATA_TIMESTAMP DESC;`

> **Important:** when you **change the SQL** of a model, run `python ridelake.py dbt build --full-refresh`. For an existing dynamic table, plain `dbt build` only refreshes it with the **old** SQL. (Found in testing: a fix did not show up until `--full-refresh`.)

### Complaint category (instead of Cortex AI)

`fct_complaint.complaint_category` sorts each complaint text with simple keyword rules: Late pickup, Missed pickup, Driver behaviour, Vehicle condition, Billing, Dispatch, Compliment, Other. The plan was Cortex AI (`AI_SENTIMENT`, `AI_CLASSIFY`), but Snowflake answers *"AI function ... is not available for trial accounts"*, and the old `SNOWFLAKE.CORTEX.*` functions are blocked for new accounts. On a paid account the `CASE` can be replaced by `AI_CLASSIFY(description, [...])`.

A complaint about a trip that was **rejected** to QUARANTINE has no member in GOLD: its `member_key` is NULL (not an invented key), so the `relationships` test stays honest.

### Tests (43, all passing)

| Test | Checks |
|---|---|
| `unique` + `not_null` | every key identifies exactly one row and is never empty |
| `relationships` | every key in a fact exists in its dimension (no orphan rows) |
| `accepted_values` | `status_code` is only COMPLETED / NO_SHOW / CANCELLED; `complaint_category` only the 8 categories; ... |
| `assert_gold_trip_legs_match_silver` | GOLD has exactly as many trip legs per vendor as SILVER |

### Access and cost

- dbt runs as **`RL_DBT`**: it may read SILVER and CONFIG and create tables in GOLD, nothing else ([07_gold/01_gold_access.sql](../snowflake/07_gold/01_gold_access.sql)).
- `RL_ENGINEER`, `RL_ANALYST` and `RL_APP` automatically get `SELECT` on every GOLD table (future grants).
- dbt uses its own warehouse, `WH_RIDELAKE_DBT` (X-Small, under `RM_RIDELAKE`). A full build takes about 16 seconds.
- GOLD is Snowflake dynamic tables, not Iceberg: they're rebuilt from SILVER at any time, and fast for reports and apps.
- `RL_DBT` is granted to `RL_RIDELAKE_ADMIN`, so the admin (and the task graph, which runs as the admin) can refresh GOLD. For daily work you only use **`RL_RIDELAKE_ADMIN`**.

### Run it

```bash
python ridelake.py snowflake gold          # once: access for RL_DBT and the readers
python ridelake.py dbt build               # build every model + run every test (in dependency order)
python ridelake.py dbt build --full-refresh   # after changing a model's SQL (re-creates the dynamic tables)
python ridelake.py dbt build --select fct_trip_leg+   # one model and everything after it
python ridelake.py dbt docs generate       # documentation site in dbt/target (then: dbt docs serve)
```

`ridelake.py dbt` reads the account, user and key file from your Snowflake CLI connection, so the key pair is set up once (section 5). Your global `~/.dbt/profiles.yml` isn't used or changed.

**Without the tool:** set `RIDELAKE_SF_ACCOUNT`, `RIDELAKE_SF_USER` and `RIDELAKE_SF_PRIVATE_KEY_PATH`, then run `dbt build --project-dir dbt --profiles-dir dbt`.

### Result (batch 1)

| Vendor | Market | Trips | Completion % | Miles | Billed USD | Complaints / 100 trips |
|---|---|---|---|---|---|---|
| CareWheels | AZ | 14 | 77.8 | 190.9 | 722.56 | 14.3 |
| CareWheels | TX | 15 | 78.9 | 241.4 | 1,043.72 | 20.0 |
| MedMove | GA | 11 | 69.2 | 106.1 | 527.19 | 45.5 |
| MedMove | OH | 9 | 92.3 | 170.2 | 740.10 | 44.4 |
| SwiftRide | FL | 10 | 75.0 | 147.9 | 674.49 | 50.0 |
| SwiftRide | TX | 10 | 66.7 | 118.6 | 510.16 | 20.0 |
| TransitPlus | FL | 16 | 80.0 | 272.3 | 1,138.36 | 25.0 |
| TransitPlus | GA | 13 | 94.4 | 175.4 | 855.19 | 15.4 |
| TransitPlus | OH | 9 | 100.0 | 184.3 | 809.94 | 55.6 |

Example questions to try in Snowsight:

```sql
-- completed legs per vendor and vehicle mode
SELECT v.vendor_name, f.mode_code, SUM(f.is_completed) AS completed
  FROM RIDELAKE_DEV.GOLD.FCT_TRIP_LEG f JOIN RIDELAKE_DEV.GOLD.DIM_VENDOR v ON v.vendor_key = f.vendor_key
 GROUP BY 1, 2 ORDER BY 1, 2;
-- members over 80 and their trips
SELECT m.member_id, m.age, COUNT(*) AS legs
  FROM RIDELAKE_DEV.GOLD.FCT_TRIP_LEG f JOIN RIDELAKE_DEV.GOLD.DIM_MEMBER m ON m.member_key = f.member_key
 WHERE m.age_band = '80+' GROUP BY 1, 2 ORDER BY legs DESC;
```

**After each new batch:** nothing to do. The task graph updates SILVER, then `TSK_GOLD` refreshes GOLD, then `TSK_GOLD_TEST` runs the 43 dbt tests on the fresh GOLD. Run `dbt build` only when you change a model.

**Automatic GOLD tests (how it works):** Snowflake can run a dbt project itself (a *dbt project object*, `<db>.FRAMEWORK.RIDELAKE_DBT`). `python ridelake.py snowflake gold-tests --db <db>` copies `dbt/` into Snowflake, runs the tests once, and from then on the task `TSK_GOLD_TEST` runs them after every GOLD refresh. A failing test makes the task fail with the test's name in the error, and `TSK_FINALIZE` writes it to `OPS.ALERT_LOG` (dashboard → Pipeline health). Two things to know:
- Snowflake's built-in dbt is an older version (1.9) and does not know the `arguments:` test syntax. The command rewrites that in a temporary copy only; your `dbt/` files stay as they are.
- **After you change a test or a model, run `snowflake gold-tests` again**, otherwise Snowflake keeps testing the old copy.

---

## 7g. Governance: tags on personal data

**Why:** the trip files contain personal data of patients: name, phone, date of birth (PII, *personally identifiable information*). Governance starts with knowing **where** it is.

A **tag** is a label you stick on a column, for example `PII = 'PHONE'`. It changes nothing in the data. It lets you answer "where do we store personal data?" with one query, and it is the hook for masking later: a masking policy can be attached to a tag and then covers every column with that tag.

| Tag value | SILVER.TRIP (Iceberg) | GOLD.DIM_MEMBER |
|---|---|---|
| `NAME` | MEMBER_FIRST_NAME, MEMBER_LAST_NAME | FIRST_NAME, LAST_NAME |
| `PHONE` | MEMBER_PHONE | PHONE |
| `DATE_OF_BIRTH` | MEMBER_DOB | DATE_OF_BIRTH |

- Tag `GOVERNANCE.PII` and the SILVER tags: [07_gold/02_governance.sql](../snowflake/07_gold/02_governance.sql) (run by `python ridelake.py snowflake gold`).
- GOLD tags: a dbt **post-hook** in `dbt/models/marts/dim_member.sql`. A post-hook runs right after dbt builds the table, so the tags come back every time dbt re-creates it.
- Tags need Enterprise edition; this account has it.

```sql
-- where is personal data? (ACCOUNT_USAGE: up to 2 hours behind)
SELECT * FROM RIDELAKE_DEV.GOVERNANCE.V_PII_COLUMNS;
-- right now, for one table
SELECT TAG_VALUE, COLUMN_NAME
  FROM TABLE(RIDELAKE_DEV.INFORMATION_SCHEMA.TAG_REFERENCES_ALL_COLUMNS('RIDELAKE_DEV.GOLD.DIM_MEMBER', 'table'));
```

**Why no masking or row access:** both work **per role** (for example "analysts see `***-***-1234`", "the Texas role sees only TX rows"). RideLake is used by one person with one role, `RL_RIDELAKE_ADMIN`, who must see everything, so there would be nobody to hide data from. With more users, the next step would be a masking policy on tag `PII` and a row access policy on `market_code`.

---

## 7h. Alerts: problems are logged; the budget is the only email

**Why:** with the task graph on, nobody watches the runs. The finalizer task checks every run and records every problem.

> **Email policy:** the project sends **one** kind of email: Snowflake's **account budget** (50 credits a month, emailed when the projection passes it). The pipeline-problem email is **switched off** (`send_email BOOLEAN DEFAULT FALSE` in [05_sp_gold_alerts.sql](../snowflake/05_framework/05_sp_gold_alerts.sql)). Problems are still written to `OPS.ALERT_LOG` and shown on the dashboard's Pipeline health tab. To get the email back, set it to `TRUE` and run `python ridelake.py snowflake framework`.
>
> The warehouse **resource monitors** (`RM_RIDELAKE`, `RM_RIDELAKE_ADHOC`) no longer email: their 50/75/90 % warnings were removed, only the suspend at 100 % remains.

`TSK_FINALIZE` → `FRAMEWORK.SP_FINISH_RUN(start of this run)`:

1. File-arrival check for the days just processed (`AUDIT.FILE_ARRIVAL`).
2. Collects the problems **of this run only**:

| Problem | From |
|---|---|
| a feed ended `SUCCESS_WITH_REJECTS`, `SUCCESS_WITH_WARNINGS` or `FAILED` | `AUDIT.FRAMEWORK_RUN` |
| a file failed a check: trailer, high reject rate, schema drift | `AUDIT.FILE_CHECK` |
| an expected file is `MISSING`, `LATE`, `EMPTY` or `LOAD_FAILED` | `AUDIT.FILE_ARRIVAL` |
| a task failed | `INFORMATION_SCHEMA.TASK_HISTORY` |

3. No problems → nothing is written. Problems → one row in `OPS.ALERT_LOG` (and an email only if `send_email` is `TRUE`).

Example (tested in `RIDELAKE_TEST`):

```
RideLake (RIDELAKE_TEST) found 26 problem(s) in the pipeline run that started at 2026-12-08 20:22 UTC.

- feed SWIFTRIDE_TRIPS: SUCCESS_WITH_REJECTS (2 rows rejected, 0 warned)
- expected file MEDMOVE_TRIPS / GA / 2026-12-05: MISSING
...
```

**How the email is sent:** `SYSTEM$SEND_SNOWFLAKE_NOTIFICATION` through notification integration `RIDELAKE_EMAIL_INT` (the one the cost alerts use). Its `DEFAULT_RECIPIENTS` is your verified Snowflake email, set by `ridelake.py`, so no address is in the code ([00_account/07_alert_email.sql](../snowflake/00_account/07_alert_email.sql)).

```bash
python ridelake.py snowflake alerts --setup   # once: alerts go to your verified Snowflake email
python ridelake.py snowflake alerts           # show the last 5 alerts
```

**What already existed for cost:** resource monitors (stop at 100 %, no email) and the account budget (section 9).

---

## 7i. Dashboard: Streamlit in Snowflake

**Why:** a manager doesn't write SQL. The dashboard shows GOLD as a web page, **inside Snowflake**: no server, no hosting, no password of your own. Snowflake runs the Python file with a ready-made session.

Open it: **Snowsight → Projects → Streamlit → RIDELAKE_DASHBOARD**.

| Tab | Shows |
|---|---|
| **Business** | filters (dates, vendors, markets); trips, completion rate, billed USD, complaints per 100 trips; completion rate and complaints by vendor; billed per day; complaints by category; vendor summary table; complaint texts |
| **Pipeline health** | last run of every feed, expected files per day (received / missing / late), rejected rows by rule, problems logged by the task graph |

- Code: [apps/streamlit/streamlit_app.py](../apps/streamlit/streamlit_app.py). Object: [08_apps/01_streamlit.sql](../snowflake/08_apps/01_streamlit.sql) (`RIDELAKE_DEV.APPS.RIDELAKE_DASHBOARD`).
- Queries run on `WH_RIDELAKE_APP` (X-Small, under `RM_RIDELAKE`). Results are cached for 5 minutes, so clicking around doesn't keep the warehouse busy. The **Refresh data now** button clears the cache.
- Deploy or update after changing the file:

```bash
python ridelake.py snowflake app     # stage + upload the .py + CREATE STREAMLIT
```

**By hand:** `CREATE STAGE`, `PUT file://apps/streamlit/streamlit_app.py @RIDELAKE_DEV.APPS.STG_STREAMLIT AUTO_COMPRESS=FALSE OVERWRITE=TRUE`, then `CREATE STREAMLIT ... FROM '@...STG_STREAMLIT' MAIN_FILE='streamlit_app.py' QUERY_WAREHOUSE=WH_RIDELAKE_APP`.

---

## 7j. DEV and PROD

**DEV** is the workshop: you build and test here. **PROD** is the shop: the copy that real vendor files flow into and the manager looks at. The code is the same; only the database and the S3 folder differ.

```
                  S3 bucket ridelake-landing1  (one bucket, two folders)
                  ├── swiftride/ medmove/ ...        → DEV pipes   → RIDELAKE_DEV
                  └── prod/swiftride/ prod/medmove/  → PROD pipes  → RIDELAKE_PROD
```

**How the two are kept apart:** S3 sends one event per new file to the same Snowflake queue. Each pipe only loads files under *its own* stage path (`s3://bucket/swiftride/` for DEV, `s3://bucket/prod/swiftride/` for PROD), so DEV never loads a `prod/` file and PROD never loads a DEV file. The folder comes from `landing_prefix` in [02_landing/02_stages.sql](../snowflake/02_landing/02_stages.sql), set by `ridelake.py` (`LANDING_PREFIX`). No AWS change was needed.

**Path parsing counts from the end.** The framework reads the market from the file path. It used `SPLIT_PART(path, '/', 3)`, which breaks as soon as a `prod/` folder is added in front. It now uses `-3` (third from the **end**: `.../<market>/<date>/<file>`), so any prefix works. `SP_RELOAD_FILE` does the same. Tested in `RIDELAKE_TEST`: the same rows read, the same rows rejected.

| | DEV | PROD |
|---|---|---|
| Database | `RIDELAKE_DEV` | `RIDELAKE_PROD` |
| S3 folder | top level | `prod/` |
| Upload | `python ridelake.py aws upload 1` | `python ridelake.py aws upload 1 --env prod` |
| dbt | `dbt build` | `dbt build --target prod` |
| Any command | default | add `--db RIDELAKE_PROD` |
| Dashboard | *RideLake dashboard (RIDELAKE_DEV)* | *RideLake dashboard (RIDELAKE_PROD)* |
| Task timer | on for demos | always on |

**Deploying PROD** (already done; the same list is how you would redo it):

```bash
python ridelake.py snowflake landing   --db RIDELAKE_PROD
python ridelake.py snowflake config    --db RIDELAKE_PROD
python ridelake.py snowflake silver    --db RIDELAKE_PROD
python ridelake.py snowflake framework --db RIDELAKE_PROD
python ridelake.py snowflake gold      --db RIDELAKE_PROD
python ridelake.py dbt build --target prod
python ridelake.py snowflake gold-tests --db RIDELAKE_PROD
python ridelake.py snowflake app       --db RIDELAKE_PROD
python ridelake.py snowflake tasks --on --db RIDELAKE_PROD
```

**Promoting a change:** change and test in DEV → run the same scripts with `--db RIDELAKE_PROD` → `dbt build --target prod --full-refresh` if a model's SQL changed. Note: re-running `snowflake framework` re-creates the tasks **suspended**, so run `tasks --on` again afterwards.

---

## 8. Two AWS accounts: yours and Snowflake's

Snowflake has no data centers of its own. Every Snowflake account runs on a public cloud: **AWS, Azure or Google Cloud**, chosen at signup. RideLake's account runs on AWS Mumbai, inside **Snowflake's own AWS account** (`123456789012`), which you never log in to.

```
┌──────────────────────────────────┐        ┌──────────────────────────────────────┐
│  YOUR AWS account                │        │  SNOWFLAKE's AWS account 123456789012│
│  S3 ridelake-landing1   ─────────┼─ ① ───►│  SQS queue sf-snowpipe-...           │
│  S3 ridelake-iceberg1            │  event │      ▼                               │
│  IAM roles                       │        │  your Snowflake account ORGNAME-...  │
│        ▲                         │        │  (warehouses, tables, pipes)         │
│        └─────────────────────────┼── ② ───┤  IAM user tbyj2000-s                 │
│        Snowflake assumes the role│        │                                      │
└──────────────────────────────────┘        └──────────────────────────────────────┘
```

| Link | Direction | How |
|---|---|---|
| ① | your S3 → Snowflake's SQS | S3 event notification on your bucket |
| ② | Snowflake → your S3 | Snowflake's IAM user assumes your IAM role (cross-account role + external ID) |

Both values in `parameters.yaml` contain Snowflake's account number: `SnowflakeIamUserArn` (`arn:aws:iam::123456789012:user/...`) and `SnowpipeSqsArn` (`arn:aws:sqs:ap-south-1:123456789012:...`). That's why the SQS queue is real AWS SQS but doesn't appear in your console. Snowflake creates it, owns it and pays for it.

**On other clouds** the idea is the same, with different services: on Azure, Blob Storage + Event Grid; on Google Cloud, Cloud Storage + Pub/Sub. Choose Snowflake on the same cloud and region as the company's data.

**Iceberg tables** (SILVER, next step) split the work between the two accounts:

| Part | Where |
|---|---|
| Compute (warehouse) | Snowflake's AWS account |
| Catalog (which files belong to which table) | Snowflake |
| Data (Parquet) + metadata files | **your** bucket `ridelake-iceberg1` |

Unlike normal tables, Iceberg files are open, so DuckDB or Spark can read the same SILVER tables directly from S3.

---

## 9. Cost control and bill alerts

| Guard | Covers | Limit | Emails at | Hard stop |
|---|---|---|---|---|
| Resource monitor `RM_RIDELAKE` | warehouses ELT, DBT, APP, DEPLOY + `COMPUTE_WH` | 40 credits / month | none (no email) | suspends at 100 % |
| Resource monitor `RM_RIDELAKE_ADHOC` | warehouse ADHOC | 10 credits / month | none (no email) | suspends immediately at 100 % |
| Snowflake account budget | **everything**: warehouses, Snowpipe, tasks, Cortex, notebooks | 50 credits / month | when projected spend passes the limit | none (warns only) |
| AWS budget `ridelake-monthly` | the whole AWS account | $5 / month | 50, 80, 100 % actual; 100 % forecast | none |

Resource monitors only count **warehouse** credits. The account budget also sees serverless services, but it never stops anything. That's why there are both.

### Where the email comes from

| Alert | Email from | You type it? |
|---|---|---|
| Resource monitors | `NOTIFY_USERS = ("<your user>")` → your Snowflake profile email | No |
| Snowflake budget | `ridelake.py` reads your profile email with `DESC USER` and passes it as `<% notify_email %>`; the repo has only the placeholder | No |
| AWS budget | `BudgetEmail` in `infra/aws/parameters.yaml` (git-ignored), then `aws deploy` | Yes, once |

Your Snowflake email must be **verified** (Snowsight → your name → Settings → Profile). Also turn on resource monitor notifications under Settings → Notifications.

### Commands

```bash
python ridelake.py snowflake cost-alerts               # monitors + budget (also part of 'snowflake setup')
python ridelake.py snowflake cost-alerts --budget 80   # different budget, in credits
python ridelake.py snowflake cost                      # credits this month per service vs limits
python ridelake.py snowflake cost --aws                # + AWS cost per service (Cost Explorer, $0.01 per call)
```

### Where to see it in Snowsight (role ACCOUNTADMIN)

**Admin → Cost Management**:
- *Account Overview*: credits and remaining trial balance.
- *Consumption*: spend per warehouse and service.
- *Budgets*: the account budget.
- *Resource Monitors*: quotas and triggers.

**Admin → Warehouses** shows each warehouse's monitor and auto-suspend setting.

```sql
SHOW RESOURCE MONITORS;
CALL SNOWFLAKE.LOCAL.ACCOUNT_ROOT_BUDGET!GET_SPENDING_LIMIT();
SHOW NOTIFICATION INTEGRATIONS;                   -- RIDELAKE_EMAIL_INT
SELECT SERVICE_TYPE, NAME, ROUND(SUM(CREDITS_USED), 3) AS CREDITS
FROM SNOWFLAKE.ACCOUNT_USAGE.METERING_HISTORY
WHERE START_TIME >= DATE_TRUNC('month', CURRENT_DATE())
GROUP BY 1, 2 HAVING CREDITS > 0 ORDER BY 3 DESC;
```

The budget isn't created with `CREATE`. It's the built-in object `SNOWFLAKE.LOCAL.ACCOUNT_ROOT_BUDGET`, configured by calling its methods, so you'll find it under *Budgets* in the UI, not in the database tree.

### Where credits go

| Spender | Seen as | Keep it low |
|---|---|---|
| Warehouses | `WAREHOUSE_METERING` | X-Small, 60 s auto-suspend, every warehouse under a monitor |
| `COMPUTE_WH` (trial default, used by the CLI) | `WAREHOUSE_METERING` | under `RM_RIDELAKE`, 60 s suspend |
| Snowsight Notebooks / Workspaces | `SNOWPARK_CONTAINER_SERVICES` | close notebooks when done |
| Snowpipe | `PIPE` | tiny per file |
| Cloud services | `CLOUD_SERVICES_ONLY` | free up to 10 % of daily warehouse use |
| Cortex AI | `AI_INFERENCE` | small test sets |

As of 2026-12-08 the project had used about **10 credits (≈ $30)**: 5.6 on `COMPUTE_WH` and 4.5 on Snowsight notebooks.

---

## 10. Tools and technologies

| Tool | What RideLake uses it for | Cost |
|---|---|---|
| Python + Faker | Generate the synthetic vendor files | Free |
| Amazon S3 | `ridelake-landing1` (vendor files), `ridelake-iceberg1` (Iceberg files) | Cents |
| Amazon SQS | Snowflake-managed queue that triggers Snowpipe | Paid by Snowflake |
| AWS IAM | Two least-privilege roles Snowflake assumes | Free |
| AWS CloudFormation | `infra/aws/ridelake-aws.yaml`: buckets, roles, event, budget | Free |
| AWS Budgets | Spend alert email | Free |
| AWS CLI | Deploy the stack, upload batches | Free |
| Snowflake (Enterprise trial, AWS ap-south-1) | All processing | $400 trial credits |
| Snowflake CLI (`snow`) | Run SQL files in order, later dbt and Streamlit deploys | Free |
| VS Code + Snowflake extension | Edit and run SQL, browse objects | Free |
| Snowpipe | Auto-load files from S3 | Serverless, tiny |
| Streams + tasks | Change capture + scheduling of the framework | Credits |
| Snowpark Python | DQ rules engine, trailer check | Credits |
| Apache Iceberg + Parquet | SILVER tables in your own bucket, open format | S3 storage |
| dbt Projects on Snowflake | GOLD facts and dimensions with tests | Credits |
| Cortex AI | Complaint category and sentiment | Tiny |
| Streamlit in Snowflake | Business KPIs + pipeline health app | Credits |
| Secure Data Sharing | Share aggregates with a second (partner) account | Free |
| DuckDB / PyIceberg | Read SILVER/GOLD Iceberg tables from a laptop | Free |
| GitHub + GitHub Actions | Repository, CI/CD (DEV on PR, PROD on merge) | Free |

**Snowflake features by layer:**
- **Loading:** storage integration, stages, file formats, COPY, Snowpipe, `VARIANT`, directory tables.
- **Transformation:** streams, tasks, stored procedures, UDFs, config tables, MERGE.
- **Open format:** Iceberg tables, external volume, Horizon catalog.
- **GOLD:** dbt, dynamic tables, materialized and secure views.
- **Security:** RBAC, managed access, future grants, key-pair authentication.
- **Governance:** classification, tags, masking and row access policies, access history, data metric functions.
- **Operations:** resource monitors, budgets, alerts, event table, Git integration.

---

## 11. Command reference

| Command | What it does |
|---|---|
| `python ridelake.py generate` | Rebuild the 4 test batches and `TEST_BATCHES.md` |
| `python ridelake.py aws deploy` | Create or update the AWS stack from `parameters.yaml` |
| `python ridelake.py aws upload <1-4> --env prod` | Upload a batch into the `prod/` folder (loaded by the PROD pipes) |
| `python ridelake.py aws status` | Show bucket names and role ARNs |
| `python ridelake.py aws upload <1-4> [--step late\|resend]` | Upload one test batch |
| `python ridelake.py snowflake keygen [--account --user]` | Create the key pair for the CLI |
| `python ridelake.py snowflake check` | Test the connection, compare regions |
| `python ridelake.py snowflake setup` | Run the account and database SQL scripts |
| `python ridelake.py snowflake trust-values [--write]` | Read Snowflake's IAM user ARN and external IDs |
| `python ridelake.py snowflake verify` | Test access to both buckets |
| `python ridelake.py snowflake landing` | Deploy file formats, stages, RAW tables, streams, pipes; save the SQS ARN |
| `python ridelake.py snowflake load-status [--batch N]` | Compare `COPY_HISTORY` with the manifest |
| `python ridelake.py snowflake config [--db]` | Deploy the framework config tables and their rows |
| `python ridelake.py snowflake silver [--db]` | Create the SILVER Iceberg tables |
| `python ridelake.py snowflake framework [--db]` | Deploy AUDIT/QUARANTINE tables and the framework procedures |
| `python ridelake.py snowflake run [--feed ID] [--db]` | Run the framework now (all feeds or one) and show the counts |
| `python ridelake.py snowflake tasks [--on\|--off\|--now]` | Task graph: state, last runs; switch on / off; run once |
| `python ridelake.py snowflake check-files --date D` | Expected files of one day: received / late / missing / empty / failed |
| `python ridelake.py snowflake reload-file <key>` | Force-load a resent file that Snowpipe skipped |
| `python ridelake.py snowflake gold` | GOLD access for dbt + PII tags |
| `python ridelake.py dbt build [--full-refresh]` | Build GOLD (dynamic tables) and run the 43 tests |
| `python ridelake.py snowflake gold-tests` | Put the dbt project inside Snowflake; task `TSK_GOLD_TEST` runs the 43 tests after every GOLD refresh |
| `python ridelake.py snowflake alerts [--setup]` | Alert emails: set the recipient; show the last alerts |
| `python ridelake.py snowflake app` | Deploy / update the Streamlit dashboard |
| `python ridelake.py snowflake cost-alerts [--budget N]` | Email alerts: resource monitors + account budget |
| `python ridelake.py snowflake cost [--aws]` | Credits used this month vs the limits |
| `python ridelake.py --dry-run <command>` | Print what would run, without running it |

---

## 12. Troubleshooting

| Problem | Fix |
|---|---|
| `aws: command not found` | Install AWS CLI v2 and open a new terminal; don't run scripts through `bash` (WSL) in PowerShell |
| `'snow' was not found` | Activate `.venv` and `pip install -r requirements.txt` |
| CloudFormation: bucket already exists | Change `BucketSuffix` or `ProjectPrefix` |
| `409 conflicting conditional operation` | The bucket name is still being released (up to about an hour). Delete the rolled-back stack, wait, deploy again. |
| `Connection ridelake is not configured` | Run `snow connection add ...` |
| `JWT token is invalid` | Public key not on the user, wrong user, or locator instead of `ORGNAME-ACCOUNTNAME`; check `DESC USER` → `RSA_PUBLIC_KEY_FP` |
| `verify`: Access Denied / not authorized to `sts:AssumeRole` | Phase 2 not deployed: `trust-values --write`, then `aws deploy` |
| `verify` fails after re-creating the integration | New external ID: `trust-values --write` and `aws deploy` again |
| Snowflake region ≠ AWS region | Set `AwsRegion`; delete a stack in the wrong region first (IAM role names are global) |
| `Bulk grant on objects of type PIPE` | Grant each pipe separately |
| File uploaded but not loaded | See "If a file doesn't load" in section 7 |
| `UserWarning: Encoding mismatch` | Harmless Windows code page warning |
| dbt model changed but GOLD shows the old result | Dynamic tables keep their SQL: `python ridelake.py dbt build --full-refresh` |
| `AI function ... is not available for trial accounts` | Cortex AI needs a paid account; the keyword rules in `fct_complaint` are used instead |
| Streamlit: *"Installing dependencies failed because the pyproject.toml file does not exist"* | The app was created on the container runtime. `08_apps/01_streamlit.sql` now sets `RUNTIME_NAME = 'SYSTEM$WAREHOUSE_RUNTIME'` (runs on `WH_RIDELAKE_APP`); redeploy with `python ridelake.py snowflake app` |
| No problem email | By design it is off (`send_email` is `FALSE`); problems are in `OPS.ALERT_LOG` and on the dashboard. The budget email needs a verified email in Snowsight → Profile |

---

## 13. Security rules

- **Never committed:** `infra/aws/parameters.yaml`, `.env`, private keys (`*.p8`, kept in `~/.snowflake/keys/`) and `~/.snowflake/config.toml`. `.gitignore` covers them.
- No AWS access keys are stored in Snowflake. Snowflake assumes IAM roles with external IDs, which protects against the confused-deputy problem.
- Each IAM role reaches only its own bucket, with only the actions it needs.
- Email addresses for alerts are read from Snowflake at run time, not written into the repository.
- All data is synthetic.

---

## 14. What comes next

The Snowflake platform is complete for one person: upload → RAW → SILVER → GOLD → dashboard, all automatic, with tests, audit, quarantine, PII tags and a problem log.

Left for you:
1. **Demos**: batch 2 for the team lead, batches 3–4 for the manager (runbook in section 7d).
2. ~~RIDELAKE_TEST~~: dropped. Only DEV and PROD remain.

PROD is built (section 7j). Skipped on purpose (useful in a team, not for one person):
- **CI/CD**: GitHub Actions that test and deploy on every push. It needs a Git repository and a team.
- **Data sharing, DuckDB reads**: not needed when everything stays in one Snowflake account.
- **Cortex AI**: blocked on trial accounts. With a paid account, replace the keyword `CASE` in `fct_complaint` with `AI_CLASSIFY` and add `AI_SENTIMENT`.
