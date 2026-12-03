param(
    [string]$GodotExe = "D:\godot\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe",
    [string]$ProjectDir = (Split-Path -Parent $PSScriptRoot),
    [switch]$SkipSmoke
)

# DETOUR V0.4 unified test entry (ASCII-only for Windows PowerShell 5.1 compatibility).
# Usage: powershell -ExecutionPolicy Bypass -File tests/run_tests.ps1

[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

if (-not (Test-Path -LiteralPath $GodotExe)) {
    Write-Error "Godot executable not found: $GodotExe (use -GodotExe)"
    exit 2
}
if (-not (Test-Path -LiteralPath (Join-Path $ProjectDir "project.godot"))) {
    Write-Error "Wrong project directory: $ProjectDir"
    exit 2
}

$log = Join-Path $PSScriptRoot "last_run.log"
"DETOUR V0.4 TEST RUN  $(Get-Date -Format o)" | Set-Content -LiteralPath $log -Encoding UTF8

function Invoke-Suite([string]$scriptRes, [string]$title) {
    Write-Host ""
    Write-Host ">>> $title" -ForegroundColor Cyan
    "--- $title ---" | Add-Content -LiteralPath $log -Encoding UTF8
    $suiteOutput = & $GodotExe --headless --fixed-fps 60 --path $ProjectDir --script $scriptRes 2>&1
    $suiteOutput | ForEach-Object { $_ | Out-Host }          # show test detail on console
    $suiteOutput | Add-Content -LiteralPath $log -Encoding UTF8
    $joined = ($suiteOutput | Out-String)
    # Godot may return exit=0 even when a script fails to compile. Detect hard errors
    # in the captured output so a broken suite can never be reported as PASS.
    $hardError = ($joined -match "SCRIPT ERROR") -or ($joined -match "Parse Error") -or `
                 ($joined -match "Compile Error") -or ($joined -match "Failed to load script")
    if ($LASTEXITCODE -ne 0 -or $hardError) {
        Write-Error "$title FAILED (exit=$LASTEXITCODE, hardError=$hardError), see $log"
        exit 1
    }
    Write-Host "<<< $title PASS" -ForegroundColor Green
}

Invoke-Suite "res://tests/test_runner.gd" "Core and boundary assertions"
if (-not $SkipSmoke) {
    Invoke-Suite "res://tests/smoke_playthrough.gd" "Full playthrough smoke"
    Invoke-Suite "res://tests/smoke_layouts.gd" "Three tactical layouts smoke"
}

Write-Host ""
Write-Host "All suites passed. Log: $log" -ForegroundColor Green
