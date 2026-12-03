param(
    [string]$GodotExe = "",
    [string]$ProjectDir = (Split-Path -Parent $PSScriptRoot),
    [switch]$SkipSmoke
)

# DETOUR V0.4 unified test entry (ASCII-only for Windows PowerShell 5.1 compatibility).
# Usage: powershell -ExecutionPolicy Bypass -File tests/run_tests.ps1 [-GodotExe <path>]

[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

# If -GodotExe is omitted, look for a Godot 4.7 console exe in the usual places
if ([string]::IsNullOrEmpty($GodotExe)) {
    $candidates = @(
        (Join-Path (Split-Path -Parent $ProjectDir) "_tools\Godot_v4.7-stable_win64_console.exe"),
        "D:\godot\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe",
        "C:\Godot\Godot_v4.7-stable_win64_console.exe"
    )
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { $GodotExe = $c; break }
    }
}

if ([string]::IsNullOrEmpty($GodotExe) -or -not (Test-Path -LiteralPath $GodotExe)) {
    Write-Error "Godot executable not found (use -GodotExe <path to Godot 4.7 console exe>)"
    exit 2
}
if (-not (Test-Path -LiteralPath (Join-Path $ProjectDir "project.godot"))) {
    Write-Error "Wrong project directory: $ProjectDir"
    exit 2
}

$log = Join-Path $PSScriptRoot "last_run.log"
"DETOUR V0.4 TEST RUN  $(Get-Date -Format o)  Godot=$GodotExe" | Set-Content -LiteralPath $log -Encoding UTF8

function Invoke-Suite([string]$scriptRes, [string]$title) {
    Write-Host ""
    Write-Host ">>> $title" -ForegroundColor Cyan
    "--- $title ---" | Add-Content -LiteralPath $log -Encoding UTF8
    & $GodotExe --headless --fixed-fps 60 --path $ProjectDir --script $scriptRes 2>&1 |
        Tee-Object -FilePath $log -Append
    if ($LASTEXITCODE -ne 0) {
        Write-Error "$title FAILED (exit=$LASTEXITCODE), see $log"
        exit $LASTEXITCODE
    }
    Write-Host "<<< $title PASS" -ForegroundColor Green
}

Invoke-Suite "res://tests/test_runner.gd" "Core and boundary assertions"
if (-not $SkipSmoke) {
    Invoke-Suite "res://tests/smoke_playthrough.gd" "Full playthrough smoke"
}

Write-Host ""
Write-Host "All suites passed. Log: $log" -ForegroundColor Green
