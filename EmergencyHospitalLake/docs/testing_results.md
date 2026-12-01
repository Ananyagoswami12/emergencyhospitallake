# Testing and Validation Checklist

Run commands from `C:\EmergencyHospitalLake` in PowerShell. The actual rows and KPIs must be taken from the generated files and executed database—not guessed in a report.

| Test | Command / query | Expected result and interpretation | Failure response |
|---|---|---|---|
| Python source preflight | `python .\scripts\generate_hospital_data.py --validate` | Prints counts after checking all five headers. | Regenerate with the same script; do not hand-edit columns. |
| Docker services | `docker compose ps` | Three services running; MinIO/Postgres show healthy. | Start Docker Desktop; check `docker compose logs postgres` or `minio`. |
| Raw bucket | `docker exec lake_mc mc ls local/raw` | Five CSV objects visible. | Re-run alias, bucket, then mirror command. |
| Source/staging counts | `SELECT COUNT(*) FROM stg_visits;` (repeat per staging table) | Equal corresponding source row counts after `COPY`. | Check header order and that staging was truncated once before load. |
| Duplicate visit detection | `SELECT * FROM etl_rejects WHERE rejection_reason LIKE '%Duplicate visit_id%';` | Intentional duplicates are visible as rejects. | Inspect source IDs; do not delete raw rows silently. |
| Timestamp validation | `SELECT * FROM etl_rejects WHERE rejection_reason LIKE '%before%';` | Controlled bad time ordering is rejected. | Check timestamp format `YYYY-MM-DD HH:MI:SS`. |
| Referential integrity | `SELECT * FROM etl_rejects WHERE rejection_reason LIKE '%reference%';` | Unknown department/patient examples are rejected. | Correct reference/master data then rerun ETL. |
| Bed validation | `SELECT * FROM etl_rejects WHERE source_dataset='bed_status';` | Impossible negative/over-capacity records are rejected. | Verify counts use staffed beds, not historical totals. |
| Warehouse load | `SELECT COUNT(*) FROM fact_ed_visit; SELECT COUNT(*) FROM fact_bed_snapshot;` | Both facts have non-zero accepted records and facts can be rerun without duplicates. | Execute schema then transform with `ON_ERROR_STOP`; read the SQL line reported. |
| Reject handling | `SELECT source_dataset, rejection_reason, COUNT(*) FROM etl_rejects WHERE run_id=(SELECT run_id FROM etl_runs WHERE status='SUCCESS' ORDER BY completed_at DESC LIMIT 1) GROUP BY 1,2;` | Reason-level summary is non-zero because source errors are intentional. | Confirm staging was loaded and `02_transform.sql` completed. |
| Analytics | `psql ... -f /sql/03_analytics.sql` | Queries and dashboard views execute without error. | Ensure transform committed successfully before analytics. |
| Browser dashboard | Open `http://127.0.0.1:8050` and compare KPI cards with `SELECT * FROM vw_dashboard_overview;` | Same values after refresh. | Confirm Docker is running and start `run_plotly_dashboard.ps1` with the correct database port. |
| Privacy | Inspect `patients.csv` | Only synthetic key and age band, no direct identifiers. | Remove prohibited fields before upload. |

## Evidence record template

After executing the pipeline, paste actual evidence (date, user, and query results) into the team submission:

```text
Run timestamp:
Docker status screenshot:
Raw object listing screenshot:
Staging row counts:
Fact row counts:
Latest ETL run ID:
Reject summary screenshot:
vw_dashboard_overview output:
Plotly browser dashboard screenshot:
```

## Executed local validation (2026-11-29)

The full one-command pipeline was executed successfully after building the local official-source MinIO and `mc` images. The host already had unrelated services on 9000 and 5432, so this validation used temporary host overrides `MINIO_API_PORT=9100`, `MINIO_CONSOLE_PORT=9101`, and `POSTGRES_HOST_PORT=55432`; internal Docker service addresses remained `minio:9000` and `postgres:5432`.

| Check | Observed result |
|---|---|
| Source/COPY rows | visits 858; triage 851; bed status 744; departments 8; patients 620. |
| Warehouse rows | `fact_ed_visit` 831; `fact_bed_snapshot` 740; departments 8; patients 620. |
| Rejections in completed run | 51 total, across visit/triage/bed validation rules; this includes one blank disposition. |
| Overview KPI view | 831 visits; average arrival-to-triage 30.91 min; average triage-to-provider 52.81 min; high-acuity 16.49%; latest occupancy 78.20%; latest available beds 60. |
| Analytics | `03_analytics.sql` completed successfully and created all four dashboard views. |
| Idempotent ETL rerun | Facts remained 831 visits and 740 bed snapshots; latest-run rejects remained 51. |

## Clean-start validation

Use the clean-start commands in the README only on this project. Then verify: services healthy → five raw objects → `COPY` counts match local source counts → transform prints a reject summary → both fact tables have rows → `03_analytics.sql` completes → Plotly KPI cards equal `vw_dashboard_overview`.
