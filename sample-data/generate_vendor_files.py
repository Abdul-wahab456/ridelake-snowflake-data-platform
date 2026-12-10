#!/usr/bin/env python3
"""RideLake - synthetic NEMT vendor file generator (step 1 of the data flow).

Writes small vendor files in four different formats, split into 4 test batches
(one batch = one delivery day) so Snowpipe can be tested batch by batch:

    batches/batch_01_initial_load/            clean baseline + fleet reference
    batches/batch_02_row_level_dq/            bad rows (DQ rules -> QUARANTINE)
    batches/batch_03_clean_day/               normal day, no defects
    batches/batch_04_clean_day/               normal day, no defects

Inside each batch, files/ mirrors the S3 key layout:
    <vendor>/<feed>/<market>/<yyyy-mm-dd>/<vendor>_<feed>_<market>_<yyyymmdd>.<ext>

Also writes manifest.csv (all files), batches/*/manifest.csv and ../docs/TEST_BATCHES.md.
All data is fictional; the run is deterministic (fixed seed).

Usage:
    python generate_vendor_files.py
    python generate_vendor_files.py --start 2026-12-01
"""
import argparse
import copy
import csv
import json
import random
import shutil
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

from faker import Faker

SEED = 42
HERE = Path(__file__).resolve().parent

# ----------------------------------------------------------------------------
# Reference data
# ----------------------------------------------------------------------------
# Fixed UTC offsets (December = standard time). AZ has no daylight saving time.
MARKET_UTC_OFFSET = {"TX": -6, "FL": -5, "GA": -5, "OH": -5, "AZ": -7}

VENDORS = {
    "SWIFTRIDE":   {"name": "SwiftRide Health", "markets": ["TX", "FL"],       "ext": "csv",  "prefix": "SR"},
    "MEDMOVE":     {"name": "MedMove Transit",  "markets": ["GA", "OH"],       "ext": "txt",  "prefix": ""},
    "CAREWHEELS":  {"name": "CareWheels",       "markets": ["AZ", "TX"],       "ext": "json", "prefix": "CW"},
    "TRANSITPLUS": {"name": "TransitPlus NEMT", "markets": ["FL", "GA", "OH"], "ext": "csv",  "prefix": "TP"},
}
FEEDS = ["trips", "invoices", "complaints"]

MODES, MODE_W = ["AMBULATORY", "WHEELCHAIR", "STRETCHER"], [70, 25, 5]
STATUSES, STATUS_W = ["COMPLETED", "NO_SHOW", "CANCELLED"], [80, 10, 10]

# Each vendor's own codes (the framework maps these back via CFG_CODE_MAP)
CODES = {
    "SWIFTRIDE":   {"mode": {"AMBULATORY": "AMB", "WHEELCHAIR": "WC", "STRETCHER": "STR"},
                    "status": {"COMPLETED": "CMP", "NO_SHOW": "NS", "CANCELLED": "CXL"}},
    "MEDMOVE":     {"mode": {"AMBULATORY": "A", "WHEELCHAIR": "W", "STRETCHER": "S"},
                    "status": {"COMPLETED": "COMP", "NO_SHOW": "NOSH", "CANCELLED": "CANC"}},
    "CAREWHEELS":  {"mode": {"AMBULATORY": "AMBULATORY", "WHEELCHAIR": "WHEELCHAIR", "STRETCHER": "STRETCHER"},
                    "status": {"COMPLETED": "COMPLETED", "NO_SHOW": "MEMBER_NO_SHOW", "CANCELLED": "CANCELLED"}},
    "TRANSITPLUS": {"mode": {"AMBULATORY": "Ambulatory", "WHEELCHAIR": "Wheelchair", "STRETCHER": "Stretcher"},
                    "status": {"COMPLETED": "Completed", "NO_SHOW": "No Show", "CANCELLED": "Cancelled"}},
}

BASE_FARE = {"AMBULATORY": (22, 30), "WHEELCHAIR": (45, 60), "STRETCHER": (95, 130)}
PER_MILE = {"AMBULATORY": 1.85, "WHEELCHAIR": 2.40, "STRETCHER": 3.75}

