-- The market (US state) list from CONFIG.
select
    market_code,
    state_name,
    time_zone
from {{ source('config', 'cfg_market') }}
