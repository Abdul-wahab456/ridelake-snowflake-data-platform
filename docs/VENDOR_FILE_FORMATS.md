# RideLake vendor file formats

This is the format spec for the source data (step ① of the data flow). `sample-data/generate_vendor_files.py` writes synthetic NEMT files for four fictional vendors. Each vendor uses its own format, as real vendors do. All names, members, addresses and phone numbers are fake.

```bash
# from the project root
python -m venv .venv && .venv/Scripts/pip install -r requirements.txt     # once
.venv/Scripts/python sample-data/generate_vendor_files.py                 # writes the 4 test batches
```

The run is deterministic (seed 42), so it produces the same files every time. The files are split into **4 test batches**, one per delivery day. [TEST_BATCHES.md](TEST_BATCHES.md) lists every file in each batch, the planted defects, and what you should see in Snowflake.

**S3 key layout:** `<vendor>/<feed>/<market>/<yyyy-mm-dd>/<vendor>_<feed>_<market>_<yyyymmdd>.<ext>` (lower case)
Example: `swiftride/trips/tx/2026-12-01/swiftride_trips_tx_20261201.csv`
The shared fleet file goes in `reference/fleet/all/<date>/reference_fleet_all_<yyyymmdd>.csv`. Each pipe watches one `<vendor>/<feed>/` prefix.

**Volume:** 110 files: 9 vendor-markets × 3 feeds × 4 days, plus 1 fleet file and 1 corrected resend. Trip files hold 10–20 legs each.

## Vendors and markets

| Vendor code | Name | Markets | Format | Time zone of times in the file |
|---|---|---|---|---|
| `SWIFTRIDE` | SwiftRide Health | TX, FL | CSV, comma, header | Local market time, no offset |
| `MEDMOVE` | MedMove Transit | GA, OH | Pipe `\|`, **no header**, `.txt` | Local market time, no offset |
| `CAREWHEELS` | CareWheels | AZ, TX | NDJSON (one trip per line, nested legs), `.json` | ISO 8601 **with** offset |
| `TRANSITPLUS` | TransitPlus NEMT | FL, GA, OH | CSV, comma, header, **trailer row** `TRAILER,<count>` | UTC |

Market UTC offsets in December: TX −6, FL −5, GA −5, OH −5, AZ −7 (Arizona has no daylight saving time).

## Code values per vendor (seed for `CFG_CODE_MAP`)

| Standard | SWIFTRIDE | MEDMOVE | CAREWHEELS | TRANSITPLUS |
|---|---|---|---|---|
| Status COMPLETED | `CMP` | `COMP` | `COMPLETED` | `Completed` |
| Status NO_SHOW | `NS` | `NOSH` | `MEMBER_NO_SHOW` | `No Show` |
| Status CANCELLED | `CXL` | `CANC` | `CANCELLED` | `Cancelled` |
| Mode AMBULATORY | `AMB` | `A` | `AMBULATORY` | `Ambulatory` |
| Mode WHEELCHAIR | `WC` | `W` | `WHEELCHAIR` | `Wheelchair` |
| Mode STRETCHER | `STR` | `S` | `STRETCHER` | `Stretcher` |

## File layouts

### SwiftRide Health: CSV with header

**trips:** `TRIP_ID, LEG_NO, MEMBER_ID, MEMBER_NAME, MEMBER_DOB, MEMBER_PHONE, TRIP_DATE, PICKUP_TIME, DROPOFF_TIME, PICKUP_ADDRESS, DROPOFF_ADDRESS, MODE, MILES, STATUS`
- Dates `MM/DD/YYYY`; times `HH:MI` (24 h, local); addresses are double-quoted because they contain commas.
- `DROPOFF_TIME` is empty and `MILES` is 0.0 for no-shows and cancellations.

**invoices:** `INVOICE_ID, TRIP_ID, BILLED_AMOUNT, BILLING_DATE (MM/DD/YYYY)`
**complaints:** `COMPLAINT_ID, TRIP_ID, COMPLAINT_DATE (MM/DD/YYYY), DESCRIPTION`

### MedMove Transit: pipe-delimited, no header

**trips** (column order is different from the other vendors):