APPOINTMENTS = ["dialysis", "cardiology", "physical therapy", "primary care", "oncology",
                "behavioral health", "dental", "imaging"]

COMPLAINTS = {
    "late pickup": [
        "Driver arrived {n} minutes late and my mother missed the start of her {appt} appointment.",
        "Pickup was scheduled for {t} but the van did not show up until {n} minutes later.",
        "Late again. Waited outside in the heat for {n} minutes before the ride came.",
    ],
    "missed pickup": [
        "Nobody came to pick me up for my {appt} visit. I called twice and was told the driver was on the way.",
        "The ride never arrived and I had to reschedule my {appt} appointment.",
        "Driver marked me as a no-show but I was waiting at the front door the whole time.",
    ],
    "driver behavior": [
        "The driver was rude and was on the phone the whole trip.",
        "Driver refused to help me with my walker and drove very fast on the highway.",
        "Driver did not wait for me to be seated before driving off. I felt unsafe.",
    ],
    "vehicle condition": [
        "The wheelchair lift was broken so I had to wait for a second vehicle.",
        "Van was dirty and the air conditioning did not work.",
        "Seat belt in the back seat was broken.",
    ],
    "billing": [
        "I received a bill for a trip I cancelled the day before.",
        "My account shows two charges for the same {appt} ride.",
    ],
    "other": [
        "Dispatcher put me on hold for {n} minutes when I called to confirm my ride.",
        "I would like the same driver for my {appt} rides. He was very helpful.",
    ],
}


# ----------------------------------------------------------------------------
# Canonical (vendor-neutral) generation
# ----------------------------------------------------------------------------
DOB_ANCHOR = date(2026, 12, 7)     # the day batch 1 was first generated (keeps birth dates stable)


