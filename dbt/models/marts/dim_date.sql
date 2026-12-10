{{ config(materialized='table') }}   -- fixed calendar: a plain table, not a dynamic table
-- DIMENSION: one row per calendar day, 2026-01-01 .. 2027-12-31.
-- Built from a number generator, not from the data, so every day exists, including days
-- with no trips (a report can show "0 trips on Sunday" instead of a missing day).
-- date_key is YYYYMMDD as a number (20261201): readable and fast to join.
with days as (
    select dateadd(day, seq4(), '2026-01-01'::date) as calendar_date
    from table(generator(rowcount => 730))
)
select
    to_number(to_char(calendar_date, 'YYYYMMDD'))    as date_key,
    calendar_date,
    year(calendar_date)                               as year,
    quarter(calendar_date)                            as quarter,
    month(calendar_date)                              as month,
    monthname(calendar_date)                          as month_name,
    weekofyear(calendar_date)                         as week_of_year,
    dayofweekiso(calendar_date)                       as day_of_week,     -- 1 = Monday .. 7 = Sunday
    dayname(calendar_date)                            as day_name,
    dayofweekiso(calendar_date) in (6, 7)             as is_weekend
from days