| # | Column | Example |
|---|---|---|
| 1 | MEMBER_ID | `M174684276` |
| 2 | TRIP_ID | `400001002` |
| 3 | LEG_NO | `1` |
| 4 | SERVICE_DATE `YYYYMMDD` | `20261201` |
| 5 | PICKUP_TIME `HHMI` local | `1112` |
| 6 | DROPOFF_TIME `HHMI` local | `1140` |
| 7 | MODE | `A` |
| 8 | STATUS | `COMP` |
| 9 | MILES | `10.5` |
| 10 | MEMBER_LAST_NAME | `Vaughn` |
| 11 | MEMBER_FIRST_NAME | `Edward` |
| 12 | MEMBER_DOB `YYYYMMDD` | `19891013` |
| 13 | MEMBER_PHONE (digits only) | `8970283857` |
| 14 | PICKUP_ADDRESS | `2785 Lowe Ways Suite 973, West Angela, GA 30461` |
| 15 | DROPOFF_ADDRESS | … |

**invoices:** `INVOICE_ID | TRIP_ID | BILL_DATE (YYYYMMDD) | AMOUNT`
**complaints:** `COMPLAINT_ID | COMPLAINT_DATE (YYYYMMDD) | TRIP_ID | DESCRIPTION`

### CareWheels: newline-delimited JSON, nested legs

**trips:** one trip per line.
```json
{"tripId": "CW-2026-01007", "market": "AZ",
 "member": {"memberId": "M702632297", "name": {"first": "Patricia", "last": "Stevens"},
            "birthDate": "1954-10-03", "phone": "628-498-7769"},
 "serviceType": "AMBULATORY", "tripStatus": "COMPLETED",
 "legs": [{"legNumber": 1,
           "pickup":  {"time": "2026-12-01T10:37:00-07:00", "address": "..."},
           "dropoff": {"time": "2026-12-01T11:30:00-07:00", "address": "..."},
           "miles": 22.0}]}
```
From batch 3 on, every trip also has `"driverId": "DRV-138"` (schema drift).

**invoices:** `{"invoiceId", "tripId", "billedAmount": {"value", "currency"}, "billingDate": "YYYY-MM-DD"}`
**complaints:** `{"complaintId", "tripId", "reportedAt": ISO 8601 with offset, "description"}`

### TransitPlus NEMT: CSV with header and trailer

**trips:** `trip_id, leg_number, member_id, member_full_name ("Last, First"), date_of_birth (YYYY-MM-DD), phone ((NNN) NNN-NNNN), pickup_ts_utc, dropoff_ts_utc (YYYY-MM-DD HH:MI:SS UTC), pickup_address, dropoff_address, service_level, distance_miles, trip_status`
**invoices:** `invoice_id, trip_id, billed_amount, billing_date (YYYY-MM-DD)`
**complaints:** `complaint_id, trip_id, complaint_ts_utc, description`

Every TransitPlus file ends with `TRAILER,<number of data rows>`. The count includes duplicate rows, because the vendor counts what it sent.

### Shared reference: vendor fleet

`vendor_code, vendor_name, vehicle_type (SEDAN / WHEELCHAIR_VAN / STRETCHER_VAN), vehicle_count, markets_served (semicolon list)`

## Planted defects

The defects and the batch each one is in are listed in [TEST_BATCHES.md](TEST_BATCHES.md) and in `sample-data/manifest.csv`.

## Snowflake file formats these files need (next step)

| File format | Key options |
|---|---|
| `FF_CSV_HEADER` | `TYPE=CSV FIELD_DELIMITER=',' PARSE_HEADER=FALSE SKIP_HEADER=1 FIELD_OPTIONALLY_ENCLOSED_BY='"' EMPTY_FIELD_AS_NULL=TRUE` |
| `FF_PIPE_NOHEADER` | `TYPE=CSV FIELD_DELIMITER='\|' SKIP_HEADER=0 EMPTY_FIELD_AS_NULL=TRUE` |
| `FF_JSON` | `TYPE=JSON STRIP_OUTER_ARRAY=FALSE` (NDJSON, one object per line) |
| `FF_CSV_TRAILER` | Same as `FF_CSV_HEADER`. The `TRAILER,<n>` row has fewer columns, so load it (`ERROR_ON_COLUMN_COUNT_MISMATCH=FALSE`) and let `SP_VALIDATE_TRAILER` check and remove it |
