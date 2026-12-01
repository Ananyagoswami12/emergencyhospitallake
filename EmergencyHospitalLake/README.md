# Emergency & Hospital Resource Intelligence

A local, reproducible data-engineering MVP for operational hospital-resource visibility. It uses **synthetic, non-identifying data** only. It is designed for a two-student team and intentionally avoids Kafka, Spark, Hadoop, Kubernetes, and cloud dependencies.

> Scope note: this project supports descriptive operations reporting. It must not be used for treatment, diagnosis, or live triage decisions.

## Architecture

```text
Synthetic CSV generator
        │
        ▼
data/*.csv ──mc mirror──► MinIO bucket: raw
                                │ mc cat
                                ▼
                       PostgreSQL staging (text/raw)
                                │ 02_transform.sql
                                ▼
                   Reject audit + star-schema warehouse
                                │
                ┌───────────────┴────────────────┐
                ▼                                ▼
       03_analytics.sql                  Plotly/Dash web dashboard
       reproducible SQL KPIs             browser analytics and visualisations
```

The two fact-table grains are deliberately simple:

- `fact_ed_visit`: one accepted, de-duplicated ED visit with one valid triage record.
- `fact_bed_snapshot`: one accepted department bed observation at one timestamp.

Arrival-to-triage, triage-to-provider, and ED length of stay are separate fields. “Current” beds always mean each department's latest snapshot, never a sum across history.

## Tools

| Tool | Purpose |
|---|---|
| Docker Desktop / Compose | Starts the local stack reproducibly. |
| MinIO | Stores immutable source CSVs in the `raw` data-lake bucket. |
| MinIO Client (`mc`) | Creates the bucket, uploads, inspects, and streams CSVs. |
| PostgreSQL 16 | Staging, data quality, star schema, KPI queries, and dashboard source. |
| SQL | Performs the actual ETL; Python does not replace SQL transformations. |
| Python 3 | Deterministically generates and preflights synthetic CSVs. |
| Plotly + Dash | Local browser dashboard built from validated PostgreSQL views. |
| PowerShell | Runs the commands on Windows. |

## Project structure

```text
EmergencyHospitalLake/
├── data/                         # Generated source CSVs and manifest.json
├── sql/
│   ├── 01_schema.sql              # Raw staging, dimensions, facts, audit tables
│   ├── 02_transform.sql           # Rerunnable validation and ETL
│   └── 03_analytics.sql           # KPI queries plus dashboard views
├── dashboard/
│   ├── plotly_dashboard.py         # Interactive browser dashboard
│   ├── requirements.txt            # Plotly/Dash dependencies
│   ├── assets/styles.css           # Dashboard styling
│   └── dashboard_documentation.md # Browser dashboard run guide
├── docs/
│   ├── architecture.md
│   ├── data_dictionary.md
│   ├── testing_results.md
│   ├── project_report.md
│   ├── presentation_outline.md
│   └── demo_script.md
├── scripts/
│   ├── generate_hospital_data.py
│   └── run_pipeline.ps1
├── docker/
│   ├── minio.Dockerfile           # Local build of official MinIO source
│   └── mc.Dockerfile              # Local build of official MinIO Client source
├── docker-compose.yml
├── .env                           # Local-only demo credentials; ignored by Git
├── .gitignore
└── README.md
```

## Dataset and quality design

`scripts/generate_hospital_data.py` uses a fixed seed (`20261129`) so the data can be recreated exactly. It creates 858 visit rows (including eight intentional duplicate IDs), 851 triage rows, 744 bed snapshots, 8 departments, and 620 synthetic age-band-only patient records.

It intentionally includes controlled quality issues: spaces and casing differences, duplicate visit/triage records, bad IDs, invalid timestamps, invalid triage levels, negative/invalid timing examples, missing optional departures, invalid department references, and impossible bed counts. No names, contact details, addresses, or medical histories are generated.

See [data_dictionary.md](docs/data_dictionary.md) for field-level definitions and [testing_results.md](docs/testing_results.md) for rules and checks.

## Prerequisites

Install and start:

- Docker Desktop (Linux containers enabled) with at least 4 GB memory available.
- Python 3.10+ available as `python` in PowerShell.
- No Power BI installation is required; the dashboard uses Python, Plotly, and Dash.
- PowerShell 5+ or PowerShell 7.

Ports `5432`, `9000`, and `9001` are the defaults. If another local project already owns any of them, change only `POSTGRES_HOST_PORT`, `MINIO_API_PORT`, or `MINIO_CONSOLE_PORT` in `.env` (for example to `55432`, `9100`, and `9101`). The containers still use PostgreSQL `5432` and MinIO `9000` internally; pass the changed host PostgreSQL port to the Plotly startup script.

