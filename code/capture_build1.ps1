# =============================================================================
# capture_build1.ps1 -- Build 1 precision run (DUMP=0 bitstream), PowerShell 5.
#
#   cd "D:\vivado_work\TDC_code\single tdl\design_code_with_dsp_calibration\code"
#   powershell -ExecutionPolicy Bypass -File .\capture_build1.ps1 -Build 7039878
#
# Needs: build_report.tcl PASSED for this build (it writes
#   ..\data\build_fold_zc5p2_<Build>.txt and D:\vivado_work\bitstreams\fold_zc5p2_<Build>.bit)
#   and the board programmed with that .bit (program_board.tcl).
# Does, stopping at the first failure:
#   1. checks the summary says ALL CHECKS PASS and the .bit exists
#   2. RO7 capture (you set T2 up, U1 down) -> cfg check (only 41)
#   3. DPS capture (you set U1 up)          -> cfg check (only 43)
#   4. filter_src --src 1 / --src 3
#   5. calib_report --cal ro7 --eval dps --rail-max 2047 -> ..\data\calib_<tag>_<Build>.txt
#   6. fom_calc -> FoM + verdict + results-doc row -> ..\data\fom_<tag>_<Build>.txt
# Everything printed is also appended to ..\data\run_<tag>_<Build>.log.
# Never overwrites an existing capture unless -Overwrite is given.
# =============================================================================
param(
    [Parameter(Mandatory = $true)][string]$Build,
    [string]$Tag = "fold_zc5p2",
    [string]$Port = "COM19",
    [int]$Seconds = 120,
    [int]$CfgRo7 = 41,
    [int]$CfgDps = 43,
    [string]$BitDir = "D:\vivado_work\bitstreams",
    [string]$Label = "",
    [switch]$Overwrite
)
$ErrorActionPreference = "Stop"
if ($Build -notmatch '^[0-9a-f]{7,40}$') { throw "-Build '$Build' is not a git hash" }
$env:PYTHONIOENCODING = "utf-8"
$code = $PSScriptRoot
$data = Join-Path (Split-Path $code -Parent) "data"
$base = "${Tag}_${Build}"
$log  = Join-Path $data "run_${base}.log"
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

function Need-New([string]$f) {
    if ((Test-Path $f) -and -not $Overwrite) { throw "$f already exists; refusing to overwrite (use -Overwrite)" }
}

New-Item -ItemType Directory -Force -Path $data | Out-Null
Say ("=== capture_build1 " + (Get-Date -Format "yyyy-MM-dd HH:mm") + "  build $Build  tag $Tag")

# 1. gate evidence
$summary = Join-Path $data "build_${base}.txt"
$bit = Join-Path $BitDir "${base}.bit"
if (-not (Test-Path $summary)) { throw "$summary not found: run build_report.tcl for this build first" }
if (-not (Select-String -Path $summary -SimpleMatch "BUILD REPORT: ALL CHECKS PASS" -Quiet)) {
    throw "$summary does not say ALL CHECKS PASS -- this build must not go on the board"
}
if (-not (Test-Path $bit)) { throw "$bit not found (build_report.tcl copies it only on PASS)" }
Say "gate: $summary says ALL CHECKS PASS; bitstream $bit"
Get-Content $summary | Where-Object { $_ -match "^(pulse|WNS|placement|util)" } | ForEach-Object { Say "  $_" }

$ro7raw = Join-Path $data "${base}_ro7_raw.csv"
$dpsraw = Join-Path $data "${base}_dps_raw.csv"
$ro7    = Join-Path $data "${base}_ro7.csv"
$dps    = Join-Path $data "${base}_dps.csv"
$calib  = Join-Path $data "calib_${base}.txt"
$fom    = Join-Path $data "fom_${base}.txt"
$figs   = Join-Path $data "figs_${base}"
$util   = Join-Path $data "util_${base}.txt"
foreach ($f in @($ro7raw, $dpsraw, $ro7, $dps)) { Need-New $f }

# 2. RO7
Read-Host "Board programmed with ${base}.bit? Set RO7: T2 UP, U1 DOWN (sw0 as in earlier captures). Press Enter to capture $Seconds s"
Say "capturing RO7 for $Seconds s ..."
Run-Py @("read_tdc.py", $Port, "--seconds", "$Seconds", "--quiet", "--out", $ro7raw) "RO7 capture" | Out-Null
Run-Py @("cfg_check.py", $ro7raw, "--want", "$CfgRo7") "RO7 cfg check" | Out-Null

# 3. DPS
Read-Host "Now set DPS: U1 UP (T2 stays UP). Press Enter to capture $Seconds s"
Say "capturing DPS for $Seconds s ..."
Run-Py @("read_tdc.py", $Port, "--seconds", "$Seconds", "--quiet", "--out", $dpsraw) "DPS capture" | Out-Null
Run-Py @("cfg_check.py", $dpsraw, "--want", "$CfgDps") "DPS cfg check" | Out-Null

# 4. filter
Run-Py @("filter_src.py", $ro7raw, $ro7, "--src", "1") "filter RO7" | Out-Null
Run-Py @("filter_src.py", $dpsraw, $dps, "--src", "3") "filter DPS" | Out-Null

# 5. calibration report
$c = Run-Py @("calib_report.py", "--cal", $ro7, "--eval", $dps, "--out", $figs, "--rail-max", "2047") "calib_report"
Set-Content -Path $calib -Value $c -Encoding ASCII
Say "calib_report output -> $calib"

# 6. FoM
$wns = "?"
$wl = Select-String -Path $summary -Pattern "^WNS (\S+) ns" | Select-Object -First 1
if ($wl) { $wns = $wl.Matches[0].Groups[1].Value }
$f = Run-Py @("fom_calc.py", "--util", $util, "--calib", $calib, "--label", $(if ($Label) { $Label } else { "$Build $Tag" }), "--wns", $wns) "fom_calc"
Set-Content -Path $fom -Value $f -Encoding ASCII
Say "FoM -> $fom"
Say "=== capture_build1 done. Send: $summary, $calib, $fom (and $log)."
