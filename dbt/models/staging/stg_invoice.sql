-- One row per invoice, from SILVER.
select
    vendor_code,
    market_code,
    invoice_id,
    trip_id,
    billed_amount,
    currency_code,
    billing_date,
    source_file_name,
    batch_id
from {{ source('silver', 'invoice') }}
