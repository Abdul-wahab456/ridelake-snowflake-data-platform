#!/usr/bin/env python3
"""RideLake command-line helper: one entry point for every setup step.

Works the same in PowerShell, Command Prompt, Git Bash, macOS and Linux.

  python ridelake.py generate                      1. write the 4 test batches of vendor files
  python ridelake.py aws deploy                    2. create / update the AWS stack (CloudFormation)
  python ridelake.py aws status                       show the stack outputs (bucket names, role ARNs)
  python ridelake.py aws upload 1                     upload test batch 1 (triggers Snowpipe)
  python ridelake.py snowflake keygen              3. create a key pair for the Snowflake CLI
  python ridelake.py snowflake check                  test the connection, show account and region
  python ridelake.py snowflake setup               4. roles, warehouses, monitors, integration, volume, databases
  python ridelake.py snowflake trust-values --write   copy Snowflake's IAM user ARN + external IDs to parameters.yaml
  python ridelake.py snowflake verify                 prove Snowflake can reach both S3 buckets
  python ridelake.py snowflake landing             5. file formats, stages, RAW tables, streams, pipes (+ SQS ARN)
  python ridelake.py snowflake load-status --batch 1  compare what Snowpipe loaded with the batch manifest
  python ridelake.py snowflake config / silver / framework   CONFIG, SILVER Iceberg, RAW -> SILVER framework
  python ridelake.py snowflake tasks --on             task graph: run the framework every 5 minutes
  python ridelake.py snowflake gold                6. GOLD access for dbt
  python ridelake.py dbt build                        build + test the GOLD star schema (dbt)
  python ridelake.py snowflake gold-tests          7. dbt project inside Snowflake: tests run after every GOLD refresh
  python ridelake.py snowflake alerts                 problems logged by the task graph (email is off)
  python ridelake.py snowflake app                 8. the Streamlit dashboard

Put --dry-run before the group to print the commands without running them:
  python ridelake.py --dry-run aws deploy

Settings (environment variables): RIDELAKE_STACK (default ridelake-aws),
RIDELAKE_SNOW_CONNECTION (default ridelake), LANDING_BUCKET (override for uploads).
See docs/RIDELAKE_GUIDE.md for the full walkthrough.
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent
# folder in the shared landing bucket per environment (DEV files at the top, PROD files under prod/)
LANDING_PREFIX = {"RIDELAKE_DEV": "", "RIDELAKE_PROD": "prod/"}
AWS_DIR = ROOT / "infra" / "aws"
TEMPLATE = AWS_DIR / "ridelake-aws.yaml"
PARAMS = AWS_DIR / "parameters.yaml"
PARAMS_EXAMPLE = AWS_DIR / "parameters.example.yaml"
SF_DIR = ROOT / "snowflake"
BATCH_DIR = ROOT / "sample-data" / "batches"
GENERATOR = ROOT / "sample-data" / "generate_vendor_files.py"

STACK = os.environ.get("RIDELAKE_STACK", "ridelake-aws")
SNOW_CONNECTION = os.environ.get("RIDELAKE_SNOW_CONNECTION", "ridelake")
DATABASES = ["RIDELAKE_DEV", "RIDELAKE_PROD"]
ACCOUNT_SCRIPTS = [
    "00_account/01_roles.sql",
    "00_account/02_warehouses.sql",
    "00_account/03_resource_monitors.sql",
    "00_account/04_storage_integration.sql",
    "00_account/05_external_volume.sql",
    "00_account/06_budget.sql",
    "00_account/07_alert_email.sql",
]
COST_SCRIPTS = ["00_account/03_resource_monitors.sql", "00_account/06_budget.sql", "00_account/07_alert_email.sql"]
BUDGET_CREDITS = 50          # account budget, credits per month (all services)
CREDIT_PRICE_USD = 3.0       # approximate Enterprise price per credit; check Snowsight > Admin > Cost management
DATABASE_SCRIPTS = ["01_database/01_databases_and_schemas.sql"]
LANDING_SCRIPTS = [
    "02_landing/01_file_formats.sql",
    "02_landing/02_stages.sql",
    "03_raw/01_raw_tables.sql",
    "03_raw/02_streams.sql",
    "03_raw/03_pipes.sql",
    "03_raw/04_grants.sql",
]
CONFIG_SCRIPTS = [
    "04_config/01_config_tables.sql",
    "04_config/02_config_data.sql",
]
SILVER_SCRIPTS = ["06_silver/01_silver_tables.sql"]
GOLD_SCRIPTS = ["07_gold/01_gold_access.sql", "07_gold/02_governance.sql"]
FRAMEWORK_SCRIPTS = [
    "05_framework/01_audit_quarantine_tables.sql",
    "05_framework/02_sp_run_feed.sql",
    "05_framework/03_sp_run_all.sql",
    "05_framework/04_sp_file_ops.sql",
    "05_framework/05_sp_gold_alerts.sql",
    "05_framework/06_tasks.sql",
]
# RAW table per (vendor, feed) - the same names as snowflake/03_raw
RAW_TABLES = {(v, f): f"{v}_{f.upper()}" for v in ["SWIFTRIDE", "MEDMOVE", "CAREWHEELS", "TRANSITPLUS"]
              for f in ["trips", "invoices", "complaints"]}
RAW_TABLES[("ALL", "fleet")] = "REFERENCE_FLEET"
OUTPUT_KEYS = ["LandingBucketName", "IcebergBucketName", "LandingRoleArn", "IcebergRoleArn", "Region"]

DRY_RUN = False


# --------------------------------------------------------------------------- helpers
def say(msg=""):
    print(msg, flush=True)


def find_exe(name):
    """Prefer the tool inside the project's virtual environment, then PATH."""
    found = shutil.which(name, path=str(Path(sys.executable).parent)) or shutil.which(name)
    if found:
        return found
    if DRY_RUN:
        return name
    sys.exit(f"ERROR: '{name}' was not found. Install it first (docs/RIDELAKE_GUIDE.md, section 3).")


