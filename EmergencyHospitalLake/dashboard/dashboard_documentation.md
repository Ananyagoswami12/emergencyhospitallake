# Plotly Analytics Dashboard

The final presentation layer is a local Plotly/Dash web dashboard, not Power BI. It reads the PostgreSQL warehouse views created by `sql/03_analytics.sql` and opens in any modern browser.

## Files

| File | Role |
|---|---|
| `plotly_dashboard.py` | Dash application, PostgreSQL queries, filters, KPI calculations, and Plotly figures. |
| `requirements.txt` | Dashboard Python dependencies. |
| `assets/styles.css` | Responsive visual styling for the browser dashboard. |
| `../scripts/run_plotly_dashboard.ps1` | Creates a virtual environment, optionally installs dependencies, and starts the server. |

## Start in VS Code

1. Open the project folder `C:\EmergencyHospitalLake` in VS Code.
2. Choose **Terminal → New Terminal**.
3. Run the complete data pipeline once. This starts Docker, MinIO, PostgreSQL, ingestion, ETL, and analytical views:

```powershell
Set-Location C:\EmergencyHospitalLake
Set-ExecutionPolicy -Scope Process Bypass

# Use 55432 only if another PostgreSQL project already owns port 5432.
$env:MINIO_API_PORT='9100'
$env:MINIO_CONSOLE_PORT='9101'
$env:POSTGRES_HOST_PORT='55432'
.\scripts\run_pipeline.ps1
```

4. Open a second VS Code terminal and start the dashboard:

```powershell
Set-Location C:\EmergencyHospitalLake
Set-ExecutionPolicy -Scope Process Bypass
.\scripts\run_plotly_dashboard.ps1 -Install -DbPort 55432
```

5. Open [http://127.0.0.1:8050](http://127.0.0.1:8050).

On computers where PostgreSQL is available on the normal port, omit `-DbPort 55432`; the script defaults to 5432.

## Dashboard behaviour

The dashboard queries the database when the page opens, filters change, or **Refresh data** is selected. It does not read raw CSVs directly.

| Component | Data source | Function |
|---|---|---|
| Date and department filters | `vw_dashboard_ed_visits` | Restrict visits and bed snapshot visuals to the selected operational context. |
| KPI cards | Valid ED facts and the latest selected bed snapshot per department | Total visits, two wait intervals, configured high-acuity %, occupancy, and available beds. |
| Daily and hourly arrivals | `vw_dashboard_ed_visits` | Identifies inflow trends and peak hours. |
| Department waits | `vw_dashboard_ed_visits` | Compares arrival-to-triage and triage-to-provider intervals. |
| Triage distribution | `vw_dashboard_ed_visits` | Displays visits by configured triage level. |
| Workload heatmap | `vw_dashboard_ed_visits` | Shows department volume by arrival hour. |
| Bed charts | `vw_dashboard_bed_history` | Shows historical occupancy and the latest snapshot per department in the chosen date range. |
| Quality table | `etl_rejects` and `etl_runs` | Shows reject reasons from the latest successful ETL run. |

## Metric integrity rules

- High acuity means configured triage levels 1–2 for this demonstration only.
- Arrival-to-triage, triage-to-provider, and total ED length of stay are separate measures.
- Current beds are the latest snapshot per department. Historical bed snapshots are never summed to claim current availability.
- The 85% line is a reporting threshold used to highlight utilisation, not a clinical treatment rule.
- All data is synthetic and the dashboard supports operational reporting only.

## Stop the dashboard

Return to the terminal where it runs and press `Ctrl+C`. The dashboard server stops; Docker data services continue unless you separately run `docker compose down`.
