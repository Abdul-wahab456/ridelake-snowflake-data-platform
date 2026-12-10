-- DIMENSION: one row per market (US state) and its time zone.
select
    {{ surrogate_key(['market_code']) }}  as market_key,
    market_code,
    state_name,
    time_zone
from {{ ref('stg_market') }}
