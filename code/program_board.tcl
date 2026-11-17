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
# Vivado 2025.2: current_hw_server / current_hw_target only WARN (no error, empty
# result) when nothing is connected, so test the returned value, not catch.
catch {open_hw_manager}
if {[llength [get_hw_servers -quiet]] == 0} { connect_hw_server }
set pb_tgt ""
catch {set pb_tgt [current_hw_target -quiet]}
if {$pb_tgt eq ""} {
    # a freshly launched hw_server may not have enumerated the cable yet: rescan + retry
    set pb_tgts [get_hw_targets -quiet]
    for {set pb_i 0} {$pb_i < 4 && [llength $pb_tgts] == 0} {incr pb_i} {
        puts "program_board.tcl: no JTAG target yet, rescanning ([expr {$pb_i + 1}]/4)"
        after 2000
        catch {refresh_hw_server -quiet}
        set pb_tgts [get_hw_targets -quiet]
    }
    if {[llength $pb_tgts] == 0} {
        error "program_board.tcl: no JTAG target after 4 rescans (board power switch, USB in the PROG/UART port, another Hardware Manager or hw_server holding the cable?)"
    }
    puts "JTAG targets: $pb_tgts"
    open_hw_target [lindex $pb_tgts 0]
}
# current_hw_target can return a target that is not OPEN (no devices listed):
# if no device is visible, (re)open the target once and look again.
set pb_devs [get_hw_devices -quiet]
if {[llength $pb_devs] == 0} {
    puts "program_board.tcl: no devices listed, opening the hw target"
    if {[catch {open_hw_target} pb_e]} { puts "  open_hw_target: $pb_e" }
    set pb_devs [get_hw_devices -quiet]
}
set pb_dev ""
foreach d $pb_devs { if {[string match -nocase *xc7s50* $d]} { set pb_dev $d; break } }
if {$pb_dev eq ""} { error "program_board.tcl: no xc7s50 device on the JTAG chain (devices seen: '$pb_devs')" }
current_hw_device $pb_dev
refresh_hw_device -update_hw_probes false $pb_dev
set_property PROBES.FILE {} $pb_dev
set_property PROGRAM.FILE $pb_bit $pb_dev
program_hw_devices $pb_dev
puts "PROGRAMMED $pb_dev with $pb_bit ([clock format [file mtime $pb_bit] -format {%Y-%m-%d %H:%M:%S}])"