## Phase 1 — Generate data and start the local infrastructure

**Objective:** create reproducible files and run MinIO/PostgreSQL.  
**Owner:** Member A generates/reviews data; Member B owns Docker.  
**Dependency:** Docker Desktop must be running.

Open **PowerShell** and execute exactly:

```powershell
Set-Location C:\EmergencyHospitalLake
python .\scripts\generate_hospital_data.py
python .\scripts\generate_hospital_data.py --validate
docker compose pull postgres
docker compose build minio mc
docker compose up -d
docker compose ps
```

Expected: the generator prints source-row counts; validation prints the same counts; the first local MinIO/Client source build may take several minutes; `docker compose ps` then shows `lake_minio`, `lake_mc`, and `dw_postgres` as running, with `minio` and `postgres` healthy. If `python` is not found, install Python and reopen PowerShell. If Docker cannot connect, start Docker Desktop and wait until it reports “Engine running.”

Why `build` instead of `docker compose pull` for MinIO? The previously documented `minio/minio` and `minio/mc` Docker Hub images are no longer anonymously pullable. These two small Dockerfiles compile the official tagged sources locally, retaining MinIO and `mc` as the project infrastructure without relying on an unavailable third-party image. PostgreSQL is still pulled normally.

Checklist: data files exist in `data`; manifest is present; three containers are running. Successful completion means `http://localhost:9001` opens the MinIO console. Do not proceed until PostgreSQL is healthy.

## Phase 2 — Load the raw Data Lake and create schema

**Objective:** make `raw` in MinIO and create empty database tables.  
**Owner:** Member B; Member A verifies source filenames.  
**Dependency:** Phase 1.

```powershell
Set-Location C:\EmergencyHospitalLake
docker exec lake_mc mc alias set local http://minio:9000 admin admin12345
docker exec lake_mc mc mb --ignore-existing local/raw
docker exec lake_mc mc mirror --overwrite /data local/raw
docker exec lake_mc mc ls local/raw
docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U dw -d dw -f /sql/01_schema.sql
```

Expected: `mc ls` lists `bed_status.csv`, `departments.csv`, `patients.csv`, `triage.csv`, and `visits.csv`. `psql` reports `CREATE TABLE`, `CREATE INDEX`, or `NOTICE ... already exists` on reruns. The alias must use `http://minio:9000`, not `localhost`, because it runs inside the Docker network. `--ignore-existing` makes bucket creation rerunnable.

If `mc mirror` reports permission errors, rerun the alias command and check the `.env` MinIO credentials. If a table fails because a previous edit left incompatible objects, use a fresh Docker volume only for a deliberate clean-start test; ordinary shutdown is `docker compose down` and preserves volumes.

## Phase 3 — Stream MinIO files to PostgreSQL staging, transform, validate

**Objective:** load raw text unchanged, then rebuild dimensions/facts and record rejects.  
**Owner:** Member B implements; Member A reviews rejected records and KPI definitions.  
**Dependency:** Phase 2.

For a normal repeatable run, clear staging first, then use `COPY FROM STDIN` directly from MinIO:

```powershell
docker compose exec -T postgres psql -U dw -d dw -c "TRUNCATE stg_visits, stg_triage, stg_bed_status, stg_departments, stg_patients;"
docker exec lake_mc mc cat local/raw/visits.csv | docker exec -i dw_postgres psql -v ON_ERROR_STOP=1 -U dw -d dw -c "COPY stg_visits FROM STDIN CSV HEADER"
docker exec lake_mc mc cat local/raw/triage.csv | docker exec -i dw_postgres psql -v ON_ERROR_STOP=1 -U dw -d dw -c "COPY stg_triage FROM STDIN CSV HEADER"
docker exec lake_mc mc cat local/raw/bed_status.csv | docker exec -i dw_postgres psql -v ON_ERROR_STOP=1 -U dw -d dw -c "COPY stg_bed_status FROM STDIN CSV HEADER"
docker exec lake_mc mc cat local/raw/departments.csv | docker exec -i dw_postgres psql -v ON_ERROR_STOP=1 -U dw -d dw -c "COPY stg_departments FROM STDIN CSV HEADER"
docker exec lake_mc mc cat local/raw/patients.csv | docker exec -i dw_postgres psql -v ON_ERROR_STOP=1 -U dw -d dw -c "COPY stg_patients FROM STDIN CSV HEADER"
docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U dw -d dw -f /sql/02_transform.sql
```

`COPY n` must match the generated row count for each source. `02_transform.sql` prints staging counts, warehouse counts, and a reason-level reject summary. It preserves all source rows in staging and appends an audit record per bad row/run; it atomically truncates and rebuilds only warehouse tables so facts never duplicate on rerun. The normal ingestion convention is **truncate and reload staging**, not incremental loading.

