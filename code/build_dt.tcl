# =============================================================================
# build_dt.tcl -- Step 4 build: dead-time measurement + the two channel changes
# that make a 2-clock dead time possible (LOOP_MODE 2, COARSE_MODE 1).
# Run in the Vivado GUI Tcl console with the project open:
#
#   set cdir {D:/vivado_work/TDC_code/single tdl/design_code_with_dsp_calibration/code}
#   set h   EDIT_ME          ;# hash of the commit you build from (git rev-parse --short HEAD)
#   source "$cdir/build_dt.tcl"
#
# What it changes in the project (printed before and after):
#   sources_1 : adds dt_pulse_gen.v, dt_measure.v (if not there yet)
#   constrs_1 : adds and enables dt_ro.xdc (if not there yet)
#   generic   : + LOOP_MODE=2 COARSE_MODE=1 DT_MODE=1 (other keys unchanged)
# Then: reset synth_1, impl_1 to write_bitstream (default strategies), open impl_1,
# build_report.tcl with tag fold_zc5p2_dt (gates + util + summary; bitstream copied
# to D:/vivado_work/bitstreams/fold_zc5p2_dt_<h>.bit only if everything passes).
# The project is LEFT in the DT configuration (it is the candidate new base).
# To go back to the 7039878 configuration, see the end of this file's output.
# =============================================================================
foreach bt_v {cdir h} {
    if {![info exists $bt_v]} { error "build_dt.tcl: set $bt_v first (see header)" }
}
if {![regexp {^[0-9a-f]{7,40}$} $h]} { error "build_dt.tcl: h = '$h' is not a git hash (edit the set h line)" }
if {![info exists bt_jobs]} { set bt_jobs 4 }

proc bt_pick {fs tail} {
    set r {}
    foreach f [get_files -quiet -of_objects [get_filesets $fs]] { if {[file tail $f] eq $tail} { lappend r $f } }
    return $r
}
proc bt_set_gen {gen key val} {
    if {[regexp "(^|\\s)$key=\\d+" $gen]} {
        regsub "(^|\\s)$key=\\d+" $gen "\\1$key=$val" gen
    } else {
        append gen " $key=$val"
    }
    return [string trim $gen]
}

set bt_gen0 [get_property generic [current_fileset]]
puts "=== build_dt.tcl  hash $h"
puts "generic before : $bt_gen0"
puts "verilog_define : [get_property verilog_define [current_fileset]]"
if {![regexp {(^|\s)DUMP=0(\s|$)} $bt_gen0]} { error "build_dt.tcl: generic must have DUMP=0 (got '$bt_gen0') -- nothing changed" }
if {![regexp {(^|\s)EVENT_SRC=4(\s|$)} $bt_gen0]} { error "build_dt.tcl: generic must have EVENT_SRC=4 -- nothing changed" }

# ---- sources
foreach f {dt_pulse_gen.v dt_measure.v} {
    if {[llength [bt_pick sources_1 $f]] == 0} {
        add_files -norecurse -fileset sources_1 [list [file join $cdir $f]]
        puts "added to sources_1: $f"
    } else { puts "already in sources_1: $f" }
}
# ---- constraints
if {[llength [bt_pick constrs_1 dt_ro.xdc]] == 0} {
    add_files -norecurse -fileset constrs_1 [list [file join $cdir dt_ro.xdc]]
    puts "added to constrs_1: dt_ro.xdc"
}
foreach f [bt_pick constrs_1 dt_ro.xdc] { set_property IS_ENABLED true $f }
set bt_on {}
foreach f [get_files -of_objects [get_filesets constrs_1]] { if {[get_property IS_ENABLED $f]} { lappend bt_on [file tail $f] } }
puts "constrs enabled: [join $bt_on {, }]"

# ---- generic
set bt_gen1 $bt_gen0
foreach {k v} {LOOP_MODE 2 COARSE_MODE 1 DT_MODE 1} { set bt_gen1 [bt_set_gen $bt_gen1 $k $v] }
set_property generic $bt_gen1 [current_fileset]
puts "generic now    : [get_property generic [current_fileset]]"

# ---- build
foreach d [get_designs -quiet] { catch {close_design -quiet} }
reset_run synth_1
launch_runs impl_1 -to_step write_bitstream -jobs $bt_jobs
wait_on_run impl_1
set bt_st [get_property STATUS [get_runs impl_1]]
puts "impl_1: $bt_st"
if {![string match "*write_bitstream Complete*" $bt_st]} {
    puts "build_dt.tcl: impl_1 did not finish ($bt_st). Project left in the DT configuration; see the run logs."
} else {
    open_run impl_1
    set tag fold_zc5p2_dt
    source [file join $cdir build_report.tcl]
}
puts ""
puts "To return to the 7039878 configuration later (Vivado Tcl):"
puts "  set_property generic {$bt_gen0} \[current_fileset\]"
puts "  foreach f \[get_files -of_objects \[get_filesets constrs_1\]\] { if {\[file tail \$f\] eq {dt_ro.xdc}} { set_property IS_ENABLED false \$f } }"