class World:
    def __init__(self, start, days):
        self.rng = random.Random(SEED)
        Faker.seed(SEED)
        self.fake = Faker("en_US")
        self.days = [start + timedelta(days=i) for i in range(days)]
        self.trip_seq = {v: 1000 for v in VENDORS}
        self.inv_seq = {v: 5000 for v in VENDORS}
        self.cmp_seq = {v: 100 for v in VENDORS}
        markets = sorted({m for v in VENDORS.values() for m in v["markets"]})
        self.members = {m: [self._member(m) for _ in range(30)] for m in markets}
        self.facilities = {m: [self._address(m) for _ in range(6)] for m in markets}

    def _address(self, st):
        f = self.fake
        return f"{f.street_address()}, {f.city()}, {st} {f.zipcode_in_state(st)}"

    def _member(self, st):
        f, r = self.fake, self.rng
        return {
            "member_id": f"M{r.randint(100000000, 999999999)}",
            "first": f.first_name(), "last": f.last_name(),
            "dob": self._dob(18, 92),
            "phone": f.numerify("###-###-####"),
            "home": self._address(st),
        }

    def _dob(self, min_age, max_age):
        """Faker's date_of_birth(), but measured from a FIXED day (DOB_ANCHOR) instead of today,
        so the files are identical whatever day the script runs."""
        start = DOB_ANCHOR.replace(year=DOB_ANCHOR.year - (max_age + 1))
        end = DOB_ANCHOR.replace(year=DOB_ANCHOR.year - min_age)
        dob = self.fake.date_time_ad(start_datetime=start, end_datetime=end).date()
        return dob if dob != start else dob + timedelta(days=1)

    def _trip_id(self, vendor):
        self.trip_seq[vendor] += self.rng.randint(1, 7)
        n = self.trip_seq[vendor]
        return {"SWIFTRIDE": f"SR{n:07d}", "MEDMOVE": f"4{n:08d}",
                "CAREWHEELS": f"CW-2026-{n:05d}", "TRANSITPLUS": f"TP{n:06d}"}[vendor]

    def trips(self, vendor, market, day):
        """Return a list of legs (dicts). One trip has 1 or 2 legs (outbound, return)."""
        r = self.rng
        target = r.randint(10, 20)
        legs = []
        while len(legs) < target:
            m = r.choice(self.members[market])
            mode = r.choices(MODES, MODE_W)[0]
            status = r.choices(STATUSES, STATUS_W)[0]
            appt_type = r.choice(APPOINTMENTS)
            clinic = r.choice(self.facilities[market])
            appt = datetime(day.year, day.month, day.day, r.randint(8, 14), r.choice([0, 15, 30, 45]))
            miles = round(r.uniform(2, 24), 1)
            drive = timedelta(minutes=round(miles * 2.2 + 5))
            pickup = appt - drive - timedelta(minutes=r.choice([10, 15, 20]))
            tid = self._trip_id(vendor)
            done = status == "COMPLETED"
            base = dict(trip_id=tid, member=m, mode=mode, status=status, appt_type=appt_type, market=market)
            legs.append({**base, "leg_no": 1, "pickup": pickup, "dropoff": pickup + drive if done else None,
                         "from": m["home"], "to": clinic, "miles": miles if done else 0.0})
            if done and r.random() < 0.35 and len(legs) < 20:
                back = appt + timedelta(minutes=r.choice([60, 75, 90, 120]))
                miles2 = round(miles + r.uniform(-0.6, 0.6), 1)
                legs.append({**base, "leg_no": 2, "pickup": back,
                             "dropoff": back + timedelta(minutes=round(miles2 * 2.2 + 5)),
                             "from": clinic, "to": m["home"], "miles": miles2})
        return legs

    def invoices(self, vendor, day, legs):
        r, out = self.rng, []
        by_trip = {}
        for leg in legs:
            by_trip.setdefault(leg["trip_id"], []).append(leg)
        for tid, tl in by_trip.items():
            if tl[0]["status"] != "COMPLETED":
                continue
            mode = tl[0]["mode"]
            amt = r.uniform(*BASE_FARE[mode]) * len(tl) + PER_MILE[mode] * sum(x["miles"] for x in tl)
            self.inv_seq[vendor] += 1
            out.append({"invoice_id": f"INV-{VENDORS[vendor]['prefix'] or 'MM'}-{self.inv_seq[vendor]}",
                        "trip_id": tid, "amount": round(amt, 2), "billing_date": day})
        return out

    def complaints(self, vendor, day, legs):
        r, out = self.rng, []
        trips = {leg["trip_id"]: leg for leg in legs if leg["leg_no"] == 1}
        for tid in r.sample(sorted(trips), k=min(len(trips), r.randint(2, 5))):
            leg = trips[tid]
            cats = ["missed pickup", "other"] if leg["status"] != "COMPLETED" else list(COMPLAINTS)
            cat = r.choice(cats)
            text = r.choice(COMPLAINTS[cat]).format(n=r.choice([20, 35, 45, 60]), appt=leg["appt_type"],
                                                   t=leg["pickup"].strftime("%I:%M %p").lstrip("0"))
            self.cmp_seq[vendor] += 1
            reported = leg["pickup"] + timedelta(hours=r.randint(3, 9), minutes=r.randint(0, 59))
            out.append({"complaint_id": f"C-{VENDORS[vendor]['prefix'] or 'MM'}-{self.cmp_seq[vendor]}",
                        "trip_id": tid, "reported": reported, "market": leg["market"], "description": text})
        return out


# ----------------------------------------------------------------------------
# Vendor formatters: canonical -> vendor rows
# ----------------------------------------------------------------------------
def to_utc(local_dt, market):
    return (local_dt - timedelta(hours=MARKET_UTC_OFFSET[market])).replace(tzinfo=timezone.utc)


def with_offset(local_dt, market):
    return local_dt.replace(tzinfo=timezone(timedelta(hours=MARKET_UTC_OFFSET[market]))).isoformat()


SWIFT_TRIP_COLS = ["TRIP_ID", "LEG_NO", "MEMBER_ID", "MEMBER_NAME", "MEMBER_DOB", "MEMBER_PHONE", "TRIP_DATE",
                   "PICKUP_TIME", "DROPOFF_TIME", "PICKUP_ADDRESS", "DROPOFF_ADDRESS", "MODE", "MILES", "STATUS"]
