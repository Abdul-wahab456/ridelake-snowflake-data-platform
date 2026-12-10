{#- GOVERNANCE: tag the personal columns with GOVERNANCE.PII (snowflake/07_gold/02_governance.sql).
    A post-hook runs right after dbt builds the table, so the tags come back every time
    dbt re-creates it. -#}
{%- set pii = {'first_name': 'NAME', 'last_name': 'NAME', 'phone': 'PHONE', 'date_of_birth': 'DATE_OF_BIRTH'} -%}
{%- set hooks = [] -%}
{%- for col, kind in pii.items() -%}
  {%- do hooks.append("alter table {{ this }} modify column " ~ col ~ " set tag " ~ target.database ~ ".governance.pii = '" ~ kind ~ "'") -%}
{%- endfor %}
{{ config(post_hook=hooks) }}

-- DIMENSION: one row per member (the patient who rides). A member can ride with more than
-- one vendor (TX is served by SwiftRide and CareWheels), so the member is shared, not per vendor.
-- Details come from the member's MOST RECENT trip (newest service date wins): if the phone
-- number changes, the dimension shows the new one. (Type 1 dimension: no history kept.)
-- Age is measured on the day the table is built.
with latest as (
    select *
    from {{ ref('stg_trip') }}
    where member_id is not null
    qualify row_number() over (partition by member_id
                               order by service_date desc, pickup_ts_utc desc) = 1
)
select
    {{ surrogate_key(['member_id']) }}                      as member_key,
    member_id,
    member_first_name                                       as first_name,
    member_last_name                                        as last_name,
    member_dob                                              as date_of_birth,
    member_phone                                            as phone,
    datediff(year, member_dob, current_date())
      - iff(dateadd(year, datediff(year, member_dob, current_date()), member_dob) > current_date(), 1, 0)
                                                            as age,
    case when age is null then 'UNKNOWN'
         when age < 30    then '18-29'
         when age < 45    then '30-44'
         when age < 65    then '45-64'
         when age < 80    then '65-79'
         else '80+' end                                     as age_band
from latest