def run(cmd, capture=False, check=True):
    cmd = [str(c) for c in cmd]
    shown = " ".join(f'"{c}"' if " " in c else c for c in cmd)
    say(f"$ {shown}")
    if DRY_RUN:
        return ""
    result = subprocess.run(cmd, text=True, capture_output=capture)
    if check and result.returncode != 0:
        if capture:
            sys.stderr.write((result.stdout or "") + (result.stderr or ""))
        sys.exit(f"ERROR: command failed with exit code {result.returncode}")
    return result.stdout if capture else ""


LOCAL_SETTINGS = {"AwsRegion"}      # keys in parameters.yaml that are not CloudFormation parameters


def aws_region():
    """Region for every AWS call: AwsRegion in parameters.yaml, else the AWS CLI default."""
    region = read_params(quiet=True).get("AwsRegion", "")
    if region or DRY_RUN:
        return region or "<AwsRegion>"
    out = subprocess.run([find_exe("aws"), "configure", "get", "region"], text=True, capture_output=True)
    return out.stdout.strip()


def aws(*args, **kw):
    region = aws_region()
    return run([find_exe("aws"), *args, *(["--region", region] if region else [])], **kw)


def snow(*args, **kw):
    return run([find_exe("snow"), *args, "--connection", SNOW_CONNECTION], **kw)


# --------------------------------------------------------------------------- parameters.yaml
PARAM_LINE = re.compile(r'^(\s*)([A-Za-z0-9]+):\s*"?([^"#]*?)"?\s*(#.*)?$')


def read_params(quiet=False):
    if not PARAMS.exists():
        shutil.copy(PARAMS_EXAMPLE, PARAMS)
        if not quiet:
            say(f"Created {PARAMS.relative_to(ROOT)} from the example file.")
    values = {}
    for line in PARAMS.read_text(encoding="utf-8").splitlines():
        m = PARAM_LINE.match(line)
        if m and not line.lstrip().startswith("#"):
            values[m.group(2)] = m.group(3).strip()
    return values


def write_params(updates):
    read_params()
    lines = PARAMS.read_text(encoding="utf-8").splitlines()
    for i, line in enumerate(lines):
        m = PARAM_LINE.match(line)
        if m and not line.lstrip().startswith("#") and m.group(2) in updates:
            comment = f"  {m.group(4)}" if m.group(4) else ""
            lines[i] = f'{m.group(1)}{m.group(2)}: "{updates[m.group(2)]}"{comment}'
    PARAMS.write_text("\n".join(lines) + "\n", encoding="utf-8")
    say(f"Updated {PARAMS.relative_to(ROOT)}: {', '.join(updates)}")


# --------------------------------------------------------------------------- generate
def cmd_generate(_):
    run([sys.executable, GENERATOR])


# --------------------------------------------------------------------------- aws
def stack_outputs():
    if DRY_RUN:
        return {k: f"<{k}>" for k in OUTPUT_KEYS}
    out = aws("cloudformation", "describe-stacks", "--stack-name", STACK,
              "--query", "Stacks[0].Outputs", "--output", "json", capture=True)
    return {o["OutputKey"]: o["OutputValue"] for o in json.loads(out or "[]")}


def cmd_aws_deploy(_):
    params = {k: v for k, v in read_params().items() if k not in LOCAL_SETTINGS}
    region = aws_region()
    if not region:
        sys.exit("ERROR: no AWS region. Set AwsRegion in infra/aws/parameters.yaml (same region as Snowflake).")
    say(f"AWS region: {region}  |  stack: {STACK}")
    aws("cloudformation", "deploy",
        "--template-file", TEMPLATE,
        "--stack-name", STACK,
        "--capabilities", "CAPABILITY_NAMED_IAM",
        "--no-fail-on-empty-changeset",
        "--tags", "project=ridelake",
        "--parameter-overrides", *[f"{k}={v}" for k, v in params.items()])
    cmd_aws_status(None)


def cmd_aws_status(_):
    outputs = stack_outputs()
    say("")
    for k, v in outputs.items():
        say(f"  {k:<22} {v}")


def cmd_aws_upload(args):
    matches = sorted(BATCH_DIR.glob(f"batch_{args.batch:02d}_*"))
    if not matches:
        sys.exit(f"ERROR: no batch {args.batch} in {BATCH_DIR.relative_to(ROOT)}. Run: python ridelake.py generate")
    src = matches[0] / args.step
    if not src.is_dir():
        sys.exit(f"ERROR: {matches[0].name} has no '{args.step}' folder.")
    bucket = os.environ.get("LANDING_BUCKET") or stack_outputs()["LandingBucketName"]
    count = sum(1 for f in src.rglob("*") if f.is_file())
    prefix = LANDING_PREFIX["RIDELAKE_PROD"] if args.env == "prod" else ""
    say(f"Uploading {matches[0].name}/{args.step} ({count} files) -> s3://{bucket}/{prefix}  [{args.env.upper()}]")
    aws("s3", "cp", src, f"s3://{bucket}/{prefix}", "--recursive", "--only-show-errors")
    say(f"Done. Expected row counts: sample-data/batches/{matches[0].name}/manifest.csv")
    say("Snowpipe loads the files into RAW in about a minute (once the pipes exist).")


# --------------------------------------------------------------------------- snowflake
def query_json(sql):
    out = snow("sql", "--query", sql, "--format", "json", capture=True)
    if DRY_RUN:
        return []
    data = json.loads(out)
    while data and isinstance(data[0], list):      # several statements -> list of result sets
        data = data[-1]
    return data


def describe_value(rows, prop):
    for r in rows:
        r = {k.lower(): v for k, v in r.items()}
        if str(r.get("property", "")).upper() == prop:
            return r.get("property_value", r.get("value"))      # DESC INTEGRATION / DESC USER
    return None