MED_TRIP_COLS = ["MEMBER_ID", "TRIP_ID", "LEG_NO", "SERVICE_DATE", "PICKUP_TIME", "DROPOFF_TIME", "MODE", "STATUS",
                 "MILES", "MEMBER_LAST_NAME", "MEMBER_FIRST_NAME", "MEMBER_DOB", "MEMBER_PHONE",
                 "PICKUP_ADDRESS", "DROPOFF_ADDRESS"]
TP_TRIP_COLS = ["trip_id", "leg_number", "member_id", "member_full_name", "date_of_birth", "phone",
                "pickup_ts_utc", "dropoff_ts_utc", "pickup_address", "dropoff_address", "service_level",
                "distance_miles", "trip_status"]


def fmt_trips(vendor, legs):
    c = CODES[vendor]
    rows = []
    for g in legs:
        m, mk = g["member"], g["market"]
        if vendor == "SWIFTRIDE":
            rows.append(dict(zip(SWIFT_TRIP_COLS, [
                g["trip_id"], g["leg_no"], m["member_id"], f"{m['first']} {m['last']}", m["dob"].strftime("%m/%d/%Y"),
                m["phone"], g["pickup"].strftime("%m/%d/%Y"), g["pickup"].strftime("%H:%M"),
                g["dropoff"].strftime("%H:%M") if g["dropoff"] else "", g["from"], g["to"],
                c["mode"][g["mode"]], f"{g['miles']:.1f}", c["status"][g["status"]]])))
        elif vendor == "MEDMOVE":
            rows.append(dict(zip(MED_TRIP_COLS, [
                m["member_id"], g["trip_id"], g["leg_no"], g["pickup"].strftime("%Y%m%d"), g["pickup"].strftime("%H%M"),
                g["dropoff"].strftime("%H%M") if g["dropoff"] else "", c["mode"][g["mode"]], c["status"][g["status"]],
                f"{g['miles']:.1f}", m["last"], m["first"], m["dob"].strftime("%Y%m%d"), m["phone"].replace("-", ""),
                g["from"], g["to"]])))
        elif vendor == "TRANSITPLUS":
            rows.append(dict(zip(TP_TRIP_COLS, [
                g["trip_id"], g["leg_no"], m["member_id"], f"{m['last']}, {m['first']}", m["dob"].isoformat(),
                f"({m['phone'][:3]}) {m['phone'][4:]}", to_utc(g["pickup"], mk).strftime("%Y-%m-%d %H:%M:%S"),
                to_utc(g["dropoff"], mk).strftime("%Y-%m-%d %H:%M:%S") if g["dropoff"] else "",
                g["from"], g["to"], c["mode"][g["mode"]], f"{g['miles']:.2f}", c["status"][g["status"]]])))
    if vendor == "CAREWHEELS":                       # one JSON object per trip, legs nested
        trips = {}
        for g in legs:
            m, mk = g["member"], g["market"]
            t = trips.setdefault(g["trip_id"], {
                "tripId": g["trip_id"], "market": mk,
                "member": {"memberId": m["member_id"], "name": {"first": m["first"], "last": m["last"]},
                           "birthDate": m["dob"].isoformat(), "phone": m["phone"]},
                "serviceType": c["mode"][g["mode"]], "tripStatus": c["status"][g["status"]], "legs": []})
            t["legs"].append({"legNumber": g["leg_no"],
                              "pickup": {"time": with_offset(g["pickup"], mk), "address": g["from"]},
                              "dropoff": {"time": with_offset(g["dropoff"], mk) if g["dropoff"] else None,
                                          "address": g["to"]},
                              "miles": g["miles"]})
        rows = list(trips.values())
    return rows


