# Architecture and Data Flow

## Simple flow

```text
generate_hospital_data.py → CSV source files → MinIO raw bucket
→ mc cat stream → PostgreSQL stg_* text tables → SQL validation/reject audit
→ dim_* and fact_* star schema → SQL views/Plotly-Dash browser dashboard
```

## Responsibilities of each layer

| Layer | Implementation | Why it exists |
|---|---|---|
| Source | Deterministic synthetic CSV files | Enables repeatable, privacy-safe demos. |
| Lake | MinIO bucket `raw` (built from official tagged source) | Keeps original file copies separate from transformed data. |
| Extraction | `mc cat` piped to PostgreSQL `COPY FROM STDIN` | Moves the exact lake object without a manual download step. |
| Staging | Text-only `stg_*` tables | Preserves malformed raw values long enough to audit them. |
| Quality/ETL | `02_transform.sql` | Standardises fields, rejects invalid records, and calculates measures. |
| Warehouse | Date/department/patient dimensions plus two facts | Gives a small, clear star schema for analysis. |
| Analytics | `03_analytics.sql`, dashboard views, and Plotly-Dash | Supplies agreed operational definitions to SQL and the browser dashboard. |

## ETL acceptance rules

The configured triage demonstration scale is integer 1 (highest acuity) through 5 (lowest). It is not a universal clinical scale. A visit fact requires a unique source visit, valid patient and department references, a valid arrival/disposition/departure order, and exactly one valid triage record. A bed fact needs one valid department/timestamp/capacity combination. Bad records remain in staging and are written to `etl_rejects` with raw JSON and a reason.

The ETL writes `etl_runs`; the normal pipeline truncates/reloads staging from the current raw objects and rebuilds only dimension/fact data in one transaction. Therefore reruns do not duplicate facts, while audit history remains available by run ID.

## Table relationship sketch

```text
dim_date       dim_department       dim_patient
    │                  │                 │
    ├──── fact_ed_visit ──────────────────┘
    │                  │
    └──── fact_bed_snapshot

stg_* ── 02_transform.sql ──► etl_rejects + etl_runs
```

`fact_ed_visit` uses the arrival date key. `fact_bed_snapshot` uses the snapshot date key. Latest capacity is calculated with a row-number per department; historical snapshots are never added together as current capacity.
