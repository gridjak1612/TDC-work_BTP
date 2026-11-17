# =============================================================================
# program_board.tcl -- program the board with a SAVED bitstream copy.
# Run in the Vivado GUI Tcl console (project may stay open):
#
#   set cdir {D:/vivado_work/TDC_code/single tdl/design_code_with_dsp_calibration/code}
#   set h   7039878          ;# EDIT
#   set tag fold_zc5p2       ;# fold_zc5p2 (precision) or fold_zc5p2_dump (raw dump)
#   source "$cdir/program_board.tcl"
#
# Programs $bitdir/<tag>_<h>.bit (default D:/vivado_work/bitstreams). Those
# copies exist only for builds whose build_report.tcl passed.
# =============================================================================
foreach pb_v {h tag} {
    if {![info exists $pb_v]} { error "program_board.tcl: set $pb_v first (see header)" }
}
if {![regexp {^[0-9a-f]{7,40}$} $h]} { error "program_board.tcl: h = '$h' is not a git hash (edit the set h line)" }
if {![info exists bitdir]} { set bitdir {D:/vivado_work/bitstreams} }
set pb_bit [file join $bitdir "${tag}_${h}.bit"]
if {![file exists $pb_bit]} {
    error "program_board.tcl: $pb_bit does not exist (build_report.tcl did not pass for this tag/hash?)"
}
catch {open_hw_manager}
if {[catch {current_hw_server}]} { connect_hw_server }
if {[catch {current_hw_target}]} { open_hw_target }
set pb_dev [lindex [get_hw_devices -quiet xc7s50*] 0]
if {$pb_dev eq ""} { error "program_board.tcl: no xc7s50 device on the JTAG chain" }
current_hw_device $pb_dev
refresh_hw_device -update_hw_probes false $pb_dev
set_property PROBES.FILE {} $pb_dev
set_property PROGRAM.FILE $pb_bit $pb_dev
program_hw_devices $pb_dev
puts "PROGRAMMED $pb_dev with $pb_bit ([clock format [file mtime $pb_bit] -format {%Y-%m-%d %H:%M:%S}])"
