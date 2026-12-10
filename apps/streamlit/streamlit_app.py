"""RideLake dashboard - Streamlit in Snowflake.

Runs INSIDE Snowflake (no server of your own): Snowflake hosts the page and runs this file
with a ready-made session. It only READS the GOLD star schema and the pipeline log tables.
Deploy / update it with:   python ridelake.py snowflake app
Open it: Snowsight > Projects > Streamlit > RIDELAKE_DASHBOARD

Tab 1  Business          the manager view: trips, completion rate, money, complaints
Tab 2  Pipeline health   the engineer view: last runs, missing files, rejected rows, alerts
"""
import streamlit as st
from snowflake.snowpark.context import get_active_session

st.set_page_config(page_title="RideLake", layout="wide")
session = get_active_session()
DB = session.get_current_database().strip('"')     # the database the app lives in (DEV or TEST)


@st.cache_data(ttl=300)          # keep query results 5 minutes: fast page, few warehouse starts
def sql(query):
    return session.sql(query).to_pandas()


st.title(f"RideLake - vendor transport dashboard ({DB.replace('RIDELAKE_', '')})")
st.caption(f"Database {DB}. Data: GOLD star schema (dbt), refreshed by the task graph after every load.")

daily = sql(f"SELECT * FROM {DB}.GOLD.RPT_VENDOR_DAILY")
if daily.empty:
    st.warning("GOLD is empty: load a batch and run the task graph (python ridelake.py snowflake tasks --now).")
    st.stop()

# ------------------------------------------------------------------ filters (one row, above the charts)
f1, f2, f3 = st.columns([2, 2, 2])
first, last = daily["SERVICE_DATE"].min(), daily["SERVICE_DATE"].max()
dates = f1.date_input("Service dates", value=(first, last), min_value=first, max_value=last)
vendors = f2.multiselect("Vendors", sorted(daily["VENDOR_NAME"].unique()), default=sorted(daily["VENDOR_NAME"].unique()))
markets = f3.multiselect("Markets", sorted(daily["MARKET_CODE"].unique()), default=sorted(daily["MARKET_CODE"].unique()))
start, end = (dates if isinstance(dates, (list, tuple)) and len(dates) == 2 else (first, last))
d = daily[(daily["SERVICE_DATE"] >= start) & (daily["SERVICE_DATE"] <= end)
          & daily["VENDOR_NAME"].isin(vendors) & daily["MARKET_CODE"].isin(markets)]

business, health = st.tabs(["Business", "Pipeline health"])

