-- RECONCILIATION TEST: GOLD must have exactly as many trip legs as SILVER, per vendor.
-- A singular test is a query that returns the BAD rows; no rows = test passes.
with silver as (
    select vendor_code, count(*) as silver_legs
    from {{ source('silver', 'trip') }}
    group by vendor_code
),
gold as (
    select vendor_code, count(*) as gold_legs
    from {{ ref('fct_trip_leg') }}
    group by vendor_code
)
select coalesce(s.vendor_code, g.vendor_code) as vendor_code, s.silver_legs, g.gold_legs
from silver s
full outer join gold g on g.vendor_code = s.vendor_code
where coalesce(s.silver_legs, -1) <> coalesce(g.gold_legs, -1)
