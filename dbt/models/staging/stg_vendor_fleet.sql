-- Vehicles per vendor and vehicle type (reference data), from SILVER.
select
    vendor_code,
    vehicle_type,
    vehicle_count,
    markets_served
from {{ source('silver', 'vendor_fleet') }}
