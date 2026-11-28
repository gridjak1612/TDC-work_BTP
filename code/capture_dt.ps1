# =============================================================================
# capture_dt.ps1 -- Step 4 dead-time capture on a DT_MODE build, PowerShell 5.
#
#   cd "D:\vivado_work\TDC_code\single tdl\design_code_with_dsp_calibration\code"
#   powershell -ExecutionPolicy Bypass -File .\capture_dt.ps1 -Build <hash of the DT build>
#
# Needs: build_dt.tcl / build_report.tcl PASSED for this build
#   (..\data\build_fold_zc5p2_dt_<Build>.txt says ALL CHECKS PASS and
#    D:\vivado_work\bitstreams\fold_zc5p2_dt_<Build>.bit exists), the board programmed
#   with it, and -- for the FoM line -- capture_build1.ps1 -Tag fold_zc5p2_dt already run
#   on the same build (it writes ..\data\calib_fold_zc5p2_dt_<Build>.txt).
# Does:
#   1. gate evidence check
#   2. you set sw_src = 00 (T2 DOWN, U1 DOWN): the dead-time generator
#   3. dt_read.py for -Seconds (default 90 s: ~16 period settings x ~3 sweeps)
#   4. dt_analyse.py -> ..\data\dt_report_<Build>.txt, with T_DEAD (measured)
#   5. if the calib file exists: fom_calc.py with the MEASURED T_dead
#      -> ..\data\fom_fold_zc5p2_dt_<Build>_tdead.txt
# =============================================================================
param(
    [Parameter(Mandatory = $true)][string]$Build,
    [string]$Tag = "fold_zc5p2_dt",
    [string]$Port = "COM19",
    [int]$Seconds = 90,
    [string]$BitDir = "D:\vivado_work\bitstreams",
    [switch]$Overwrite
)
$ErrorActionPreference = "Stop"
if ($Build -notmatch '^[0-9a-f]{7,40}$') { throw "-Build '$Build' is not a git hash" }
$env:PYTHONIOENCODING = "utf-8"
$code = $PSScriptRoot
$data = Join-Path (Split-Path $code -Parent) "data"
$base = "${Tag}_${Build}"
$log  = Join-Path $data "run_dt_${Build}.log"
Set-Location $code

function Say([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding ASCII }

function Run-Py([string[]]$PyArgs, [string]$What, [switch]$AllowFail) {
    Say (">> python " + ($PyArgs -join " "))
    $old = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    $lines = @(& python @PyArgs 2>&1 | ForEach-Object { "$_" })
    $rc = $LASTEXITCODE
    $ErrorActionPreference = $old
    foreach ($l in $lines) { Write-Host $l }
    if ($lines.Count) { Add-Content -Path $log -Value $lines -Encoding ASCII }
    if ($rc -ne 0 -and -not $AllowFail) { throw "$What FAILED (python exit $rc) -- stopped here" }
    return ,$lines
}

New-Item -ItemType Directory -Force -Path $data | Out-Null
Say ("=== capture_dt " + (Get-Date -Format "yyyy-MM-dd HH:mm") + "  build $Build  tag $Tag")

$summary = Join-Path $data "build_${base}.txt"
$bit = Join-Path $BitDir "${base}.bit"
if (-not (Test-Path $summary)) { throw "$summary not found: run build_dt.tcl first" }
if (-not (Select-String -Path $summary -SimpleMatch "BUILD REPORT: ALL CHECKS PASS" -Quiet)) {
    throw "$summary does not say ALL CHECKS PASS -- this build must not go on the board"
}
if (-not (Test-Path $bit)) { throw "$bit not found (build_report.tcl copies it only on PASS)" }
Say "gate: $summary says ALL CHECKS PASS; bitstream $bit"
Get-Content $summary | Where-Object { $_ -match "^(generic|step 4|pulse|WNS|placement|util)" } | ForEach-Object { Say "  $_" }

$csvf   = Join-Path $data "dt_${Build}.csv"
$report = Join-Path $data "dt_report_${Build}.txt"
if ((Test-Path $csvf) -and -not $Overwrite) { throw "$csvf already exists; refusing to overwrite (use -Overwrite)" }

Read-Host "Board programmed with ${base}.bit? Set sw_src = 00: T2 DOWN, U1 DOWN (sw0 as before). Do NOT press btn_clear (J1): since the Step 4 clean-up the DT source re-arms the channels itself. Press Enter to capture $Seconds s"
Say "capturing DT frames for $Seconds s ..."
Run-Py @("dt_read.py", $Port, "--seconds", "$Seconds", "--out", $csvf) "dt_read" | Out-Null
$r = Run-Py @("dt_analyse.py", $csvf, "--out", $report) "dt_analyse"
Say "dead-time report -> $report"

$td = $null
foreach ($l in $r) { if ($l -match "^T_DEAD \(measured\) = ([0-9.]+) ns") { $td = $Matches[1] } }
$calib = Join-Path $data "calib_${base}.txt"
$util  = Join-Path $data "util_${base}.txt"
if ($td -and (Test-Path $calib) -and (Test-Path $util)) {
    $fom = Join-Path $data "fom_${base}_tdead.txt"
    $f = Run-Py @("fom_calc.py", "--util", $util, "--calib", $calib, "--label", "$Build Step 4 (T_dead measured)", "--tdead", $td) "fom_calc"
    Set-Content -Path $fom -Value $f -Encoding ASCII
    Say "FoM with the measured T_dead ($td ns) -> $fom"
} elseif ($td) {
    Say "T_dead = $td ns. No $calib yet: run capture_build1.ps1 -Build $Build -Tag $Tag for the FoM line."
} else {
    Say "No T_DEAD line in the report -- send me $report"
}
Say "=== capture_dt done. Send: $summary, $report (and $log)."
