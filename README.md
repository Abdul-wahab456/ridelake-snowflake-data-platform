# RideLake: Multi-Vendor NEMT Data Platform on Snowflake

![Snowflake](https://img.shields.io/badge/Snowflake-29B5E8?logo=snowflake&logoColor=white)
![AWS S3](https://img.shields.io/badge/AWS%20S3-569A31?logo=amazons3&logoColor=white)
![CloudFormation](https://img.shields.io/badge/CloudFormation-FF4F8B?logo=amazonaws&logoColor=white)
![Apache Iceberg](https://img.shields.io/badge/Apache%20Iceberg-1E4C7A)
![dbt](https://img.shields.io/badge/dbt-FF694B?logo=dbt&logoColor=white)
![Python](https://img.shields.io/badge/Python-3776AB?logo=python&logoColor=white)
![Streamlit](https://img.shields.io/badge/Streamlit-FF4B4B?logo=streamlit&logoColor=white)

RideLake collects ride data from four fictional non-emergency medical transportation (NEMT) vendors. Each vendor sends its own file format for each state it serves. RideLake loads the files into Snowflake, standardizes them into one trusted model, and serves it to a dashboard. Two environments: `RIDELAKE_DEV` (practice) and `RIDELAKE_PROD`.

**Flow:** vendor files → AWS S3 → Snowpipe → RAW → config-driven framework → SILVER (Apache Iceberg) → GOLD (dbt dynamic tables, tested automatically) → Streamlit dashboard

Architecture diagram: [architecture/ridelake_architecture_v2.drawio](architecture/ridelake_architecture_v2.drawio) (open it with draw.io / diagrams.net).

## Quick start

```bash
python -m venv .venv && .venv/Scripts/activate        # macOS/Linux: source .venv/bin/activate
pip install -r requirements.txt
python ridelake.py generate                  # 1. sample data in 4 test batches
python ridelake.py aws deploy                # 2. AWS stack (S3 + IAM) from CloudFormation YAML
python ridelake.py snowflake keygen          # 3. key pair for the Snowflake CLI, then 'snow connection add'
python ridelake.py snowflake setup           # 4. roles, warehouses, monitors, integration, volume, databases
python ridelake.py snowflake trust-values --write && python ridelake.py aws deploy
python ridelake.py snowflake verify          # 5. Snowflake can reach both buckets
```

Everything in one place: **[docs/RIDELAKE_GUIDE.md](docs/RIDELAKE_GUIDE.md)**

## Repository layout

```
├── ridelake.py                       one command-line tool for every setup step
├── architecture/                     architecture diagrams (draw.io)
│   └── ridelake_architecture_v2.drawio   page 1: numbered data flow, page 2: tech stack
├── docs/
│   ├── RIDELAKE_FROM_SCRATCH.md      LEARNING PATH: everything built, in order, explained from zero
│   ├── RIDELAKE_GUIDE.md             THE guide: progress, setup, AWS, connection, every object, costs
│   ├── VENDOR_FILE_FORMATS.md        column layouts and codes per vendor
│   └── TEST_BATCHES.md               the 4 test batches (generated)
├── infra/aws/
│   ├── ridelake-aws.yaml             CloudFormation: S3 buckets, IAM roles, S3 → Snowpipe events, budget
│   └── parameters.example.yaml       copied to parameters.yaml (git-ignored)
├── snowflake/                        SQL run in order by the Snowflake CLI
│   ├── 00_account/                   roles, warehouses, resource monitors, storage integration, external volume, alert email
│   ├── 01_database/                  RIDELAKE_DEV / RIDELAKE_PROD and their schemas
│   ├── 02_landing/                   file formats, stages
│   ├── 03_raw/                       RAW tables, streams, pipes, grants
│   ├── 04_config/                    framework config: vendors, feeds, column map, codes, DQ rules
│   ├── 05_framework/                 AUDIT, QUARANTINE, SP_RUN_FEED / SP_RUN_ALL, file checks, GOLD refresh + alerts, task graph
│   ├── 06_silver/                    SILVER Apache Iceberg tables
│   ├── 07_gold/                      GOLD access for dbt (role RL_DBT), PII tags
│   └── 08_apps/                      Streamlit dashboard object
├── dbt/                              GOLD star schema as dynamic tables: staging, dim_*, fct_*, rpt_*, tests
├── apps/streamlit/                   streamlit_app.py: the dashboard (Streamlit in Snowflake)
├── sample-data/
│   ├── generate_vendor_files.py      Python + Faker generator (deterministic)
│   ├── manifest.csv                  every file, row count, planted defects
│   └── batches/                      batch_01 … batch_04 (batch 2 = bad rows, others clean)
└── requirements.txt
```

## Progress

| Step | Status |
|---|---|
| Design document, architecture diagram, tech stack | ✅ |
| ① Source data: 4 test batches, vendor format spec | ✅ |
| ② AWS: CloudFormation stack in ap-south-1 (`ridelake-landing1`, `ridelake-iceberg1`, IAM roles) | ✅ phases 1–2 |
| Snowflake account: roles, warehouses, monitors, integration, volume, databases; S3 access verified | ✅ |
| LANDING + RAW: file formats, stages, 13 RAW tables, streams, pipes, S3 events (phase 3); batch 1 loaded 28/28 | ✅ |
| Cost alerts: resource monitors (suspend at 100 %, no email), account budget, `snowflake cost` | ✅ |
| RAW → SILVER framework (config, procedures, DQ rules, file checks) + SILVER Iceberg tables; batch 1 in SILVER, batches 2–4 rehearsed | ✅ |
| Task graph: framework runs by itself every 5 minutes when new data arrives, then refreshes GOLD | ✅ |
| GOLD with dbt: star schema (4 dimensions, 3 facts, 1 report) as dynamic tables, 43 tests passing | ✅ |
| GOLD tests run automatically after every refresh (task `TSK_GOLD_TEST`, dbt inside Snowflake) | ✅ |
| Governance: personal columns tagged `PII` in SILVER and GOLD | ✅ |
| Alerts: problems of each run logged + on the dashboard; the only email is the account budget (50 credits) | ✅ |
| Streamlit dashboard in Snowflake (business + pipeline health) | ✅ |
| Cortex AI | ❌ not available on trial accounts (keyword rules instead) |
| PROD: `RIDELAKE_PROD` deployed (own S3 folder `prod/`, own tasks, own dashboard) | ✅ |
| CI/CD, sharing, DuckDB | skipped: one person |

All data is synthetic. No real members, patients or companies.
