# =============================================================================
# build_etop.tcl -- Build 6: Build 4 (e17c222, DT configuration) + ETOP_FIX=1.
# The ONLY change is the top-of-fold bubble fix in snapshot_fold.v (3 bits per
# channel between tap_reg and pipe0). Run in the Vivado GUI Tcl console:
#
#   set cdir {D:/vivado_work/TDC_code/single tdl/design_code_with_dsp_calibration/code}
#   set h [string trim [exec git -C $cdir rev-parse --short HEAD]]
#   source "$cdir/build_etop.tcl"
#
# Needs the project in the Build 4 configuration (what build_loop2_dump.tcl
# restored): generic with EVENT_SRC=4 DUMP=0 LOOP_MODE=2 COARSE_MODE=1 DT_MODE=1
# and dt_ro.xdc enabled; refuses otherwise and changes nothing.
# Then: + ETOP_FIX=1, reset synth_1, impl_1 to write_bitstream (default
# strategies), open impl_1, build_report.tcl with tag fold_zc5p2_dte (bitstream
# copied to D:/vivado_work/bitstreams/fold_zc5p2_dte_<h>.bit only on PASS).
# The project is LEFT with ETOP_FIX=1 (candidate base); the revert line is printed.
# =============================================================================
foreach be_v {cdir h} {
    if {![info exists $be_v]} { error "build_etop.tcl: set $be_v first (see header)" }
}
if {![regexp {^[0-9a-f]{7,40}$} $h]} { error "build_etop.tcl: h = '$h' is not a git hash (edit the set h line)" }
if {![info exists be_jobs]} { set be_jobs 4 }

proc be_set_gen {gen key val} {
    if {[regexp "(^|\\s)$key=\\d+" $gen]} {
        regsub "(^|\\s)$key=\\d+" $gen "\\1$key=$val" gen
    } else {
        append gen " $key=$val"
    }
    return [string trim $gen]
}

set be_gen0 [get_property generic [current_fileset]]
puts "=== build_etop.tcl  hash $h"
puts "generic before : $be_gen0"
puts "verilog_define : [get_property verilog_define [current_fileset]]"
foreach kv {EVENT_SRC=4 DUMP=0 LOOP_MODE=2 COARSE_MODE=1 DT_MODE=1} {
    if {![regexp "(^|\\s)${kv}(\\s|$)" $be_gen0]} { error "build_etop.tcl: generic must contain $kv (Build 4 configuration) -- nothing changed" }
}
set be_dtx 0
foreach f [get_files -quiet -of_objects [get_filesets constrs_1]] {
    if {[file tail $f] eq "dt_ro.xdc" && [get_property IS_ENABLED $f]} { set be_dtx 1 }
}
if {!$be_dtx} { error "build_etop.tcl: dt_ro.xdc is not an enabled constraint file -- nothing changed" }

set be_gen1 [be_set_gen $be_gen0 ETOP_FIX 1]
set_property generic $be_gen1 [current_fileset]
puts "generic now    : [get_property generic [current_fileset]]"

foreach d [get_designs -quiet] { catch {close_design -quiet} }
reset_run synth_1
launch_runs impl_1 -to_step write_bitstream -jobs $be_jobs
wait_on_run impl_1
set be_st [get_property STATUS [get_runs impl_1]]
puts "impl_1: $be_st"
if {![string match "*write_bitstream Complete*" $be_st]} {
    puts "build_etop.tcl: impl_1 did not finish ($be_st). Project left with ETOP_FIX=1; see the run logs."
} else {
    open_run impl_1
    set tag fold_zc5p2_dte
    source [file join $cdir build_report.tcl]
}
puts ""
puts "To go back to the Build 4 (e17c222) configuration later (Vivado Tcl):"
puts "  set_property generic {$be_gen0} \[current_fileset\]"