def fmt_invoices(vendor, inv):
    out = []
    for i in inv:
        if vendor == "SWIFTRIDE":
            out.append({"INVOICE_ID": i["invoice_id"], "TRIP_ID": i["trip_id"], "BILLED_AMOUNT": f"{i['amount']:.2f}",
                        "BILLING_DATE": i["billing_date"].strftime("%m/%d/%Y")})
        elif vendor == "MEDMOVE":
            out.append({"INVOICE_ID": i["invoice_id"], "TRIP_ID": i["trip_id"],
                        "BILL_DATE": i["billing_date"].strftime("%Y%m%d"), "AMOUNT": f"{i['amount']:.2f}"})
        elif vendor == "CAREWHEELS":
            out.append({"invoiceId": i["invoice_id"], "tripId": i["trip_id"],
                        "billedAmount": {"value": i["amount"], "currency": "USD"},
                        "billingDate": i["billing_date"].isoformat()})
        else:
            out.append({"invoice_id": i["invoice_id"], "trip_id": i["trip_id"], "billed_amount": f"{i['amount']:.2f}",
                        "billing_date": i["billing_date"].isoformat()})
    return out


def fmt_complaints(vendor, cmp_):
    out = []
    for c in cmp_:
        if vendor == "SWIFTRIDE":
            out.append({"COMPLAINT_ID": c["complaint_id"], "TRIP_ID": c["trip_id"],
                        "COMPLAINT_DATE": c["reported"].strftime("%m/%d/%Y"), "DESCRIPTION": c["description"]})
        elif vendor == "MEDMOVE":
            out.append({"COMPLAINT_ID": c["complaint_id"], "COMPLAINT_DATE": c["reported"].strftime("%Y%m%d"),
                        "TRIP_ID": c["trip_id"], "DESCRIPTION": c["description"]})
        elif vendor == "CAREWHEELS":
            out.append({"complaintId": c["complaint_id"], "tripId": c["trip_id"],
                        "reportedAt": with_offset(c["reported"], c["market"]), "description": c["description"]})
        else:
            out.append({"complaint_id": c["complaint_id"], "trip_id": c["trip_id"],
                        "complaint_ts_utc": to_utc(c["reported"], c["market"]).strftime("%Y-%m-%d %H:%M:%S"),
                        "description": c["description"]})
    return out


# ----------------------------------------------------------------------------
# File writers
# ----------------------------------------------------------------------------
def write_file(path, vendor, rows, columns=None, trailer_count=None, empty=False):
    path.parent.mkdir(parents=True, exist_ok=True)
    if empty:
        path.write_bytes(b"")
        return 0
    if vendor == "CAREWHEELS":                      # newline-delimited JSON
        with path.open("w", encoding="utf-8", newline="\n") as f:
            for r in rows:
                f.write(json.dumps(r, ensure_ascii=False) + "\n")
        return len(rows)
    columns = columns or list(rows[0].keys())
    with path.open("w", encoding="utf-8", newline="") as f:
        if vendor == "MEDMOVE":                     # pipe-delimited, NO header
            w = csv.writer(f, delimiter="|", lineterminator="\n")
        else:                                       # comma CSV WITH header
            w = csv.writer(f, delimiter=",", lineterminator="\n")
            w.writerow(columns)
        for r in rows:
            w.writerow([r[c] for c in columns])
        if vendor == "TRANSITPLUS":                 # trailer row with record count
            w.writerow(["TRAILER", len(rows) if trailer_count is None else trailer_count])
    return len(rows)


def s3_key(vendor, feed, market, day):
    v, mk = vendor.lower(), market.lower()
    return f"{v}/{feed}/{mk}/{day:%Y-%m-%d}/{v}_{feed}_{mk}_{day:%Y%m%d}.{VENDORS[vendor]['ext']}"


