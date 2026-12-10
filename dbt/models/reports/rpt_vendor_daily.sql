-- REPORT: one row per vendor x market x day. Built only from the star (facts + dimensions),
-- the way every report should be. The questions a manager asks, already answered:
--   how many trips, how many completed / no-show / cancelled, completion rate,
--   miles, money billed, complaints and complaints per 100 trips.
with legs as (
    select
        vendor_key, market_key, date_key,
        count(distinct trip_id)          as trips,
        count(*)                         as trip_legs,
        sum(is_completed)                as completed_legs,
        sum(is_no_show)                  as no_show_legs,
        sum(is_cancelled)                as cancelled_legs,
        sum(miles)                       as miles,
        sum(has_dq_warning)              as legs_with_dq_warning
    from {{ ref('fct_trip_leg') }}
    group by 1, 2, 3
),
billing as (
    select vendor_key, market_key, date_key,
           count(*) as invoices, sum(billed_amount) as billed_usd
    from {{ ref('fct_invoice') }}
    group by 1, 2, 3
),
complaints as (
    select vendor_key, market_key, date_key, sum(complaint_count) as complaints
    from {{ ref('fct_complaint') }}
    group by 1, 2, 3
)
select
    d.calendar_date                                        as service_date,
    d.day_name,
    v.vendor_name,
    m.market_code,
    m.state_name,
    l.trips,
    l.trip_legs,
    l.completed_legs,
    l.no_show_legs,
    l.cancelled_legs,
    round(100 * l.completed_legs / nullif(l.trip_legs, 0), 1)   as completion_rate_pct,
    l.miles,
    coalesce(b.invoices, 0)                                      as invoices,
    coalesce(b.billed_usd, 0)                                    as billed_usd,
    round(coalesce(b.billed_usd, 0) / nullif(l.completed_legs, 0), 2) as billed_per_completed_leg,
    coalesce(c.complaints, 0)                                    as complaints,
    round(100 * coalesce(c.complaints, 0) / nullif(l.trips, 0), 1)    as complaints_per_100_trips,
    l.legs_with_dq_warning
from legs l
join {{ ref('dim_date') }}   d on d.date_key   = l.date_key
join {{ ref('dim_vendor') }} v on v.vendor_key = l.vendor_key
join {{ ref('dim_market') }} m on m.market_key = l.market_key
left join billing    b on b.vendor_key = l.vendor_key and b.market_key = l.market_key and b.date_key = l.date_key
left join complaints c on c.vendor_key = l.vendor_key and c.market_key = l.market_key and c.date_key = l.date_key
