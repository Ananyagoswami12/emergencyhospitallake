# Data Dictionary

## Raw source files

| File / field | Type in source | Meaning and rules |
|---|---|---|
| `visits.visit_id` | text | Emergency visit business ID; required and unique after trim/upper-case. |
| `visits.patient_key` | text | Synthetic, non-identifying reference; must exist in `patients`. |
| `visits.arrival_ts` | timestamp text | Required arrival time. |
| `visits.department_id` | text | Required code; must exist in `departments`. |
| `visits.disposition` | text | `DISCHARGED`, `ADMITTED`, or `TRANSFERRED`; case/space standardised. |
| `visits.departure_ts` | timestamp text | Optional; if supplied, cannot be before arrival. |
| `triage.visit_id` | text | Required link to accepted visit. |
| `triage.triage_level` | integer text | Configured demo levels 1–5; 1 is highest acuity. |
| `triage.triage_ts` | timestamp text | Required; cannot precede arrival. |
| `triage.provider_start_ts` | timestamp text | Required; cannot precede triage. |
| `bed_status.snapshot_ts` | timestamp text | Required recorded-capacity moment. |
| `bed_status.department_id` | text | Required valid department code. |
| `bed_status.occupied_beds` | integer text | Must be 0 through staffed capacity. |
| `bed_status.available_beds` | integer text | Must be 0 through staffed capacity. |
| `bed_status.staffed_beds` | integer text | Must be positive. |
| `departments.department_*` | text | Department business code/name/type; trim and casing standardised. |
| `patients.patient_key`, `age_band` | text | Synthetic key and one of five age bands; no personal identity. |

## Warehouse tables

| Table | Grain / key | Purpose |
|---|---|---|
| `dim_date` | `date_key` = `YYYYMMDD` | Calendar attributes for arrivals/snapshots. |
| `dim_department` | surrogate `department_key`; unique business `department_id` | Standardised operational area. |
| `dim_patient` | synthetic `patient_key` | Optional privacy-minimised age-band analysis. |
| `fact_ed_visit` | one accepted visit | Arrival, triage/provider/departure timestamps and intervals. |
| `fact_bed_snapshot` | department + snapshot timestamp | Historical bed availability and occupancy. |
| `etl_rejects` | one rejected source row/reason/run | Traceability for excluded bad records. |
| `etl_runs` | one ETL execution | Run status and time. |

## Metric definitions

| Metric | Definition |
|---|---|
| Arrival-to-triage | `triage_ts - arrival_ts`, in minutes. |
| Triage-to-provider | `provider_start_ts - triage_ts`, in minutes. |
| ED length of stay | `departure_ts - arrival_ts`, only when departure exists. |
| Bed occupancy % | `occupied_beds / staffed_beds * 100`; denominator cannot be zero. |
| Latest availability | Sum of `available_beds` from each department's latest snapshot only. |
| High-acuity % | Percentage of accepted visits whose configured triage level is 1 or 2. |
