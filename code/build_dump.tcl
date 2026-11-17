# =============================================================================
# build_dump.tcl -- Build 2: the SAME design with DUMP=1 (the only change),
# then the full build report, then DUMP=0 restored in the project.
# Run in the Vivado GUI Tcl console with the project open:
#
#   set cdir {D:/vivado_work/TDC_code/single tdl/design_code_with_dsp_calibration/code}
#   set h   7039878          ;# hash of the commit you build from (EDIT: git rev-parse --short HEAD)
#   source "$cdir/build_dump.tcl"
#
# Steps: refuses unless the generic currently has DUMP=0; string map
# DUMP=0 -> DUMP=1; reset synth_1; launch impl_1 to write_bitstream (default
# strategies, untouched); wait; open impl_1; source build_report.tcl with
# tag fold_zc5p2_dump (gates + util + summary + bitstream copy only on PASS);
# finally ALWAYS sets the generic back to DUMP=0 (also if the build fails).
# After this, impl_1 holds the DUMP=1 build and shows NEEDS_REFRESH: that is
# expected. The DUMP=0 bitstream for later captures is the saved copy
# D:/vivado_work/bitstreams/fold_zc5p2_7039878.bit.
# =============================================================================
foreach bd_v {cdir h} {
    if {![info exists $bd_v]} { error "build_dump.tcl: set $bd_v first (see header)" }
}
if {![regexp {^[0-9a-f]{7,40}$} $h]} { error "build_dump.tcl: h = '$h' is not a git hash (edit the set h line)" }
if {![info exists bd_jobs]} { set bd_jobs 4 }
set bd_gen0 [get_property generic [current_fileset]]
puts "generic before: $bd_gen0"
puts "verilog_define: [get_property verilog_define [current_fileset]]"
if {![regexp {(^|\s)DUMP=0(\s|$)} $bd_gen0]} {
    error "build_dump.tcl: generic does not contain DUMP=0 -- nothing changed, check the project"
}
set bd_gen1 [string map {DUMP=0 DUMP=1} $bd_gen0]
set bd_err ""
if {[catch {
    set_property generic $bd_gen1 [current_fileset]
    puts "generic for this build: [get_property generic [current_fileset]]"
    foreach d [get_designs -quiet] { catch {close_design -quiet} }
    reset_run synth_1
    launch_runs impl_1 -to_step write_bitstream -jobs $bd_jobs
    wait_on_run impl_1
    set st [get_property STATUS [get_runs impl_1]]
    puts "impl_1: $st"
    if {![string match "*write_bitstream Complete*" $st]} { error "impl_1 did not finish: $st" }
    open_run impl_1
    set tag fold_zc5p2_dump
    source [file join $cdir build_report.tcl]
} bd_err]} {
    puts "build_dump.tcl: ERROR: $bd_err"
}
# restore DUMP=0 whatever happened above
set_property generic $bd_gen0 [current_fileset]
puts "generic restored: [get_property generic [current_fileset]]"
if {$bd_err ne ""} { puts "build_dump.tcl: stopped on error (see above); generic restored to DUMP=0" }
