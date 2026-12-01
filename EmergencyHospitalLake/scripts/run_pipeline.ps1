[CmdletBinding()]
param(
    [switch]$SkipBuild,
    [switch]$AppendStaging
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
Set-Location $projectRoot

function Invoke-Checked([string]$Command) {
    Write-Host "> $Command" -ForegroundColor Cyan
    Invoke-Expression $Command
    if ($LASTEXITCODE -ne 0) { throw "Command failed ($LASTEXITCODE): $Command" }
}

if (-not $SkipBuild) { Invoke-Checked 'python .\scripts\generate_hospital_data.py' }
Invoke-Checked 'docker compose up -d'
Invoke-Checked 'docker compose exec -T postgres pg_isready -U dw -d dw'
Invoke-Checked 'docker exec lake_mc mc alias set local http://minio:9000 admin admin12345'
Invoke-Checked 'docker exec lake_mc mc mb --ignore-existing local/raw'
Invoke-Checked 'docker exec lake_mc mc mirror --overwrite /data local/raw'
Invoke-Checked 'docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U dw -d dw -f /sql/01_schema.sql'
if (-not $AppendStaging) { Invoke-Checked 'docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U dw -d dw -c "TRUNCATE stg_visits, stg_triage, stg_bed_status, stg_departments, stg_patients;"' }
Invoke-Checked 'docker exec lake_mc mc cat local/raw/visits.csv | docker exec -i dw_postgres psql -v ON_ERROR_STOP=1 -U dw -d dw -c "COPY stg_visits FROM STDIN CSV HEADER"'
Invoke-Checked 'docker exec lake_mc mc cat local/raw/triage.csv | docker exec -i dw_postgres psql -v ON_ERROR_STOP=1 -U dw -d dw -c "COPY stg_triage FROM STDIN CSV HEADER"'
Invoke-Checked 'docker exec lake_mc mc cat local/raw/bed_status.csv | docker exec -i dw_postgres psql -v ON_ERROR_STOP=1 -U dw -d dw -c "COPY stg_bed_status FROM STDIN CSV HEADER"'
Invoke-Checked 'docker exec lake_mc mc cat local/raw/departments.csv | docker exec -i dw_postgres psql -v ON_ERROR_STOP=1 -U dw -d dw -c "COPY stg_departments FROM STDIN CSV HEADER"'
Invoke-Checked 'docker exec lake_mc mc cat local/raw/patients.csv | docker exec -i dw_postgres psql -v ON_ERROR_STOP=1 -U dw -d dw -c "COPY stg_patients FROM STDIN CSV HEADER"'
Invoke-Checked 'docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U dw -d dw -f /sql/02_transform.sql'
Invoke-Checked 'docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U dw -d dw -f /sql/03_analytics.sql'
$consolePort = if ($env:MINIO_CONSOLE_PORT) { $env:MINIO_CONSOLE_PORT } else { '9001' }
$postgresPort = if ($env:POSTGRES_HOST_PORT) { $env:POSTGRES_HOST_PORT } else { '5432' }
Write-Host "Pipeline completed. Open http://localhost:$consolePort for MinIO. Start Plotly with .\scripts\run_plotly_dashboard.ps1 -DbPort $postgresPort." -ForegroundColor Green