# ----------------------------------------------------------------------------
# Test batches: one batch = one delivery day
# ----------------------------------------------------------------------------
BATCHES = [
    {"no": 1, "dir": "batch_01_initial_load", "title": "Initial load (clean baseline)",
     "goal": "Every vendor, market and feed with **no defects**, plus the shared fleet reference file. "
             "Proves the happy path S3 &rarr; SQS &rarr; Snowpipe &rarr; RAW &rarr; SILVER &rarr; GOLD.",
     "expect": ["Every file appears in COPY_HISTORY with status LOADED.",
                "RAW row counts match `data_rows` in the batch manifest.",
                "QUARANTINE stays empty; batch audit shows rows in = rows merged."]},
    {"no": 2, "dir": "batch_02_row_level_dq", "title": "Row-level data quality",
     "goal": "Files load fine, but some **rows** break the DQ rules: missing member ID, invalid date, unknown "
             "status codes, negative miles, drop-off before pickup, duplicate rows, and a completed trip "
             "with 0 miles (kept, with a warning).",
     "expect": ["All files load into RAW (the problems are inside the rows).",
                "The framework sends the bad rows to QUARANTINE with the rule and reason.",
                "Duplicates are removed before MERGE; the high-reject-rate alert may fire."]},
    {"no": 3, "dir": "batch_03_clean_day", "title": "Normal day (clean)",
     "goal": "A normal delivery day with **no defects**: every vendor, market and feed. Shows the daily "
             "incremental load: new trips are inserted next to the earlier days.",
     "expect": ["Every file appears in COPY_HISTORY with status LOADED.",
                "QUARANTINE gets no new rows; every run is SUCCESS.",
                "SILVER row counts grow by the rows in this batch."]},
    {"no": 4, "dir": "batch_04_clean_day", "title": "Normal day (clean)",
     "goal": "Another normal delivery day with **no defects**, for the final end-to-end demo.",
     "expect": ["Every file appears in COPY_HISTORY with status LOADED.",
                "QUARANTINE gets no new rows; every run is SUCCESS.",
                "SILVER row counts grow by the rows in this batch."]},
]
FORMAT_LABEL = {"SWIFTRIDE": "CSV comma + header", "MEDMOVE": "pipe, no header",
                "CAREWHEELS": "NDJSON (nested)", "TRANSITPLUS": "CSV + header + trailer"}
