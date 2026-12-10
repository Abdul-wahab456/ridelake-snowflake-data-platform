-- FACT: one row per invoice (the grain). Measure: billed_amount (USD).
-- Dated by the billing date; linked to the trip it bills (trip_key = the trip, not a leg).
select
    {{ surrogate_key(['vendor_code', 'invoice_id']) }}  as invoice_key,
    {{ surrogate_key(['vendor_code']) }}                as vendor_key,
    {{ surrogate_key(['market_code']) }}                as market_key,
    to_number(to_char(billing_date, 'YYYYMMDD'))        as date_key,
    vendor_code,
    market_code,
    invoice_id,
    trip_id,
    billing_date,
    currency_code,
    billed_amount,
    batch_id,
    source_file_name
from {{ ref('stg_invoice') }}
