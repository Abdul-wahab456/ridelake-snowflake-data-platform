-- DIMENSION: one row per vendor (the 4 transport companies).
-- Who the vendor is (CONFIG) + how big its fleet is (SILVER.VENDOR_FLEET, pivoted to columns).
with fleet as (
    select
        vendor_code,
        max(markets_served)                                         as markets_served,
        sum(vehicle_count)                                          as total_vehicles,
        sum(iff(vehicle_type = 'SEDAN',          vehicle_count, 0)) as sedans,
        sum(iff(vehicle_type = 'WHEELCHAIR_VAN', vehicle_count, 0)) as wheelchair_vans,
        sum(iff(vehicle_type = 'STRETCHER_VAN',  vehicle_count, 0)) as stretcher_vans
    from {{ ref('stg_vendor_fleet') }}
    group by vendor_code
)
select
    {{ surrogate_key(['v.vendor_code']) }}   as vendor_key,
    v.vendor_code,
    v.vendor_name,
    v.file_format,
    v.time_basis,
    v.onboarded_date,
    v.is_active,
    replace(f.markets_served, ';', ', ')     as markets_served,
    coalesce(f.total_vehicles, 0)            as total_vehicles,
    coalesce(f.sedans, 0)                    as sedans,
    coalesce(f.wheelchair_vans, 0)           as wheelchair_vans,
    coalesce(f.stretcher_vans, 0)            as stretcher_vans
from {{ ref('stg_vendor') }} v
left join fleet f on f.vendor_code = v.vendor_code