DOCS = HERE.parent / "docs" / "TEST_BATCHES.md"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--start", default="2026-12-01", help="date of batch 1 (YYYY-MM-DD); batch N = start + N-1 days")
    args = ap.parse_args()

    out_root = HERE / "batches"
    shutil.rmtree(out_root, ignore_errors=True)       # clean previous output of this script only

    world = World(date.fromisoformat(args.start), len(BATCHES))
    rng = world.rng
    manifest = []

    def emit(b, sub, vendor, feed, market, day, rows, defects, columns=None, trailer=None, empty=False):
        key = s3_key(vendor, feed, market, day)
        path = out_root / b["dir"] / sub / key
        n = write_file(path, vendor, rows, columns, trailer, empty)
        manifest.append({"batch": b["no"], "upload_step": sub, "s3_key": key,
                         "local_path": path.relative_to(HERE).as_posix(), "vendor": vendor, "feed": feed,
                         "market": market, "file_date": day.isoformat(), "format": FORMAT_LABEL.get(vendor, "CSV comma + header"),
                         "data_rows": n, "planted_defects": "; ".join(defects)})

    for b, day in zip(BATCHES, world.days):
        bn = b["no"]
        for vendor, vcfg in VENDORS.items():
            for market in vcfg["markets"]:
                legs = world.trips(vendor, market, day)
                inv = world.invoices(vendor, day, legs)
                cmp_ = world.complaints(vendor, day, legs)

                # ---------------- trips ----------------
                rows, defects, cols, trailer, sub = fmt_trips(vendor, legs), [], None, None, "files"
                completed = [i for i, r in enumerate(rows)
                             if str(r.get("STATUS", r.get("trip_status", r.get("tripStatus")))).upper()
                             in ("CMP", "COMP", "COMPLETED")]
                at = (vendor, market, bn)

                # batch 2: row-level problems
                if at == ("SWIFTRIDE", "TX", 2):
                    i, j = rng.sample(range(len(rows)), 2)
                    rows[i]["MEMBER_ID"] = ""
                    rows[j]["TRIP_DATE"] = "13/01/2026"
                    defects += [f"missing MEMBER_ID ({rows[i]['TRIP_ID']})",
                                f"invalid TRIP_DATE 13/01/2026 ({rows[j]['TRIP_ID']})"]
                if at == ("SWIFTRIDE", "FL", 2):
                    i = rng.randrange(len(rows)); rows[i]["STATUS"] = "PND"
                    defects.append(f"unknown STATUS 'PND' ({rows[i]['TRIP_ID']})")
                if at == ("MEDMOVE", "GA", 2):
                    i, j = rng.sample(completed, 2)
                    rows[i]["MILES"] = f"-{rows[i]['MILES']}"
                    pu = datetime.strptime(rows[j]["PICKUP_TIME"], "%H%M")
                    rows[j]["DROPOFF_TIME"] = (pu - timedelta(minutes=20)).strftime("%H%M")
                    defects += [f"negative MILES ({rows[i]['TRIP_ID']})",
                                f"drop-off before pickup ({rows[j]['TRIP_ID']})"]
                if at == ("CAREWHEELS", "AZ", 2):
                    i = rng.randrange(len(rows)); rows[i]["tripStatus"] = "DRIVER_CANCELLED_LATE"
                    defects.append(f"unknown tripStatus 'DRIVER_CANCELLED_LATE' ({rows[i]['tripId']})")
                # TransitPlus habits (batch 2 only): a 0-mile completed trip and duplicate rows
                if vendor == "TRANSITPLUS":
                    cols = TP_TRIP_COLS
                    if at == ("TRANSITPLUS", "FL", 2):
                        i = rng.choice(completed)
                        rows[i]["distance_miles"] = "0.00"
                        defects.append(f"distance_miles 0.00 on completed trip {rows[i]['trip_id']} (warning only)")
                    if bn == 2:                                          # duplicate rows inside the file
                        for src in rng.sample(rows, 2):
                            dup = copy.deepcopy(src)
                            rows.insert(rng.randrange(len(rows) + 1), dup)
                            defects.append(f"duplicate row in file ({dup['trip_id']} leg {dup['leg_number']})")
                if vendor == "SWIFTRIDE":
                    cols = SWIFT_TRIP_COLS
                elif vendor == "MEDMOVE":
                    cols = MED_TRIP_COLS
                emit(b, sub, vendor, "trips", market, day, rows, defects, cols, trailer)

                # ---------------- invoices ----------------
                emit(b, "files", vendor, "invoices", market, day, fmt_invoices(vendor, inv), [])

                # ---------------- complaints ----------------
                emit(b, "files", vendor, "complaints", market, day, fmt_complaints(vendor, cmp_), [])

        if bn == 1:                                   # shared reference file, sent once
            fleet = []
            for vendor, vcfg in VENDORS.items():
                for vt in ["SEDAN", "WHEELCHAIR_VAN", "STRETCHER_VAN"]:
                    if vendor == "MEDMOVE" and vt == "STRETCHER_VAN":
                        continue
                    fleet.append({"vendor_code": vendor, "vendor_name": vcfg["name"], "vehicle_type": vt,
                                  "vehicle_count": rng.randint(4, 40), "markets_served": ";".join(vcfg["markets"])})
            key = f"reference/fleet/all/{day:%Y-%m-%d}/reference_fleet_all_{day:%Y%m%d}.csv"
            p = out_root / b["dir"] / "files" / key
            p.parent.mkdir(parents=True, exist_ok=True)
            with p.open("w", encoding="utf-8", newline="") as f:
                w = csv.DictWriter(f, fieldnames=list(fleet[0]), lineterminator="\n")
                w.writeheader(); w.writerows(fleet)
            manifest.append({"batch": 1, "upload_step": "files", "s3_key": key, "local_path": p.relative_to(HERE).as_posix(),
                             "vendor": "ALL", "feed": "fleet", "market": "ALL", "file_date": day.isoformat(),
                             "format": "CSV comma + header", "data_rows": len(fleet), "planted_defects": ""})

    # ---------------- manifests ----------------
    fields = list(manifest[0])
    def write_manifest(path, rows):
        with path.open("w", encoding="utf-8", newline="") as f:
            w = csv.DictWriter(f, fieldnames=fields, lineterminator="\n")
            w.writeheader(); w.writerows(rows)
    write_manifest(HERE / "manifest.csv", manifest)
    for b in BATCHES:
        write_manifest(out_root / b["dir"] / "manifest.csv", [m for m in manifest if m["batch"] == b["no"]])

    write_batch_doc(manifest, world.days)
    n_def = sum(1 for m in manifest if m["planted_defects"])
    print(f"Wrote {len(manifest)} files in {len(BATCHES)} batches ({n_def} with planted defects) -> {out_root}")
    for b in BATCHES:
        n = sum(1 for m in manifest if m["batch"] == b["no"])
        print(f"  {b['dir']:<34} {n:>3} files  {b['title']}")
    print(f"Batch guide -> {DOCS}")


