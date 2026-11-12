# =============================================================================
# phaseD_check.tcl -- snapshot_fold SRL = 1 vs SRL = 0. No project change.
# Run in a "Vivado 2025.2 Tcl Shell" (non-project mode):
#     set cdir {D:/vivado_work/TDC_code/single tdl/design_code_with_dsp_calibration/code}
#     source "$cdir/phaseD_check.tcl"
#  1. xsim tb_snapshot_srl: both variants side by side, compared every clock.
#  2. OOC synth of snapshot_fold (WIDTH 176, DEPTH 4, HIT_BIT 8), SRL = 0 and 1.
# Paste the PHASE D SUMMARY block.
# =============================================================================
if {![info exists cdir]} { error "set cdir first" }
set odir {D:/vivado_work/ooc_phaseD}
set sdir "$odir/sim"
file mkdir $sdir
set part xc7s50csga324-1
set summary {}
set here [pwd]

foreach f {snapshot_fold.v tb_snapshot_srl.v} { file copy -force [file join $cdir $f] [file join $sdir $f] }
set xb [file nativename [file join $::env(XILINX_VIVADO) bin]]
proc xrun {args} { set rc [catch {exec cmd.exe /c {*}$args} out]; return [list $rc $out] }
cd $sdir
set glbl [file nativename [file join $::env(XILINX_VIVADO) data verilog src glbl.v]]
set r1 [xrun "$xb\\xvlog.bat" snapshot_fold.v tb_snapshot_srl.v $glbl]
set r2 [xrun "$xb\\xelab.bat" tb_snapshot_srl glbl -L unisims_ver -s tbs -debug off]
set r3 [xrun "$xb\\xsim.bat" tbs -R]
cd $here
lappend summary "xvlog rc=[lindex $r1 0]  xelab rc=[lindex $r2 0]  xsim rc=[lindex $r3 0]"
set tbl {}
foreach l [split [lindex $r3 1] "\n"] { if {[string match "*TB*" $l]} { lappend tbl "  $l" } }
if {[llength $tbl] == 0} {
    lappend summary "  no TB lines -- tail of the tool output:"
    foreach r [list $r1 $r2 $r3] { foreach l [lrange [split [lindex $r 1] "\n"] end-8 end] { lappend summary "    $l" } }
} else { set summary [concat $summary $tbl] }

proc ncells {flt} { return [llength [get_cells -quiet -hierarchical -filter $flt]] }
foreach srl {0 1} {
    catch {close_design}
    catch {close_project}
    create_project -in_memory -part $part
    cd $cdir
    read_verilog snapshot_fold.v
    cd $here
    synth_design -mode out_of_context -top snapshot_fold -part $part -flatten_hierarchy rebuilt \
        -generic WIDTH=176 -generic DEPTH=4 -generic HIT_BIT=8 -generic SRL=$srl
    create_clock -period 5.000 -name clk [get_ports clk]
    report_utilization -file "$odir/snap_srl${srl}_util.rpt"
    set p [get_timing_paths -quiet -setup -max_paths 1 -from [all_registers] -to [all_registers]]
    set wns [expr {[llength $p] ? [get_property SLACK $p] : "n/a"}]
    lappend summary [format "SRL=%d  LUT %4d  SRL16/32 %4d  FF %5d  WNS(reg-reg, post-synth) %s ns" $srl \
        [ncells {PRIMITIVE_GROUP == LUT}] [ncells {REF_NAME =~ SRL*}] [ncells {PRIMITIVE_GROUP == FLOP_LATCH}] $wns]
}

puts "\n==================== PHASE D SUMMARY (paste this) ===================="
foreach l $summary { puts $l }
puts "======================================================================="
