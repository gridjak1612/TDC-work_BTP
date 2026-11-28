# =============================================================================
# build_cleanup.tcl -- Build 7: c6745ae (Build 6) + the Step 4 clean-up, no config change.
#   capture_fold2.v : self re-arm also SETS armed (RO7/DPS -> DT needs no btn_clear)
#   tdc_channel_fold.v : LOOP_MODE 2 keeps one DONT_TOUCH loop_en flop per channel
#   fold.xdc : false-path pattern *chan_*/*loop_en*_reg (matched no cell before)
#   build_report.tcl : new loop_en check (one flop per channel, drives its own u_ret)
# Run in the Vivado GUI Tcl console:
#
#   set cdir {D:/vivado_work/TDC_code/single tdl/design_code_with_dsp_calibration/code}
#   set h [string trim [exec git -C $cdir rev-parse --short HEAD]]
#   source "$cdir/build_cleanup.tcl"
#
# Needs the project in the Build 6 configuration (left by build_etop.tcl): generic
# with EVENT_SRC=4 DUMP=0 LOOP_MODE=2 COARSE_MODE=1 DT_MODE=1 ETOP_FIX=1 and
# dt_ro.xdc enabled; refuses otherwise and changes nothing. It sets no property:
# reset synth_1, impl_1 to write_bitstream (default strategies), open impl_1,
# build_report.tcl with tag fold_zc5p2_dte (bitstream copied to
# D:/vivado_work/bitstreams/fold_zc5p2_dte_<h>.bit only on PASS).
# =============================================================================
foreach bc_v {cdir h} {
    if {![info exists $bc_v]} { error "build_cleanup.tcl: set $bc_v first (see header)" }
}
if {![regexp {^[0-9a-f]{7,40}$} $h]} { error "build_cleanup.tcl: h = '$h' is not a git hash (edit the set h line)" }
if {![info exists bc_jobs]} { set bc_jobs 4 }

set bc_gen [get_property generic [current_fileset]]
puts "=== build_cleanup.tcl  hash $h"
puts "generic        : $bc_gen"
puts "verilog_define : [get_property verilog_define [current_fileset]]"
foreach kv {EVENT_SRC=4 DUMP=0 LOOP_MODE=2 COARSE_MODE=1 DT_MODE=1 ETOP_FIX=1} {
    if {![regexp "(^|\\s)${kv}(\\s|$)" $bc_gen]} { error "build_cleanup.tcl: generic must contain $kv (Build 6 configuration) -- nothing changed" }
}
set bc_dtx 0
foreach f [get_files -quiet -of_objects [get_filesets constrs_1]] {
    if {[file tail $f] eq "dt_ro.xdc" && [get_property IS_ENABLED $f]} { set bc_dtx 1 }
}
if {!$bc_dtx} { error "build_cleanup.tcl: dt_ro.xdc is not an enabled constraint file -- nothing changed" }
# the edited sources must be the ones the project uses
foreach f {capture_fold2.v tdc_channel_fold.v fold.xdc} {
    set hit [get_files -quiet -all "*/$f"]
    if {![llength $hit]} { error "build_cleanup.tcl: $f is not in the project -- nothing changed" }
    puts "source         : [lindex $hit 0]"
}

foreach d [get_designs -quiet] { catch {close_design -quiet} }
reset_run synth_1
launch_runs impl_1 -to_step write_bitstream -jobs $bc_jobs
wait_on_run impl_1
set bc_st [get_property STATUS [get_runs impl_1]]
puts "impl_1: $bc_st"
if {![string match "*write_bitstream Complete*" $bc_st]} {
    puts "build_cleanup.tcl: impl_1 did not finish ($bc_st); see the run logs."
} else {
    open_run impl_1
    set tag fold_zc5p2_dte
    source [file join $cdir build_report.tcl]
    puts ""
    puts "critical warnings in the runs (want 0; c6745ae had 1: fold.xdc loop_en_reg):"
    foreach r {synth_1 impl_1} {
        set lg [file join [get_property DIRECTORY [get_runs $r]] runme.log]
        if {[file exists $lg]} {
            set fh [open $lg r]; set n 0
            while {[gets $fh line] >= 0} { if {[string match "CRITICAL WARNING:*" $line]} { incr n; puts "  $r: $line" } }
            close $fh
            puts "  $r: $n critical warning(s)"
        }
    }
}