def cmd_sf_keygen(args):
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import rsa

    key_dir = Path.home() / ".snowflake" / "keys"
    private_path = key_dir / f"{args.name}.p8"
    if private_path.exists() and not args.force:
        sys.exit(f"ERROR: {private_path} already exists. Use --force to replace it.")
    key_dir.mkdir(parents=True, exist_ok=True)
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    private_path.write_bytes(key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                               serialization.NoEncryption()))
    public_pem = key.public_key().public_bytes(serialization.Encoding.PEM,
                                               serialization.PublicFormat.SubjectPublicKeyInfo).decode()
    (key_dir / f"{args.name}.pub").write_text(public_pem, encoding="utf-8")
    body = "".join(l for l in public_pem.splitlines() if "-----" not in l)
    say(f"Private key: {private_path}   (outside the repository - never commit it)")
    user, account = args.user or "YOUR_USER", args.account or "ORGNAME-ACCOUNTNAME"
    say("\n1) In Snowsight (+ Create > SQL Worksheet, role ACCOUNTADMIN), run:\n")
    say(f"   ALTER USER {user} SET RSA_PUBLIC_KEY='{body}';")
    say("\n2) In this terminal, save the CLI connection:\n")
    say(f'   snow connection add --connection-name {SNOW_CONNECTION} --account {account} --user {user} '
        f'--authenticator SNOWFLAKE_JWT --private-key "{private_path.as_posix()}" '
        '--role ACCOUNTADMIN --warehouse COMPUTE_WH --no-interactive')
    if not (args.user and args.account):
        say("\n   Tip: run keygen with --account ORGNAME-ACCOUNTNAME --user YOUR_USER to get these filled in.")
    say("\n3) Test it:  python ridelake.py snowflake check")


def cmd_sf_check(_):
    snow("connection", "test")
    rows = query_json("SELECT CURRENT_ACCOUNT() AS ACCOUNT, CURRENT_REGION() AS REGION, "
                      "CURRENT_USER() AS USER_NAME, CURRENT_ROLE() AS ROLE_NAME")
    if rows:
        r = rows[0]
        say("")
        for k, v in r.items():
            say(f"  {k:<10} {v}")
        region = str(r.get("REGION", "")).upper()                 # e.g. AWS_US_EAST_1
        project_region = aws_region()
        expected = "AWS_" + project_region.upper().replace("-", "_") if project_region else ""
        if expected and region and not region.endswith(expected):
            say(f"\nWARNING: Snowflake region {region} does not match AwsRegion {project_region}. "
                "Set AwsRegion in infra/aws/parameters.yaml to the Snowflake region "
                "(Snowpipe events and Iceberg need the same region).")
        elif expected:
            say(f"\nOK: Snowflake and AWS are both in {project_region}.")


def cost_variables(budget_credits=BUDGET_CREDITS):
    """Your user name and its email, read from Snowflake, so neither is stored in the repository."""
    if DRY_RUN:
        return {"notify_user": "YOUR_USER", "notify_email": "you@example.com", "budget_credits": budget_credits}
    user = query_json("SELECT CURRENT_USER() AS U")[0]["U"]
    email = describe_value(query_json(f'DESC USER "{user}"'), "EMAIL")
    if not email or email == "null":
        sys.exit(f"ERROR: user {user} has no email. Add and verify one in Snowsight > your name > Settings > Profile.")
    return {"notify_user": f'"{user}"', "notify_email": email, "budget_credits": budget_credits}


def cmd_sf_setup(_):
    o = stack_outputs()
    variables = {"landing_bucket": o["LandingBucketName"], "landing_role_arn": o["LandingRoleArn"],
                 "iceberg_bucket": o["IcebergBucketName"], "iceberg_role_arn": o["IcebergRoleArn"],
                 **cost_variables()}
    var_args = [a for k, v in variables.items() for a in ("-D", f"{k}={v}")]
    for script in ACCOUNT_SCRIPTS:
        say(f"\n=== {script}")
        snow("sql", "--filename", SF_DIR / script, *var_args)
    for db in DATABASES:
        for script in DATABASE_SCRIPTS:
            say(f"\n=== {script}  ({db})")
            snow("sql", "--filename", SF_DIR / script, "-D", f"db={db}")
    say("\nSnowflake account setup done. Next (phase 2 of the AWS trust):")
    say("  python ridelake.py snowflake trust-values --write")
    say("  python ridelake.py aws deploy")
    say("  python ridelake.py snowflake verify")


def cmd_sf_cost_alerts(args):
    variables = cost_variables(args.budget)
    var_args = [a for k, v in variables.items() for a in ("-D", f"{k}={v}")]
    for script in COST_SCRIPTS:
        say(f"\n=== {script}")
        snow("sql", "--filename", SF_DIR / script, *var_args)
    say(f"\nOnly the account budget sends email (to {variables['notify_user']}); the warehouse monitors just suspend at 100 %:")
    say("  warehouses  RM_RIDELAKE 40 / RM_RIDELAKE_ADHOC 10 credits: no email, suspend at 100 %")
    say(f"  account     budget {args.budget} credits/month (all services): email when the projection passes it")


