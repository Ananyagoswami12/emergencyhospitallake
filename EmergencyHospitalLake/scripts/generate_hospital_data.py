#!/usr/bin/env python3
"""Generate deterministic, synthetic (non-identifying) hospital-source CSV files."""
from __future__ import annotations

import argparse
import csv
import json
import random
from collections import Counter
from datetime import datetime, timedelta
from pathlib import Path

SEED = 20261129
VISIT_COUNT = 850
DATE_START = datetime(2026, 10, 1)
AGE_BANDS = ["0-17", "18-34", "35-49", "50-64", "65+"]
DEPARTMENTS = [
    ("ED01", "Emergency Department", "ED"),
    ("OBS01", "Observation Unit", "OBSERVATION"),
    ("MED01", "General Medicine", "INPATIENT"),
    ("SUR01", "Surgery", "INPATIENT"),
    ("PED01", "Pediatrics", "ED"),
    ("CAR01", "Cardiology", "INPATIENT"),
    ("ORT01", "Orthopedics", "INPATIENT"),
    ("ICU01", "Intensive Care Unit", "CRITICAL_CARE"),
]


def write_csv(path: Path, header: list[str], rows: list[dict[str, str]]) -> None:
    with path.open("w", newline="", encoding="utf-8") as file:
        writer = csv.DictWriter(file, fieldnames=header)
        writer.writeheader()
        writer.writerows(rows)


def iso(value: datetime | None) -> str:
    return value.strftime("%Y-%m-%d %H:%M:%S") if value else ""