def write_batch_doc(manifest, days):
    L = ["# RideLake test batches", "",
         "> Generated by `sample-data/generate_vendor_files.py`. Do not edit by hand; rerun the script instead.", "",
         "The sample data is split into **4 batches**. Each batch is one delivery day, so you can upload one batch, "
         "watch Snowpipe and the framework process it, check the results, and then move on to the next batch.", "",
         "| Batch | File date | Folder | Theme | Files |", "|---|---|---|---|---|"]
    for b, d in zip(BATCHES, days):
        n = sum(1 for m in manifest if m["batch"] == b["no"])
        L.append(f"| {b['no']} | {d.isoformat()} | `sample-data/batches/{b['dir']}/` | {b['title']} | {n} |")
    L += ["", "## Who sends what", "",
          "Every vendor sends **all three feeds (trips, invoices, complaints) for every market it serves**, every day. "
          "Only the file format differs by vendor. The fleet file is a single shared reference file in batch 1.", "",
          "| Vendor | Format | TX | FL | GA | OH | AZ |", "|---|---|---|---|---|---|---|"]
    for v, cfg in VENDORS.items():
        cells = ["trips · invoices · complaints" if m in cfg["markets"] else "&ndash;" for m in ["TX", "FL", "GA", "OH", "AZ"]]
        L.append(f"| **{cfg['name']}** (`{v}`) | {FORMAT_LABEL[v]}, `.{cfg['ext']}` | " + " | ".join(cells) + " |")
    L += ["", "Example: complaints for **TX** come from SwiftRide (CSV) and CareWheels (JSON); complaints for **FL** "
          "come from SwiftRide (CSV) and TransitPlus (CSV + trailer). The column layouts are in "
          "[VENDOR_FILE_FORMATS.md](VENDOR_FILE_FORMATS.md).", "",
          "## How to upload a batch", "",
          "```bash", "# from the project root, after the AWS stack is deployed (see RIDELAKE_GUIDE.md)",
          "python ridelake.py aws upload 1                # uploads batches/batch_01_*/files/",
          "python ridelake.py aws upload 4", "```", "",
          "Only the **contents** of `files/` are uploaded, to the root of the landing bucket, never the batch folder itself. That way the S3 paths match a real vendor delivery and each pipe finds its files. "
          "`manifest.csv` in each batch folder lists the files and the expected row counts.", ""]
    for b, d in zip(BATCHES, days):
        rows = [m for m in manifest if m["batch"] == b["no"]]
        L += [f"## Batch {b['no']}: {b['title']} ({d.isoformat()})", "", b["goal"], "", "**What you should see:**", ""]
        L += [f"- {e}" for e in b["expect"]] + [""]
        L += ["| Upload step | Vendor | Feed | Market | Rows | Planted defects |", "|---|---|---|---|---|---|"]
        order = {"files": 0, "late": 1, "resend": 2}
        for m in sorted(rows, key=lambda m: (order[m["upload_step"]], m["vendor"], m["feed"] != "trips", m["feed"], m["market"])):
            L.append(f"| {m['upload_step']} | {m['vendor']} | {m['feed']} | {m['market']} | {m['data_rows']} | "
                     f"{m['planted_defects'] or '&ndash;'} |")
        L.append("")
    DOCS.parent.mkdir(parents=True, exist_ok=True)
    DOCS.write_text("\n".join(L), encoding="utf-8")


if __name__ == "__main__":
    main()