def cmd_sf_cost(args):
    month = "DATE_TRUNC('month', CURRENT_DATE())"
    say("\n=== Warehouse resource monitors (live)")
    for r in query_json("SHOW RESOURCE MONITORS LIKE 'RM_RIDELAKE%'"):
        used, quota = float(r["used_credits"] or 0), float(r["credit_quota"] or 0)
        pct = used / quota * 100 if quota else 0
        say(f"  {r['name']:<20} {used:7.2f} of {quota:5.0f} credits  ({pct:4.1f} %)")
    say("\n=== This month by service (ACCOUNT_USAGE, up to 3 hours behind)")
    rows = query_json(
        "SELECT SERVICE_TYPE, NAME, ROUND(SUM(CREDITS_USED), 4) AS CREDITS "
        "FROM SNOWFLAKE.ACCOUNT_USAGE.METERING_HISTORY "
        f"WHERE START_TIME >= {month} GROUP BY 1, 2 HAVING CREDITS > 0 ORDER BY 3 DESC")
    total = 0.0
    for r in rows:
        c = float(r["CREDITS"] or 0)
        total += c
        say(f"  {r['SERVICE_TYPE']:<24} {str(r['NAME'])[:34]:<34} {c:9.4f}")
    say(f"  {'TOTAL':<59} {total:9.4f} credits  ~ ${total * args.price:,.2f}")
    say(f"\nAccount budget: {args.budget_ref} credits/month  ->  used {total / args.budget_ref * 100:.1f} %"
        if args.budget_ref else "")
    say(f"(price assumed ${args.price}/credit - exact figures: Snowsight > Admin > Cost management)")
    if args.aws:
        say("\n=== AWS this month (Cost Explorer; each call costs $0.01)")
        import datetime as dt
        today = dt.date.today()
        start, end = today.replace(day=1).isoformat(), (today + dt.timedelta(days=1)).isoformat()
        aws("ce", "get-cost-and-usage", "--time-period", f"Start={start},End={end}",
            "--granularity", "MONTHLY", "--metrics", "UnblendedCost", "--group-by", "Type=DIMENSION,Key=SERVICE",
            "--query", "ResultsByTime[0].Groups[].[Keys[0],Metrics.UnblendedCost.Amount]", "--output", "table")


def cmd_sf_trust_values(args):
    integ = query_json("DESC INTEGRATION RIDELAKE_S3_INT")
    vol = query_json("DESC EXTERNAL VOLUME RIDELAKE_ICEBERG_VOL")
    location = json.loads(describe_value(vol, "STORAGE_LOCATION_1") or "{}")
    values = {
        "SnowflakeIamUserArn": describe_value(integ, "STORAGE_AWS_IAM_USER_ARN") or "<from DESC INTEGRATION>",
        "LandingExternalId": describe_value(integ, "STORAGE_AWS_EXTERNAL_ID") or "<from DESC INTEGRATION>",
        "IcebergExternalId": location.get("STORAGE_AWS_EXTERNAL_ID") or "<from DESC EXTERNAL VOLUME>",
    }
    volume_user = location.get("STORAGE_AWS_IAM_USER_ARN")
    if volume_user and volume_user != values["SnowflakeIamUserArn"]:
        say(f"WARNING: the external volume uses a different IAM user ({volume_user}). "
            "The template trusts one ARN; ask for help before continuing.")
    say("")
    for k, v in values.items():
        say(f"  {k:<20} {v}")
    if args.write and not DRY_RUN:
        write_params(values)
        say("Next: python ridelake.py aws deploy   (switches the IAM trust from your account to Snowflake)")
    elif not args.write:
        say("\nAdd --write to save these values to infra/aws/parameters.yaml.")


def cmd_sf_verify(_):
    o = stack_outputs()
    say("\n=== Iceberg bucket (external volume)")
    snow("sql", "--query", "SELECT SYSTEM$VERIFY_EXTERNAL_VOLUME('RIDELAKE_ICEBERG_VOL') AS RESULT")
    say("\n=== Landing bucket (storage integration) - an empty listing is fine, an error is not")
    snow("sql", "--query",
         "USE ROLE RL_RIDELAKE_ADMIN; USE SCHEMA RIDELAKE_DEV.LANDING; "
         f"CREATE OR REPLACE TEMPORARY STAGE STG_VERIFY_LANDING URL = 's3://{o['LandingBucketName']}/' "
         "STORAGE_INTEGRATION = RIDELAKE_S3_INT; LIST @STG_VERIFY_LANDING;")


def cmd_sf_config(args):
    for script in CONFIG_SCRIPTS:
        say(f"\n=== {script}  ({args.db})")
        snow("sql", "--filename", SF_DIR / script, "-D", f"db={args.db}")
    say("\nConfig deployed. Inspect it in Snowsight: " + args.db + ".CONFIG.CFG_*")


def cmd_sf_silver(args):
    for script in SILVER_SCRIPTS:
        say(f"\n=== {script}  ({args.db})")
        snow("sql", "--filename", SF_DIR / script, "-D", f"db={args.db}")
    say(f"\nSILVER Iceberg tables ready in {args.db}.SILVER; their files are in the Iceberg bucket "
        f"under {args.db}/silver/.")


def cmd_sf_framework(args):
    for script in FRAMEWORK_SCRIPTS:
        say(f"\n=== {script}  ({args.db})")
        snow("sql", "--filename", SF_DIR / script, "-D", f"db={args.db}")
    say(f"\nFramework deployed: {args.db}.FRAMEWORK.SP_RUN_FEED / SP_RUN_ALL. Run it with:")
    say("  python ridelake.py snowflake run                 (all feeds)")
    say("  python ridelake.py snowflake run --feed SWIFTRIDE_TRIPS")
    say("File tools: snowflake check-files --date 2026-12-04  |  snowflake reload-file <s3 key>")


def cmd_sf_run(args):
    call = (f"CALL {args.db}.FRAMEWORK.SP_RUN_FEED('{args.feed}')" if args.feed
            else f"CALL {args.db}.FRAMEWORK.SP_RUN_ALL()")
    rows = query_json(call)
    if DRY_RUN or not rows:
        return
    value = json.loads(next(iter(rows[0].values())))
    results = value if isinstance(value, list) else [value]
    cols = ["read", "rejected", "warned", "duplicates", "inserted", "updated"]
    say(f"\n{'feed':<24} {'status':<22}" + "".join(f"{c:>11}" for c in cols) + "  files (bad)")
    for r in results:
        if r.get("status") == "FAILED":
            say(f"{r['feed']:<24} FAILED at step {r.get('step')}: {r.get('error')}")
            continue
        nums = "".join(f"{r.get(c, ''):>11}" for c in cols)
        files = f"  {r['files']} ({r.get('files_failed_check', '?')})" if "files" in r else ""
        if r.get("files_schema_drift"):
            files += f"  drift: {r['files_schema_drift']}"
        say(f"{r['feed']:<24} {r['status']:<22}{nums}{files}")
    say(f"\nDetails: {args.db}.AUDIT.FRAMEWORK_RUN, {args.db}.AUDIT.FILE_CHECK, {args.db}.QUARANTINE.REJECTED_ROW")


