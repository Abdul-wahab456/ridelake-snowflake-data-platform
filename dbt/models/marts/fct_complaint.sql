-- FACT: one row per complaint (the grain). Measure: the count (1 per row).
-- The complaint files only carry the trip id, so the member is looked up from the trip.
-- complaint_category: simple keyword rules on the text (Cortex AI would do this better, but
-- Snowflake blocks AI functions on trial accounts; the rules cover every text the vendors send).
with trip_member as (
    select distinct vendor_code, trip_id, member_id
    from {{ ref('stg_trip') }}
)
select
    {{ surrogate_key(['c.vendor_code', 'c.complaint_id']) }}  as complaint_key,
    {{ surrogate_key(['c.vendor_code']) }}                    as vendor_key,
    {{ surrogate_key(['c.market_code']) }}                    as market_key,
    -- the trip can be missing (it was rejected to QUARANTINE): then no member, NULL key
    iff(t.member_id is null, null, {{ surrogate_key(['t.member_id']) }}) as member_key,
    to_number(to_char(c.complaint_date, 'YYYYMMDD'))          as date_key,
    c.vendor_code,
    c.market_code,
    c.complaint_id,
    c.trip_id,
    c.complaint_date,
    c.complaint_ts_utc,
    c.description,
    case
        when regexp_like(lower(c.description), '.*(never arrived|nobody came|no-show|no show).*')  then 'Missed pickup'
        when regexp_like(lower(c.description), '.*(late|did not show up|waited).*')               then 'Late pickup'
        when regexp_like(lower(c.description), '.*(rude|refused|unsafe|drove|on the phone).*')    then 'Driver behaviour'
        when regexp_like(lower(c.description), '.*(lift|dirty|air conditioning|seat belt|broken).*') then 'Vehicle condition'
        when regexp_like(lower(c.description), '.*(bill|charge).*')                               then 'Billing'
        when regexp_like(lower(c.description), '.*(dispatcher|on hold).*')                       then 'Dispatch'
        when regexp_like(lower(c.description), '.*(helpful|thank).*')                             then 'Compliment'
        else 'Other'
    end                                                       as complaint_category,
    1                                                         as complaint_count,
    c.batch_id,
    c.source_file_name
from {{ ref('stg_complaint') }} c
left join trip_member t
       on t.vendor_code = c.vendor_code and t.trip_id = c.trip_id
