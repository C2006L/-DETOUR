param(
    [string]$GodotExe = "",
    [string]$ProjectDir = (Split-Path -Parent $PSScriptRoot),
    [switch]$SkipSmoke
)

# DETOUR V0.6.2 unified test entry (ASCII-only for Windows PowerShell 5.1 compatibility).
# Usage: powershell -ExecutionPolicy Bypass -File tests/run_tests.ps1
#        ... -GodotExe "C:\path\to\Godot_console.exe"
# If -GodotExe is omitted, GODOT_BIN, common install paths, the sibling _tools
# directory and PATH are probed in that order.

[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

function Resolve-Godot {
    param([string]$Explicit)

    if ($Explicit -and (Test-Path -LiteralPath $Explicit)) { return $Explicit }

    $candidates = @()
    if ($env:GODOT_BIN) { $candidates += $env:GODOT_BIN }
    $candidates += "D:\godot\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe"
    $candidates += "C:\Godot\Godot_v4.7-stable_win64_console.exe"
    # Sibling _tools directory: the console binary kept outside the repository.
    $siblingTools = Join-Path (Split-Path -Parent $ProjectDir) "_tools"
    $candidates += (Join-Path $siblingTools "Godot_v4.7-stable_win64_console.exe")

    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) { return $candidate }
    }

    foreach ($name in @("godot.exe", "godot")) {
        $found = Get-Command $name -ErrorAction SilentlyContinue
        if ($found) { return $found.Source }
    }

    return ""
}

$GodotExe = Resolve-Godot -Explicit $GodotExe
if (-not $GodotExe) {
    Write-Error "Godot executable not found. Set -GodotExe or GODOT_BIN."
    exit 2
}
if (-not (Test-Path -LiteralPath (Join-Path $ProjectDir "project.godot"))) {
    Write-Error "Wrong project directory: $ProjectDir"
    exit 2
}

Write-Host "Godot: $GodotExe" -ForegroundColor DarkGray

$log = Join-Path $PSScriptRoot "last_run.log"
"DETOUR V0.6.2 TEST RUN  $(Get-Date -Format o)" | Set-Content -LiteralPath $log -Encoding UTF8
"Godot: $GodotExe" | Add-Content -LiteralPath $log -Encoding UTF8

function Invoke-Suite([string]$scriptRes, [string]$title) {
    Write-Host ""
    Write-Host ">>> $title" -ForegroundColor Cyan
    "--- $title ---" | Add-Content -LiteralPath $log -Encoding UTF8
    $suiteOutput = & $GodotExe --headless --fixed-fps 60 --path $ProjectDir --script $scriptRes 2>&1
    $suiteOutput | ForEach-Object { $_ | Out-Host }
    $suiteOutput | Add-Content -LiteralPath $log -Encoding UTF8
    $joined = ($suiteOutput | Out-String)
    # Godot may return exit=0 even when a script fails to compile. Detect hard
    # errors so a broken suite can never be reported as PASS.
    $hardError = ($joined -match "SCRIPT ERROR") -or ($joined -match "Parse Error") -or `
                 ($joined -match "Compile Error") -or ($joined -match "Failed to load script")
    if ($LASTEXITCODE -ne 0 -or $hardError) {
        Write-Error "$title FAILED (exit=$LASTEXITCODE, hardError=$hardError), see $log"
        exit 1
    }
    Write-Host "<<< $title PASS" -ForegroundColor Green
}

Invoke-Suite "res://tests/test_runner.gd" "Core, boundary and terrain assertions"
Invoke-Suite "res://tests/v061_bot_material_test.gd" "Hazard Bot material channels"
Invoke-Suite "res://tests/v061_bot_audit.gd" "Hazard Bot integration audit"
Invoke-Suite "res://tests/v061_perf.gd" "Hazard Bot performance"
Invoke-Suite "res://tests/v07_menu_test.gd" "Main menu and mode selection smoke"
Invoke-Suite "res://tests/v071_audio_test.gd" "Pixel audio bus audit"
Invoke-Suite "res://tests/v08_touch_test.gd" "Touch input support"
Invoke-Suite "res://tests/v10_boost_test.gd" "Wave boost and gold sink"
Invoke-Suite "res://tests/v11_terrain_bounty_test.gd" "Terrain bounty and detour payoff"
Invoke-Suite "res://tests/finalization_phase1_test.gd" "Finalization phase 1 gameplay regressions"
if (-not $SkipSmoke) {
    Invoke-Suite "res://tests/smoke_playthrough.gd" "Full playthrough smoke"
    Invoke-Suite "res://tests/smoke_layouts.gd" "Three tactical layouts smoke"
}

Write-Host ""
Write-Host "All suites passed. Log: $log" -ForegroundColor Green