def cmd_sf_tasks(args):
    """Switch the task graph on / off, run it once now, and show its state and last runs."""
    root = f"{args.db}.FRAMEWORK.TSK_ROOT"
    admin = "USE ROLE RL_RIDELAKE_ADMIN; "
    if args.on:
        query_json(admin + f"SELECT SYSTEM$TASK_DEPENDENTS_ENABLE('{root}')")
        say("Task graph ON: it checks the RAW streams every 5 minutes.")
    elif args.off:
        query_json(admin + f"ALTER TASK {root} SUSPEND")
        say("Task graph OFF: nothing runs until you switch it on again.")
    elif args.now:
        query_json(admin + f"EXECUTE TASK {root}")
        say("Started one run now (the root still skips if no RAW stream has new rows). "
            "Check again in a minute: python ridelake.py snowflake tasks")
    if DRY_RUN:
        return
    tasks = query_json(admin + f"SHOW TASKS IN SCHEMA {args.db}.FRAMEWORK")
    say("\n" + f"{'task':<16} {'state':<10} {'schedule':<10} runs after")
    order = lambda t: (t["name"] != "TSK_ROOT", t["name"] == "TSK_FINALIZE", t["name"] == "TSK_GOLD_TEST",
                       t["name"] == "TSK_GOLD", t["name"])
    for t in sorted(tasks, key=order):
        if t["name"] == "TSK_ROOT":
            after = "- (the alarm clock)"
        elif t["name"] == "TSK_FINALIZE":
            after = "all others (finalizer: arrival check + problem log)"
        elif t["name"] == "TSK_GOLD":
            after = "TSK_TRIP + TSK_INVOICE + TSK_COMPLAINT + TSK_FLEET"
        elif t["name"] == "TSK_GOLD_TEST":
            after = "TSK_GOLD (runs the dbt tests inside Snowflake)"
        else:
            after = "TSK_ROOT"
        say(f"{t['name']:<16} {t['state']:<10} {t.get('schedule') or '':<10} {after}")
    hist = query_json(admin + f"SELECT NAME, STATE, SCHEDULED_TIME, COMPLETED_TIME, ERROR_MESSAGE "
                              f"FROM TABLE({args.db}.INFORMATION_SCHEMA.TASK_HISTORY(RESULT_LIMIT => 100)) "
                              f"WHERE DATABASE_NAME = '{args.db}' ORDER BY SCHEDULED_TIME DESC LIMIT 12")
    say("\n" + f"Last runs ({len(hist)}):")
    for h in hist:
        err = f"  {h['ERROR_MESSAGE'][:80]}" if h.get("ERROR_MESSAGE") else ""
        say(f"  {str(h['SCHEDULED_TIME'])[:19]}  {h['NAME']:<14} {h['STATE']:<10}{err}")


def cmd_sf_gold(args):
    for script in GOLD_SCRIPTS:
        say(f"\n=== {script}  ({args.db})")
        snow("sql", "--filename", SF_DIR / script, "-D", f"db={args.db}")
    say("\nGOLD access + PII tags ready (role RL_DBT). Build the star schema with:")
    say("  python ridelake.py dbt build")


def cmd_sf_alerts(args):
    """Alert emails of the task graph: set the recipient (your verified email) and show the last alerts."""
    if args.setup:
        variables = cost_variables()
        say("\n=== 00_account/07_alert_email.sql")
        snow("sql", "--filename", SF_DIR / "00_account/07_alert_email.sql", "-D", f"notify_email={variables['notify_email']}")
        say(f"Alert emails go to the verified email of Snowflake user {variables['notify_user']}.")
    if DRY_RUN:
        return
    rows = query_json(f"USE ROLE RL_RIDELAKE_ADMIN; SELECT ALERT_TS, PROBLEM_COUNT, EMAILED, EMAIL_ERROR, MESSAGE "
                      f"FROM {args.db}.OPS.ALERT_LOG ORDER BY ALERT_TS DESC LIMIT 5")
    say(f"\nLast alerts in {args.db}.OPS.ALERT_LOG ({len(rows)}):")
    for r in rows:
        mail = "emailed" if r["EMAILED"] else f"NOT emailed: {r['EMAIL_ERROR']}"
        say(f"\n  {str(r['ALERT_TS'])[:19]} UTC  {r['PROBLEM_COUNT']} problem(s), {mail}")
        for line in str(r["MESSAGE"]).splitlines()[2:12]:
            say(f"    {line}")


def cmd_sf_app(args):
    """Deploy / update the Streamlit dashboard (Streamlit in Snowflake)."""
    script = SF_DIR / "08_apps/01_streamlit.sql"
    say(f"\n=== {script.relative_to(ROOT)}: stage  ({args.db})")
    snow("sql", "--filename", script, "-D", f"db={args.db}", "-D", "part=stage")
    say("\n=== upload apps/streamlit/streamlit_app.py")
    snow("stage", "copy", ROOT / "apps" / "streamlit" / "streamlit_app.py", f"@{args.db}.APPS.STG_STREAMLIT",
         "--overwrite", "--role", "RL_RIDELAKE_ADMIN")
    say(f"\n=== {script.relative_to(ROOT)}: app  ({args.db})")
    snow("sql", "--filename", script, "-D", f"db={args.db}", "-D", "part=app")
    say(f"\nDashboard ready: Snowsight > Projects > Streamlit > RIDELAKE_DASHBOARD ({args.db}.APPS)")


