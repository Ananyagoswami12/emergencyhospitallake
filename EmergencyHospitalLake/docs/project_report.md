# Project Report — Emergency & Hospital Resource Intelligence

## Executive summary

This MVP provides an end-to-end local pipeline for synthetic emergency-department and hospital-resource information. Raw CSV records are generated deterministically, placed in a MinIO data lake, streamed into PostgreSQL staging, validated and transformed with SQL, and presented through analytical queries and a Plotly/Dash browser dashboard. The emphasis is reproducibility, traceability, and operational visibility within a five-day two-member project.

## Problem and solution

Emergency operations need visibility of arrival patterns, waits, workload, and capacity. Disconnected files make it hard to compare these measures consistently. The solution separates raw data from cleaned warehouse data, records why source records were rejected, and gives one definition of every dashboard KPI. It is not a clinical decision-support system.

## Implementation summary

- Docker Compose starts MinIO, a persistent MinIO Client, and PostgreSQL.
- The `raw` bucket keeps source CSV files unmodified.
- `COPY FROM STDIN` loads text staging fields from `mc cat` streams.
- SQL functions safely parse timestamps/integers instead of allowing malformed text to stop inspection.
- ETL normalises casing/spaces, validates keys/times/bed counts, records rejects, and atomically rebuilds a small star schema.
- SQL views make the Plotly/Dash dashboard use warehouse data rather than source CSVs.

## Data-quality handling

Examples are intentionally embedded in source data: duplicate visit/triage IDs, unknown references, timestamp parsing/order errors, an invalid triage level, missing optional departures, casing/space variations, and impossible bed counts. They remain visible in raw/staging layers. `etl_rejects` saves a dataset, identifier, reason, raw JSON, timestamp, and ETL run ID so reviewers can reconcile lower fact counts with source counts.

## Evaluation approach

The project is accepted only when Docker health checks pass; raw bucket files are present; each `COPY` count matches the source file; both fact tables load; rejection rules have evidence; all analytics execute; and dashboard KPI cards equal warehouse SQL values. The actual evidence, screenshots, and executed row counts belong in the team’s final submission, as instructed in `testing_results.md`.

## Limitations and future work

This is local batch reporting with synthetic data and full-rebuild transforms. Future work could introduce governed real data only with formal approval, role-based access, secret management, incremental loading, orchestration, CI data tests, monitored backups, and carefully approved operational alerting. None should make clinical recommendations from these metrics.
