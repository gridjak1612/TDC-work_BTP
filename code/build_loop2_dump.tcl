# =============================================================================
# build_loop2_dump.tcl -- Build 5b: isolate LOOP_MODE 2 and dump the raw line.
# Same design as Build 2 (567cee3, fold_zc5p2_dump) with ONE change: LOOP_MODE=2.
# No DT generator, COARSE_MODE 0, DUMP 1. Run only if the RO7/DPS control on
# e17c222 shows the precision problem (outliers or chain A codes > ~600).
# Run in the Vivado GUI Tcl console with the project open:
#
#   set cdir {D:/vivado_work/TDC_code/single tdl/design_code_with_dsp_calibration/code}
#   set h   EDIT_ME          ;# hash of the commit you build from (git rev-parse --short HEAD)
#   source "$cdir/build_loop2_dump.tcl"
#
# Steps: needs EVENT_SRC=4 in the generic; sets LOOP_MODE=2 COARSE_MODE=0
# DT_MODE=0 DUMP=1 (other keys unchanged); disables dt_ro.xdc for this build;
# reset synth_1; impl_1 to write_bitstream (default strategies); open impl_1;
# build_report.tcl with tag fold_zc5p2_loop2_dump (gates + util + summary;
# bitstream copied only on PASS). Finally ALWAYS restores the generic and the
# dt_ro.xdc state it found (the project goes back to the DT configuration).
# =============================================================================
foreach bl_v {cdir h} {
    if {![info exists $bl_v]} { error "build_loop2_dump.tcl: set $bl_v first (see header)" }
}
if {![regexp {^[0-9a-f]{7,40}$} $h]} { error "build_loop2_dump.tcl: h = '$h' is not a git hash (edit the set h line)" }
if {![info exists bl_jobs]} { set bl_jobs 4 }

proc bl_set_gen {gen key val} {
    if {[regexp "(^|\\s)$key=\\d+" $gen]} {
        regsub "(^|\\s)$key=\\d+" $gen "\\1$key=$val" gen
    } else {
        append gen " $key=$val"
    }
    return [string trim $gen]
}

set bl_gen0 [get_property generic [current_fileset]]
puts "=== build_loop2_dump.tcl  hash $h"
puts "generic before : $bl_gen0"
puts "verilog_define : [get_property verilog_define [current_fileset]]"
if {![regexp {(^|\s)EVENT_SRC=4(\s|$)} $bl_gen0]} { error "build_loop2_dump.tcl: generic must have EVENT_SRC=4 -- nothing changed" }

# dt_ro.xdc: remember its state, disable it (no DT generator in this build)
set bl_dtx {}
foreach f [get_files -quiet -of_objects [get_filesets constrs_1]] {
    if {[file tail $f] eq "dt_ro.xdc"} { lappend bl_dtx [list $f [get_property IS_ENABLED $f]] }
}

set bl_gen1 $bl_gen0
foreach {k v} {LOOP_MODE 2 COARSE_MODE 0 DT_MODE 0 DUMP 1} { set bl_gen1 [bl_set_gen $bl_gen1 $k $v] }

set bl_err ""
if {[catch {
    foreach p $bl_dtx { set_property IS_ENABLED false [lindex $p 0] }
    set_property generic $bl_gen1 [current_fileset]
    puts "generic for this build: [get_property generic [current_fileset]]"
    set bl_on {}
    foreach f [get_files -of_objects [get_filesets constrs_1]] { if {[get_property IS_ENABLED $f]} { lappend bl_on [file tail $f] } }
    puts "constrs enabled: [join $bl_on {, }]"
    foreach d [get_designs -quiet] { catch {close_design -quiet} }
    reset_run synth_1
    launch_runs impl_1 -to_step write_bitstream -jobs $bl_jobs
    wait_on_run impl_1
    set st [get_property STATUS [get_runs impl_1]]
    puts "impl_1: $st"
    if {![string match "*write_bitstream Complete*" $st]} { error "impl_1 did not finish: $st" }
    open_run impl_1
    set tag fold_zc5p2_loop2_dump
    source [file join $cdir build_report.tcl]
} bl_err]} {
    puts "build_loop2_dump.tcl: ERROR: $bl_err"
}
# restore whatever happened above
set_property generic $bl_gen0 [current_fileset]
foreach p $bl_dtx { set_property IS_ENABLED [lindex $p 1] [lindex $p 0] }
puts "generic restored: [get_property generic [current_fileset]]"
puts "dt_ro.xdc restored: [join $bl_dtx {; }]"
if {$bl_err ne ""} { puts "build_loop2_dump.tcl: stopped on error (see above); project restored" }
puts "impl_1 now holds the LOOP_MODE 2 dump build and shows NEEDS_REFRESH: expected."