def cmd_sf_gold_tests(args):
    """Put the dbt project inside Snowflake, so the task graph can run its tests after every GOLD refresh."""
    NATIVE_PROFILE = (
        "ridelake:\n  target: native\n  outputs:\n    native:\n      type: snowflake\n"
        "      account: not_used          # Snowflake's built-in dbt uses the session; these two are only required keys\n"
        "      user: not_used\n      role: RL_RIDELAKE_ADMIN\n      warehouse: WH_RIDELAKE_DBT\n"
        f"      database: {args.db}\n      schema: GOLD\n      threads: 4\n")
    with tempfile.TemporaryDirectory() as tmp:
        copy = Path(tmp) / "dbt"
        copy.mkdir()
        for name in ("models", "macros", "tests"):
            shutil.copytree(ROOT / "dbt" / name, copy / name)
        shutil.copy(ROOT / "dbt" / "dbt_project.yml", copy / "dbt_project.yml")
        # Snowflake's built-in dbt is an older dbt version: it does not know "arguments:" under a test.
        for yml in (copy / "models").rglob("*.yml"):
            text = yml.read_text(encoding="utf-8")
            text = re.sub(r"(\w+):\n[ ]+arguments: (\{.*\})", r"\1: \2", text)        # relationships
            text = re.sub(r"\n[ ]+arguments:\n([ ]+values:)", r"\n\1", text)           # accepted_values
            yml.write_text(text, encoding="utf-8")
        (copy / "profiles.yml").write_text(NATIVE_PROFILE, encoding="utf-8")
        say(f"\n=== deploy the dbt project into {args.db}.FRAMEWORK.RIDELAKE_DBT")
        snow("dbt", "deploy", "ridelake_dbt", "--source", copy, "--database", args.db, "--schema", "FRAMEWORK",
             "--role", "RL_RIDELAKE_ADMIN", "--force")
    say("\n=== run the tests once, inside Snowflake")
    rows = query_json(f"USE ROLE RL_RIDELAKE_ADMIN; USE WAREHOUSE WH_RIDELAKE_DBT; "
                      f"EXECUTE DBT PROJECT {args.db}.FRAMEWORK.RIDELAKE_DBT ARGS = 'test'")
    if not DRY_RUN and rows:
        out = str(next((v for k, v in rows[0].items() if k.upper() == "STDOUT"), ""))
        done = re.findall(r"Done\. PASS=\d+.*|Completed successfully", out)
        say("  " + (done[-1] if done else "finished"))
    say(f"\nThe task TSK_GOLD_TEST now runs these tests after every GOLD refresh (python ridelake.py snowflake tasks).")
    say("A failing test makes the task fail and shows up in the problem log (python ridelake.py snowflake alerts).")


def snow_connection_settings():
    """Account, user and key file of the Snowflake CLI connection (~/.snowflake/config.toml)."""
    import tomllib
    for path in [Path.home() / ".snowflake" / "config.toml", Path.home() / ".snowflake" / "connections.toml"]:
        if path.exists():
            data = tomllib.loads(path.read_text(encoding="utf-8"))
            conn = data.get("connections", data).get(SNOW_CONNECTION)
            if conn:
                return conn
    sys.exit(f"ERROR: Snowflake CLI connection '{SNOW_CONNECTION}' not found. See docs/RIDELAKE_GUIDE.md section 5.")


def cmd_dbt(args):
    """Run dbt in dbt/ with the same account, user and key pair as the Snowflake CLI."""
    conn = snow_connection_settings()
    key = conn.get("private_key_file") or conn.get("private_key_path")
    if not key:
        sys.exit("ERROR: the connection has no private_key_file; dbt here uses key-pair authentication.")
    env = dict(os.environ, RIDELAKE_SF_ACCOUNT=conn["account"], RIDELAKE_SF_USER=conn["user"],
               RIDELAKE_SF_PRIVATE_KEY_PATH=str(Path(key).expanduser()))
    dbt_dir = ROOT / "dbt"
    cmd = [find_exe("dbt"), *(args.dbt_args or ["build"]), "--project-dir", dbt_dir, "--profiles-dir", dbt_dir]
    say("$ dbt " + " ".join(str(c) for c in cmd[1:]))
    if DRY_RUN:
        return
    result = subprocess.run([str(c) for c in cmd], env=env, cwd=dbt_dir)
    if result.returncode != 0:
        sys.exit(f"ERROR: dbt failed with exit code {result.returncode}")


def cmd_sf_check_files(args):
    """Expected files of one delivery day vs what Snowpipe loaded (AUDIT.FILE_ARRIVAL)."""
    rows = query_json(f"CALL {args.db}.FRAMEWORK.SP_CHECK_FILE_ARRIVAL('{args.date}')")
    if DRY_RUN or not rows:
        return
    r = json.loads(next(iter(rows[0].values())))
    say(f"\nFiles for {args.date}: expected {r['expected']}, received {r['received']}, late {r['late']}, "
        f"missing {r['missing']}, empty {r['empty']}, load failed {r['load_failed']}")
    for prob in r.get("problems") or []:
        err = f"  ({prob['error']})" if prob.get("error") else ""
        say(f"  {prob['status']:<12} {prob['feed']:<24} {prob['market']}{err}")
    say(f"\nDetails: SELECT * FROM {args.db}.AUDIT.FILE_ARRIVAL WHERE FILE_DATE = '{args.date}';")


def cmd_sf_reload_file(args):
    """Forced reload of a resent file that Snowpipe skipped (same name)."""
    key = args.key.strip().lstrip("/")
    if key.startswith("s3://"):
        key = key.split("/", 3)[3]                     # drop s3://<bucket>/
    rows = query_json(f"CALL {args.db}.FRAMEWORK.SP_RELOAD_FILE('{key}')")
    if DRY_RUN or not rows:
        return
    r = json.loads(next(iter(rows[0].values())))
    say(f"\n{r.get('status')}: {r.get('rows_loaded')} rows into RAW.{r.get('raw_table')}"
        + (f"  error: {r['first_error']}" if r.get("first_error") else ""))
    say("Next: python ridelake.py snowflake run   (SILVER gets the corrected rows)")


