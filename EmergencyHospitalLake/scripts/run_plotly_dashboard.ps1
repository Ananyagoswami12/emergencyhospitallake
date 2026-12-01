[CmdletBinding()]
param(
    [int]$DbPort = 5432,
    [int]$DashboardPort = 8050,
    [switch]$Install
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$venvPath = Join-Path $projectRoot 'dashboard\.venv'
$pythonPath = Join-Path $venvPath 'Scripts\python.exe'
Set-Location $projectRoot

if (-not (Test-Path -LiteralPath $pythonPath)) {
    Write-Host 'Creating dashboard virtual environment...' -ForegroundColor Cyan
    python -m venv $venvPath
    $Install = $true
}

if ($Install) {
    Write-Host 'Installing Plotly dashboard dependencies...' -ForegroundColor Cyan
    & $pythonPath -m pip install --upgrade pip
    & $pythonPath -m pip install -r .\dashboard\requirements.txt
}

$env:DB_HOST = 'localhost'
$env:DB_PORT = "$DbPort"
$env:DASH_PORT = "$DashboardPort"
Write-Host "Opening Plotly dashboard at http://127.0.0.1:$DashboardPort" -ForegroundColor Green
& $pythonPath .\dashboard\plotly_dashboard.py
