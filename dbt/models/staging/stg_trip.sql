-- One row per trip leg, straight from SILVER, only the business columns + lowercase names.
-- Staging = the single place that knows the source's column names; everything else uses these.
select
    vendor_code,
    market_code,
    trip_id,
    leg_no,
    member_id,
    member_first_name,
    member_last_name,
    member_dob,
    member_phone,
    service_date,
    pickup_ts_utc,
    dropoff_ts_utc,
    mode_code,
    status_code,
    miles,
    driver_id,
    dq_warnings,
    source_file_name,
    batch_id
from {{ source('silver', 'trip') }}
