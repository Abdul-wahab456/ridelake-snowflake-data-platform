-- FACT: one row per trip leg (the grain). A trip = 1 or 2 legs (there and back).
-- Keys point to the dimensions; the rest are numbers to add up.
-- The 0/1 flags make reports simple: SUM(is_completed) = completed legs.
select
    {{ surrogate_key(['vendor_code', 'trip_id', 'leg_no']) }}  as trip_leg_key,
    -- dimension keys (same formula as in each dimension, so they always match)
    {{ surrogate_key(['vendor_code']) }}                       as vendor_key,
    {{ surrogate_key(['market_code']) }}                       as market_key,
    {{ surrogate_key(['member_id']) }}                         as member_key,
    to_number(to_char(service_date, 'YYYYMMDD'))               as date_key,
    -- degenerate dimensions: ids and codes that need no table of their own
    vendor_code,
    market_code,
    trip_id,
    leg_no,
    mode_code,                                                 -- AMBULATORY | WHEELCHAIR | STRETCHER
    status_code,                                               -- COMPLETED | NO_SHOW | CANCELLED
    service_date,
    pickup_ts_utc,
    dropoff_ts_utc,
    -- measures
    miles,
    datediff(minute, pickup_ts_utc, dropoff_ts_utc)            as ride_minutes,
    iff(status_code = 'COMPLETED', 1, 0)                       as is_completed,
    iff(status_code = 'NO_SHOW',   1, 0)                       as is_no_show,
    iff(status_code = 'CANCELLED', 1, 0)                       as is_cancelled,
    iff(dq_warnings is not null, 1, 0)                         as has_dq_warning,
    -- lineage: which framework run and vendor file this came from
    batch_id,
    source_file_name
from {{ ref('stg_trip') }}
