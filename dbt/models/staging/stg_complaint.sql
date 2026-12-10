-- One row per member complaint, from SILVER.
select
    vendor_code,
    market_code,
    complaint_id,
    trip_id,
    complaint_date,
    complaint_ts_utc,
    description,
    source_file_name,
    batch_id
from {{ source('silver', 'complaint') }}