Quick verification:

```powershell
docker compose exec -T postgres psql -U dw -d dw -c "SELECT COUNT(*) AS stg_visits FROM stg_visits; SELECT COUNT(*) AS fact_ed_visits FROM fact_ed_visit; SELECT source_dataset, COUNT(*) FROM etl_rejects WHERE run_id=(SELECT run_id FROM etl_runs WHERE status='SUCCESS' ORDER BY completed_at DESC LIMIT 1) GROUP BY source_dataset ORDER BY source_dataset;"
```

If `COPY` fails, run `docker exec lake_mc mc ls local/raw` and compare CSV header order with the relevant `stg_*` table. If transform fails, keep staging unchanged and run the failing SQL through `psql -v ON_ERROR_STOP=1`; the displayed line is the exact problem location.

## Phase 4 — Run analytics and build dashboard

**Objective:** create reporting views, verify SQL KPIs, then start the Plotly web dashboard.  
**Owner:** Member A leads dashboard; Member B validates values against SQL.  
**Dependency:** Phase 3.

```powershell
docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U dw -d dw -f /sql/03_analytics.sql
docker compose exec -T postgres psql -U dw -d dw -c "SELECT * FROM vw_dashboard_overview;"
```

The analytics script outputs daily/hourly inflow, average/median/P90 waits, triage mix, workload, latest beds, historical occupancy, reject reconciliation, and descriptive capacity signals. It defines high acuity as demo triage levels 1–2; change both SQL comments and dashboard labels if your class adopts another rule.

Start the browser dashboard in a second VS Code or PowerShell terminal:

```powershell
.\scripts\run_plotly_dashboard.ps1 -Install -DbPort 55432
```

Open `http://127.0.0.1:8050`. Use [dashboard_documentation.md](dashboard/dashboard_documentation.md) for the exact commands. Successful completion means its KPI cards agree with `vw_dashboard_overview`.

## One-command path and clean-start test

From PowerShell:

```powershell
Set-Location C:\EmergencyHospitalLake
Set-ExecutionPolicy -Scope Process Bypass
.\scripts\run_pipeline.ps1
```

The script generates sources, starts services, uploads them, builds schema, clears/reloads staging, transforms, and runs analytics. Add `-SkipBuild` to keep existing CSV files. `-AppendStaging` is only for a deliberate duplicate-detection demo, not normal operation.

For a clean-start demonstration, first preserve no important local work, then run:

```powershell
docker compose down -v
Remove-Item -Recurse -Force .\data\*.csv, .\data\manifest.json
.\scripts\run_pipeline.ps1
```

This removes only the named project’s Docker volumes and generated synthetic files; it never removes arbitrary Docker data or the project source. Verify with the Phase 3 query and `SELECT * FROM vw_dashboard_overview;`.

## Five-day plan and team allocation

| Day | Member A — data, dashboard, documentation | Member B — infrastructure, lake, database, ETL | Joint exit check |
|---|---|---|---|
| 1 | Review data/KPIs; generate CSVs; start dictionary | Create folders and Compose; start services | Data and containers validate |
| 2 | Inspect quality cases; define metric labels | Create bucket/upload; execute schema | Objects and MinIO files exist |
| 3 | Review rejects; draft dashboard layout | Load staging; execute ETL | Source/fact reconciliation understood |
| 4 | Build/report dashboard | Execute analytics; reconcile cards | SQL and dashboard numbers agree |
| 5 | README/report/slides/demo practice | Run clean-start and capture evidence | Both can explain every layer |

There are exactly two workstreams. Both members agree the CSV contract before modifying columns, jointly test each layer, and can explain limitations.

## Screenshots to capture for the submission

1. `docker compose ps` with healthy containers.
2. MinIO Console → `raw` bucket listing five CSVs.
3. `SELECT * FROM stg_visits LIMIT 5;` and row counts.
4. `SELECT * FROM dim_department;` plus sample fact rows.
5. ETL console output with reason-level rejects.
6. `vw_dashboard_overview` output and a core analytics result.
7. The Plotly dashboard in a browser, with date and department filters visible.

## Limitations and safe extensions

This is a batch local MVP with synthetic data, full-rebuild warehouse loading, no SSO/role model, and no clinical decision logic. Reasonable next steps are parameterising credentials with a secret manager, scheduled loads, incremental watermarks, test automation in CI, role-based access, additional provenance columns, and an approved production data-governance review.

Detailed architecture, data dictionary, test plan, report, presentation outline, and a 5–7 minute spoken demo are in [docs](docs/).
