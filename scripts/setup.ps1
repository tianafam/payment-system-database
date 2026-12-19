# Run from repository root in PowerShell with Docker Desktop running.
$ErrorActionPreference = 'Stop'
docker compose up -d
if ($LASTEXITCODE -ne 0) { throw 'Docker compose startup failed.' }
$ready = $false
for ($i = 0; $i -lt 30; $i++) {
    docker compose exec -T db pg_isready -U demo -d payment_demo *> $null
    if ($LASTEXITCODE -eq 0) { $ready = $true; break }
    Start-Sleep -Seconds 1
}
if (-not $ready) { throw 'PostgreSQL did not become ready.' }
$files = @('sql/01_schema.sql','sql/02_functions.sql','sql/03_seed.sql','sql/04_analytics.sql','tests/05_smoke_tests.sql')
foreach ($file in $files) {
    Write-Host "Running $file ..."
    Get-Content -Path $file -Raw | docker compose exec -T db psql -U demo -d payment_demo -v ON_ERROR_STOP=1
    if ($LASTEXITCODE -ne 0) { throw "SQL failed: $file" }
}
Write-Host 'Done. Database seeded and tests completed.'
