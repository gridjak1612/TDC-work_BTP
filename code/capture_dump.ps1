# =============================================================================
# capture_dump.ps1 -- Build 2 raw dump (DUMP=1 bitstream), PowerShell 5.
#
#   cd "D:\vivado_work\TDC_code\single tdl\design_code_with_dsp_calibration\code"
#   powershell -ExecutionPolicy Bypass -File .\capture_dump.ps1 -Build <hash of the DUMP build>
#
# Needs: build_dump.tcl PASSED (..\data\build_fold_zc5p2_dump_<Build>.txt says
#   ALL CHECKS PASS, D:\vivado_work\bitstreams\fold_zc5p2_dump_<Build>.bit exists)
#   and the board programmed with that .bit (program_board.tcl, tag fold_zc5p2_dump).
# Does:
#   1. gate evidence check (as capture_build1.ps1)
#   2. 30 s RO7 dump: dump_taps.py --model fold_model_z -> ..\data\dump_zc5p2_<Build>_ro7.csv
#      must print MODEL MATCH PASS
#   3. pulse_width_z.py on the dump, with the gate prediction from the summary
#      -> ..\data\pulse_zc5p2_<Build>_ro7.txt
#   4. reminds you to put the DUMP=0 bitstream back on the board
# =============================================================================
param(
    [Parameter(Mandatory = $true)][string]$Build,
    [string]$Tag = "fold_zc5p2_dump",
    [string]$Port = "COM19",
    [int]$Seconds = 30,
    [string]$BitDir = "D:\vivado_work\bitstreams",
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

New-Item -ItemType Directory -Force -Path $data | Out-Null
Say ("=== capture_dump " + (Get-Date -Format "yyyy-MM-dd HH:mm") + "  build $Build  tag $Tag")

$summary = Join-Path $data "build_${base}.txt"
$bit = Join-Path $BitDir "${base}.bit"
if (-not (Test-Path $summary)) { throw "$summary not found: run build_dump.tcl first" }
if (-not (Select-String -Path $summary -SimpleMatch "BUILD REPORT: ALL CHECKS PASS" -Quiet)) {
    throw "$summary does not say ALL CHECKS PASS -- this build must not go on the board"
}
if (-not (Test-Path $bit)) { throw "$bit not found (build_report.tcl copies it only on PASS)" }
Say "gate: $summary says ALL CHECKS PASS; bitstream $bit"
Get-Content $summary | Where-Object { $_ -match "^(generic|pulse|WNS|placement|util)" } | ForEach-Object { Say "  $_" }

$dump  = Join-Path $data "dump_zc5p2_${Build}_ro7.csv"
$pulse = Join-Path $data "pulse_zc5p2_${Build}_ro7.txt"
if ((Test-Path $dump) -and -not $Overwrite) { throw "$dump already exists; refusing to overwrite (use -Overwrite)" }

Read-Host "Board programmed with ${base}.bit? Set RO7: T2 UP, U1 DOWN. Press Enter to dump $Seconds s"
Say "dumping RO7 for $Seconds s ..."
$d = Run-Py @("dump_taps.py", "--port", $Port, "--seconds", "$Seconds", "--out", $dump, "--model", "fold_model_z") "dump_taps"
if (-not ($d -contains "MODEL MATCH PASS")) { throw "dump_taps did not print MODEL MATCH PASS -- stopped (dump kept in $dump)" }

$p = Run-Py @("pulse_width_z.py", $dump, "--gate", $summary) "pulse_width_z" -AllowFail
Set-Content -Path $pulse -Value $p -Encoding ASCII
Say "pulse analysis -> $pulse"
Say "NEXT: put the DUMP=0 bitstream back (program_board.tcl with tag fold_zc5p2, h 7039878)."
Say "=== capture_dump done. Send: $summary, $pulse, $log (and the dump CSV if you can)."