def cmd_sf_landing(args):
    o = stack_outputs()
    for script in LANDING_SCRIPTS:
        say(f"\n=== {script}  ({args.db})")
        snow("sql", "--filename", SF_DIR / script,
             "-D", f"db={args.db}", "-D", f"landing_bucket={o['LandingBucketName']}",
             "-D", f"landing_prefix={LANDING_PREFIX[args.db]}")
    pipes = query_json(f"SHOW PIPES IN SCHEMA {args.db}.LANDING")
    channels = {str(v) for r in pipes for k, v in r.items() if k.lower() == "notification_channel" and v}
    say(f"\n{len(pipes)} pipes in {args.db}.LANDING")
    if DRY_RUN:
        return
    if len(channels) != 1:
        sys.exit(f"ERROR: expected one SQS notification channel, found {channels or 'none'}.")
    write_params({"SnowpipeSqsArn": channels.pop()})
    say("Next (phase 3: S3 events -> Snowpipe):")
    say("  python ridelake.py aws deploy")
    say("  python ridelake.py aws upload 1")
    say("  python ridelake.py snowflake load-status --batch 1     (about 1 minute after the upload)")


def cmd_sf_load_status(args):
    import csv
    db = args.db
    with (ROOT / "sample-data" / "manifest.csv").open(encoding="utf-8") as f:
        manifest = [m for m in csv.DictReader(f) if not args.batch or m["batch"] == str(args.batch)]
    tables = sorted({RAW_TABLES[(m["vendor"], m["feed"])] for m in manifest})
    sql = " UNION ALL ".join(
        f"SELECT '{t}' AS RAW_TABLE, FILE_NAME, STATUS, ROW_COUNT, FIRST_ERROR_MESSAGE, LAST_LOAD_TIME "
        f"FROM TABLE({db}.INFORMATION_SCHEMA.COPY_HISTORY(TABLE_NAME => '{db}.RAW.{t}', "
        f"START_TIME => DATEADD(day, -14, CURRENT_TIMESTAMP())))" for t in tables)
    history = {}
    for r in sorted(query_json(sql), key=lambda r: str(r.get("LAST_LOAD_TIME"))):
        history[str(r["FILE_NAME"]).rsplit("/", 1)[-1]] = r          # latest load per file name
    if DRY_RUN:
        return
    ok = issues = waiting = 0
    say(f"\n{'batch':<6}{'step':<8}{'file':<44}{'expected':>9}{'loaded':>8}  status")
    for m in manifest:
        name = m["s3_key"].rsplit("/", 1)[-1]
        expected = int(m["data_rows"]) + (1 if m["vendor"] == "TRANSITPLUS" else 0)   # + trailer row
        h = history.get(name)
        if h is None:
            status, loaded = ("empty file - nothing to load" if expected == 0 else "not loaded yet"), "-"
            waiting += expected > 0
        else:
            loaded = h.get("ROW_COUNT")
            status = str(h.get("STATUS"))
            if h.get("FIRST_ERROR_MESSAGE"):
                status += f" | {str(h['FIRST_ERROR_MESSAGE'])[:60]}"
            if str(h.get("STATUS")).upper() == "LOADED" and int(loaded or 0) == expected:
                ok += 1
            else:
                issues += 1
        say(f"{m['batch']:<6}{m['upload_step']:<8}{name:<44}{expected:>9}{str(loaded):>8}  {status}")
    say(f"\nfiles: {len(manifest)}  |  loaded as expected: {ok}  |  different / failed: {issues}  "
        f"|  not loaded yet: {waiting}")
    say("expected = data rows from the manifest (+1 TRAILER row for TransitPlus)")


