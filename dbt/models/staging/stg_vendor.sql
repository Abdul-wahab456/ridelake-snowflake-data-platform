-- The vendor list from CONFIG. REFERENCE is not a vendor (it labels the shared fleet file).
select
    vendor_code,
    vendor_name,
    file_format,
    time_basis,
    onboarded_date,
    is_active
from {{ source('config', 'cfg_vendor') }}
where vendor_code <> 'REFERENCE'