def generate(output_dir: Path) -> dict[str, int]:
    random.seed(SEED)
    output_dir.mkdir(parents=True, exist_ok=True)

    department_rows = []
    for index, (department_id, name, department_type) in enumerate(DEPARTMENTS):
        # Intentional harmless presentation messiness for ETL standardisation.
        displayed_name = f" {name.lower()} " if index % 3 == 0 else name
        displayed_type = department_type.lower() if index % 2 == 0 else f" {department_type} "
        department_rows.append({
            "department_id": department_id,
            "department_name": displayed_name,
            "department_type": displayed_type,
        })

    patients = [
        {"patient_key": f"P{number:05d}", "age_band": random.choices(AGE_BANDS, [12, 25, 23, 22, 18])[0]}
        for number in range(1, 621)
    ]

    visits: list[dict[str, str]] = []
    triage: list[dict[str, str]] = []
    department_ids = [department[0] for department in DEPARTMENTS]
    peak_hours = [9, 10, 11, 16, 17, 18, 19, 20]
    base_by_id: dict[str, dict[str, str]] = {}
    for number in range(1, VISIT_COUNT + 1):
        day_offset = random.randrange(31)
        hour = random.choice(peak_hours) if random.random() < 0.62 else random.randrange(24)
        arrival = DATE_START + timedelta(days=day_offset, hours=hour, minutes=random.randrange(60), seconds=random.randrange(60))
        department_id = random.choices(department_ids, [30, 12, 15, 10, 12, 8, 7, 6])[0]
        disposition = random.choices(["DISCHARGED", "ADMITTED", "TRANSFERRED"], [65, 28, 7])[0]
        triage_level = random.choices(["1", "2", "3", "4", "5"], [4, 12, 34, 34, 16])[0]
        triage_minutes = max(2, int(random.gauss(18 + int(triage_level) * 4, 9)))
        provider_minutes = max(3, int(random.gauss(28 + int(triage_level) * 7, 18)))
        triage_time = arrival + timedelta(minutes=triage_minutes)
        provider_time = triage_time + timedelta(minutes=provider_minutes)
        length_of_stay = max(55, int(random.gauss(220, 90)))
        departure = arrival + timedelta(minutes=length_of_stay)
        visit = {
            "visit_id": f"V{number:05d}",
            "patient_key": f"P{random.randrange(1, 621):05d}",
            "arrival_ts": iso(arrival),
            "department_id": department_id,
            "disposition": f" {disposition.lower()} " if number % 37 == 0 else disposition,
            "departure_ts": "" if number % 29 == 0 else iso(departure),
        }
        visits.append(visit)
        base_by_id[visit["visit_id"]] = visit
        triage.append({
            "visit_id": visit["visit_id"],
            "triage_level": triage_level,
            "triage_ts": iso(triage_time),
            "provider_start_ts": "" if number % 83 == 0 else iso(provider_time),
        })

    # Controlled bad source records exercise documented data-quality rules.
    visits[4]["department_id"] = "UNKNOWN"
    visits[17]["arrival_ts"] = "not-a-timestamp"
    visits[33]["departure_ts"] = "2026-09-01 08:00:00"
    visits[48]["patient_key"] = "P99999"
    visits[64]["disposition"] = ""
    for duplicate_number in [75, 143, 218, 319, 412, 509, 638, 777]:
        copied = dict(visits[duplicate_number - 1])
        copied["arrival_ts"] = iso(datetime.strptime(copied["arrival_ts"], "%Y-%m-%d %H:%M:%S") + timedelta(minutes=3))
        visits.append(copied)
    triage[7]["triage_level"] = "9"
    triage[20]["triage_ts"] = "2026-09-01 00:00:00"
    triage[39]["provider_start_ts"] = "2026-09-01 00:00:00"
    triage[55]["triage_ts"] = "not-a-timestamp"
    triage.append(dict(triage[120]))  # duplicate triage source record

    bed_status: list[dict[str, str]] = []
    capacity = {"ED01": 42, "OBS01": 28, "MED01": 64, "SUR01": 42, "PED01": 30, "CAR01": 34, "ORT01": 31, "ICU01": 18}
    for day_offset in range(31):
        for snapshot_hour in [0, 8, 16]:
            snapshot = DATE_START + timedelta(days=day_offset, hours=snapshot_hour)
            for department_id in department_ids:
                staffed = capacity[department_id]
                busy_bias = 0.80 if snapshot_hour in [8, 16] else 0.66
                occupied = min(staffed, max(0, int(random.gauss(staffed * busy_bias, 3))))
                available = max(0, staffed - occupied - random.choice([0, 0, 0, 1]))
                bed_status.append({
                    "snapshot_ts": iso(snapshot),
                    "department_id": f" {department_id.lower()} " if random.random() < 0.08 else department_id,
                    "occupied_beds": str(occupied),
                    "available_beds": str(available),
                    "staffed_beds": str(staffed),
                })
    bed_status[6]["occupied_beds"] = "-1"
    bed_status[19]["available_beds"] = "999"
    bed_status[31]["department_id"] = "UNKNOWN"
    bed_status[52]["snapshot_ts"] = "not-a-timestamp"

    write_csv(output_dir / "departments.csv", ["department_id", "department_name", "department_type"], department_rows)
    write_csv(output_dir / "patients.csv", ["patient_key", "age_band"], patients)
    write_csv(output_dir / "visits.csv", ["visit_id", "patient_key", "arrival_ts", "department_id", "disposition", "departure_ts"], visits)
    write_csv(output_dir / "triage.csv", ["visit_id", "triage_level", "triage_ts", "provider_start_ts"], triage)
    write_csv(output_dir / "bed_status.csv", ["snapshot_ts", "department_id", "occupied_beds", "available_beds", "staffed_beds"], bed_status)

    manifest = {"seed": SEED, "source_rows_including_header": {name: count + 1 for name, count in {
        "departments.csv": len(department_rows), "patients.csv": len(patients), "visits.csv": len(visits),
        "triage.csv": len(triage), "bed_status.csv": len(bed_status),
    }.items()}}
    (output_dir / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    return {name: count - 1 for name, count in manifest["source_rows_including_header"].items()}


def validate(output_dir: Path) -> dict[str, int]:
    expected = {
        "visits.csv": ["visit_id", "patient_key", "arrival_ts", "department_id", "disposition", "departure_ts"],
        "triage.csv": ["visit_id", "triage_level", "triage_ts", "provider_start_ts"],
        "bed_status.csv": ["snapshot_ts", "department_id", "occupied_beds", "available_beds", "staffed_beds"],
        "departments.csv": ["department_id", "department_name", "department_type"],
        "patients.csv": ["patient_key", "age_band"],
    }
    counts = {}
    for name, header in expected.items():
        with (output_dir / name).open(newline="", encoding="utf-8") as file:
            reader = csv.reader(file)
            actual_header = next(reader)
            if actual_header != header:
                raise ValueError(f"{name} header mismatch: {actual_header}")
            counts[name] = sum(1 for _ in reader)
    return counts


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", type=Path, default=Path(__file__).resolve().parents[1] / "data")
    parser.add_argument("--validate", action="store_true", help="Validate existing files instead of rewriting them")
    args = parser.parse_args()
    results = validate(args.output) if args.validate else generate(args.output)
    print(json.dumps(results, indent=2, sort_keys=True))