# --------------------------------------------------------------------------- CLI
def main():
    global DRY_RUN
    p = argparse.ArgumentParser(prog="ridelake.py", description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--dry-run", action="store_true", help="print the commands without running them")
    groups = p.add_subparsers(dest="group", required=True)

    g = groups.add_parser("generate", help="write the 4 test batches of vendor files")
    g.set_defaults(func=cmd_generate)

    a = groups.add_parser("aws", help="AWS stack and uploads").add_subparsers(dest="cmd", required=True)
    a.add_parser("deploy", help="create / update the CloudFormation stack").set_defaults(func=cmd_aws_deploy)
    a.add_parser("status", help="show the stack outputs").set_defaults(func=cmd_aws_status)
    up = a.add_parser("upload", help="upload one test batch to the landing bucket")
    up.add_argument("batch", type=int, choices=[1, 2, 3, 4])
    up.add_argument("--env", choices=["dev", "prod"], default="dev",
                    help="dev = bucket top level (default); prod = folder prod/ (loaded by the RIDELAKE_PROD pipes)")
    up.add_argument("--step", default="files", help=argparse.SUPPRESS)   # batch sub-folder (only files/ today)
    up.set_defaults(func=cmd_aws_upload)

    s = groups.add_parser("snowflake", help="Snowflake setup through the Snowflake CLI").add_subparsers(
        dest="cmd", required=True)
    kg = s.add_parser("keygen", help="create an RSA key pair for key-pair authentication")
    kg.add_argument("--name", default="ridelake_admin")
    kg.add_argument("--force", action="store_true")
    kg.add_argument("--account", help="account identifier ORGNAME-ACCOUNTNAME (Snowsight > Account > View account details)")
    kg.add_argument("--user", help="your Snowflake login name")
    kg.set_defaults(func=cmd_sf_keygen)
    s.add_parser("check", help="test the connection and compare regions").set_defaults(func=cmd_sf_check)
    s.add_parser("setup", help="run the account and database scripts in order").set_defaults(func=cmd_sf_setup)
    ca = s.add_parser("cost-alerts", help="email alerts: resource monitors + account budget")
    ca.add_argument("--budget", type=int, default=BUDGET_CREDITS, help="account budget in credits per month")
    ca.set_defaults(func=cmd_sf_cost_alerts)
    co = s.add_parser("cost", help="credits used this month vs the limits")
    co.add_argument("--price", type=float, default=CREDIT_PRICE_USD, help="USD per credit for the estimate")
    co.add_argument("--budget-ref", type=int, default=BUDGET_CREDITS, help=argparse.SUPPRESS)
    co.add_argument("--aws", action="store_true", help="also show this month's AWS cost (Cost Explorer, $0.01/call)")
    co.set_defaults(func=cmd_sf_cost)
    tv = s.add_parser("trust-values", help="read Snowflake's IAM user ARN and external IDs")
    tv.add_argument("--write", action="store_true", help="save them to infra/aws/parameters.yaml")
    tv.set_defaults(func=cmd_sf_trust_values)
    s.add_parser("verify", help="check that Snowflake can reach both buckets").set_defaults(func=cmd_sf_verify)
    ld = s.add_parser("landing", help="file formats, stages, RAW tables, streams, pipes; saves the SQS ARN")
    ld.add_argument("--db", default="RIDELAKE_DEV", choices=DATABASES)
    ld.set_defaults(func=cmd_sf_landing)
    cf = s.add_parser("config", help="framework config tables (vendors, feeds, column map, codes, DQ rules)")
    cf.add_argument("--db", default="RIDELAKE_DEV", choices=DATABASES)
    cf.set_defaults(func=cmd_sf_config)
    sv = s.add_parser("silver", help="SILVER Apache Iceberg tables (TRIP, INVOICE, COMPLAINT, VENDOR_FLEET)")
    sv.add_argument("--db", default="RIDELAKE_DEV", choices=DATABASES)
    sv.set_defaults(func=cmd_sf_silver)
    fw = s.add_parser("framework", help="AUDIT/QUARANTINE tables + the RAW -> SILVER procedures")
    fw.add_argument("--db", default="RIDELAKE_DEV", choices=DATABASES)
    fw.set_defaults(func=cmd_sf_framework)
    rn = s.add_parser("run", help="run the framework now: all feeds, or one with --feed")
    rn.add_argument("--feed", help="FEED_ID from CONFIG.CFG_FILE_FEED, e.g. SWIFTRIDE_TRIPS")
    rn.add_argument("--db", default="RIDELAKE_DEV", choices=DATABASES)
    rn.set_defaults(func=cmd_sf_run)
    tk = s.add_parser("tasks", help="task graph: show state and last runs; --on / --off / --now")
    g = tk.add_mutually_exclusive_group()
    g.add_argument("--on", action="store_true", help="switch the schedule on (every 5 minutes)")
    g.add_argument("--off", action="store_true", help="switch it off")
    g.add_argument("--now", action="store_true", help="run the graph once now")
    tk.add_argument("--db", default="RIDELAKE_DEV", choices=DATABASES)
    tk.set_defaults(func=cmd_sf_tasks)
    cfl = s.add_parser("check-files", help="expected files of one day: received / late / missing / empty / failed")
    cfl.add_argument("--date", required=True, help="delivery date in the S3 path, e.g. 2026-12-04")
    cfl.add_argument("--db", default="RIDELAKE_DEV", choices=DATABASES)
    cfl.set_defaults(func=cmd_sf_check_files)
    rl = s.add_parser("reload-file", help="force-load a resent file that Snowpipe skipped (same name)")
    rl.add_argument("key", help="S3 key, e.g. transitplus/trips/fl/2026-12-02/transitplus_trips_fl_20261202.csv")
    rl.add_argument("--db", default="RIDELAKE_DEV", choices=DATABASES)
    rl.set_defaults(func=cmd_sf_reload_file)
    st = s.add_parser("load-status", help="compare Snowpipe loads (COPY_HISTORY) with the batch manifest")
    st.add_argument("--batch", type=int, choices=[1, 2, 3, 4])
    st.add_argument("--db", default="RIDELAKE_DEV", choices=DATABASES)
    st.set_defaults(func=cmd_sf_load_status)
    gd = s.add_parser("gold", help="GOLD access for dbt (role RL_DBT) and its readers")
    gd.add_argument("--db", default="RIDELAKE_DEV", choices=DATABASES)
    gd.set_defaults(func=cmd_sf_gold)

    al = s.add_parser("alerts", help="problems logged by the task graph (email is off): show the last ones; --setup sets the email recipient")
    al.add_argument("--setup", action="store_true", help="send alerts to your verified Snowflake email")
    al.add_argument("--db", default="RIDELAKE_DEV", choices=DATABASES)
    al.set_defaults(func=cmd_sf_alerts)
    gt = s.add_parser("gold-tests", help="deploy the dbt project inside Snowflake; task TSK_GOLD_TEST runs its tests after each GOLD refresh")
    gt.add_argument("--db", default="RIDELAKE_DEV", choices=DATABASES)
    gt.set_defaults(func=cmd_sf_gold_tests)
    ap_ = s.add_parser("app", help="deploy / update the Streamlit dashboard (Streamlit in Snowflake)")
    ap_.add_argument("--db", default="RIDELAKE_DEV", choices=DATABASES)
    ap_.set_defaults(func=cmd_sf_app)

    d = groups.add_parser("dbt", help="run dbt for the GOLD layer, e.g.: dbt build | dbt docs generate")
    d.add_argument("dbt_args", nargs=argparse.REMAINDER, help="passed to dbt as they are")
    d.set_defaults(func=cmd_dbt)

    args = p.parse_args()
    DRY_RUN = args.dry_run
    args.func(args)


if __name__ == "__main__":
    main()