# ------------------------------------------------------------------ BUSINESS
with business:
    legs, completed = int(d["TRIP_LEGS"].sum()), int(d["COMPLETED_LEGS"].sum())
    trips, complaints = int(d["TRIPS"].sum()), int(d["COMPLAINTS"].sum())
    k1, k2, k3, k4 = st.columns(4)
    k1.metric("Trips", f"{trips:,}")
    k2.metric("Completion rate", f"{100 * completed / legs:.1f} %" if legs else "-")
    k3.metric("Billed", f"${d['BILLED_USD'].sum():,.2f}")
    k4.metric("Complaints per 100 trips", f"{100 * complaints / trips:.1f}" if trips else "-")

    by_vendor = d.groupby("VENDOR_NAME").agg(
        TRIPS=("TRIPS", "sum"), LEGS=("TRIP_LEGS", "sum"), COMPLETED=("COMPLETED_LEGS", "sum"),
        NO_SHOW=("NO_SHOW_LEGS", "sum"), CANCELLED=("CANCELLED_LEGS", "sum"),
        MILES=("MILES", "sum"), BILLED_USD=("BILLED_USD", "sum"), COMPLAINTS=("COMPLAINTS", "sum"))
    by_vendor["COMPLETION_RATE_PCT"] = (100 * by_vendor["COMPLETED"] / by_vendor["LEGS"]).round(1)
    by_vendor["COMPLAINTS_PER_100_TRIPS"] = (100 * by_vendor["COMPLAINTS"] / by_vendor["TRIPS"]).round(1)

    c1, c2 = st.columns(2)
    c1.subheader("Completion rate % by vendor")
    c1.bar_chart(by_vendor["COMPLETION_RATE_PCT"])
    c2.subheader("Complaints per 100 trips by vendor")
    c2.bar_chart(by_vendor["COMPLAINTS_PER_100_TRIPS"])

    c3, c4 = st.columns(2)
    c3.subheader("Billed USD per service day")
    c3.bar_chart(d.groupby("SERVICE_DATE")["BILLED_USD"].sum())

    cmp = sql(f"""
        SELECT v.VENDOR_NAME, m.MARKET_CODE, c.COMPLAINT_DATE, c.COMPLAINT_CATEGORY, c.DESCRIPTION
          FROM {DB}.GOLD.FCT_COMPLAINT c
          JOIN {DB}.GOLD.DIM_VENDOR v ON v.VENDOR_KEY = c.VENDOR_KEY
          JOIN {DB}.GOLD.DIM_MARKET m ON m.MARKET_KEY = c.MARKET_KEY""")
    cmp = cmp[(cmp["COMPLAINT_DATE"] >= start) & (cmp["COMPLAINT_DATE"] <= end)
              & cmp["VENDOR_NAME"].isin(vendors) & cmp["MARKET_CODE"].isin(markets)]
    c4.subheader("Complaints by category")
    c4.bar_chart(cmp.groupby("COMPLAINT_CATEGORY").size().rename("COMPLAINTS").sort_values(ascending=False))

    st.subheader("Vendor summary")
    st.dataframe(by_vendor[["TRIPS", "LEGS", "COMPLETED", "NO_SHOW", "CANCELLED", "COMPLETION_RATE_PCT",
                            "MILES", "BILLED_USD", "COMPLAINTS", "COMPLAINTS_PER_100_TRIPS"]],
                 use_container_width=True)
    with st.expander("Complaint texts"):
        st.dataframe(cmp.sort_values("COMPLAINT_DATE", ascending=False), use_container_width=True)

# ------------------------------------------------------------------ PIPELINE HEALTH
with health:
    st.subheader("Last run of every feed")
    st.dataframe(sql(f"""
        SELECT FEED_ID, STATUS, FILES_PROCESSED, ROWS_READ, ROWS_REJECTED, ROWS_WARNED,
               ROWS_INSERTED, ROWS_UPDATED, START_TS AS STARTED_UTC, ERROR_MESSAGE
          FROM {DB}.AUDIT.FRAMEWORK_RUN
         WHERE ROWS_READ > 0 OR STATUS = 'FAILED'
        QUALIFY ROW_NUMBER() OVER (PARTITION BY FEED_ID ORDER BY START_TS DESC) = 1
         ORDER BY FEED_ID"""), use_container_width=True)

    h1, h2 = st.columns(2)
    h1.subheader("Expected files per delivery day")
    h1.dataframe(sql(f"""
        SELECT FILE_DATE, STATUS, COUNT(*) AS FILES
          FROM {DB}.AUDIT.FILE_ARRIVAL GROUP BY 1, 2 ORDER BY 1 DESC, 2"""),
                 use_container_width=True)
    h2.subheader("Rejected rows (QUARANTINE) by rule")
    h2.dataframe(sql(f"""
        SELECT RULE_ID, COUNT(DISTINCT SOURCE_FILE_NAME || ':' || SOURCE_ROW_NUM) AS ROWS_REJECTED
          FROM {DB}.QUARANTINE.REJECTED_ROW GROUP BY 1 ORDER BY 2 DESC"""),
                 use_container_width=True)

    st.subheader("Problems logged by the task graph")
    st.dataframe(sql(f"""
        SELECT ALERT_TS AS LOGGED_UTC, PROBLEM_COUNT, MESSAGE
          FROM {DB}.OPS.ALERT_LOG ORDER BY ALERT_TS DESC LIMIT 20"""),
                 use_container_width=True)

    if st.button("Refresh data now"):
        st.cache_data.clear()
        (getattr(st, "rerun", None) or st.experimental_rerun)()
