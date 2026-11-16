# =============================================================================
# phaseC_check.tcl -- Target 1 encoder (fold_decode3) checks. No project change.
#
# Run in a "Vivado 2025.2 Tcl Shell" (non-project mode), like phaseA_ooc.tcl:
#     set cdir {D:/vivado_work/TDC_code/single tdl/design_code_with_dsp_calibration/code}
#     source "$cdir/phaseC_check.tcl"
#
#  1. xsim (standalone xvlog/xelab/xsim in $odir/sim): tb_fold_decode3 drives
#     fold3w_vectors.txt (8000 vectors, 1361 invalid; labels = fold_model3)
#     through fold_decode3 and compares fine AND valid on every vector.
#  2. Same OOC flow for fold_decode2 (reference) and fold_decode3:
#     synth_design -> cell counts + post-synth reg->reg WNS
#     opt_design + place_design -> "Slice LUTs" after packing (closer to the
#     routed report) + post-place reg->reg WNS.
# Paste the PHASE C SUMMARY block.
# =============================================================================
if {![info exists cdir]} { error "set cdir first" }
set odir {D:/vivado_work/ooc_phaseC}
set sdir "$odir/sim"
file mkdir $sdir
set part xc7s50csga324-1
set summary {}
set here [pwd]

# ---------------------------------------------------------------- 1. xsim
foreach f {bubble_correction.v fold_decode3.v tb_fold_decode3.v fold3w_vectors.txt} {
    file copy -force [file join $cdir $f] [file join $sdir $f]
}
set xb [file nativename [file join $::env(XILINX_VIVADO) bin]]
cd $sdir
proc xrun {args} {
    set rc [catch {exec cmd.exe /c {*}$args} out]
    return [list $rc $out]
}
set r1 [xrun "$xb\\xvlog.bat" bubble_correction.v fold_decode3.v tb_fold_decode3.v]
set r2 [xrun "$xb\\xelab.bat" tb_fold_decode3 -s tb3 -debug off]
set r3 [xrun "$xb\\xsim.bat" tb3 -R]
cd $here
lappend summary "xvlog rc=[lindex $r1 0]  xelab rc=[lindex $r2 0]  xsim rc=[lindex $r3 0]"
set tbl {}
foreach l [split [lindex $r3 1] "\n"] { if {[string match "*TB*" $l]} { lappend tbl "  $l" } }
if {[llength $tbl] == 0} {
    lappend summary "  no TB lines -- tail of the tool output:"
    foreach r [list $r1 $r2 $r3] { foreach l [lrange [split [lindex $r 1] "\n"] end-8 end] { lappend summary "    $l" } }
} else { set summary [concat $summary $tbl] }

# ---------------------------------------------------------------- 2. OOC
proc ncells {flt} { return [llength [get_cells -quiet -hierarchical -filter $flt]] }
proc rr_wns {} {
    set p [get_timing_paths -quiet -setup -max_paths 1 -from [all_registers] -to [all_registers]]
    if {[llength $p]} { return "[get_property SLACK $p] ns ([get_property LOGIC_LEVELS $p] lvl)" }
    return "n/a"
}
proc slice_luts {} {
    set s [report_utilization -return_string]
    if {[regexp {Slice LUTs\*?\s*\|\s*(\d+)} $s -> v]} { return $v }
    return "?"
}
proc run_dec {tag top} {
    global cdir odir part summary
    catch {close_design}
    catch {close_project}
    create_project -in_memory -part $part
    set here [pwd]
    cd $cdir
    foreach f [list bubble_correction.v $top.v] { read_verilog $f }
    cd $here
    synth_design -mode out_of_context -top $top -part $part -flatten_hierarchy rebuilt
    create_clock -period 5.000 -name clk [get_ports clk]
    report_utilization -file "$odir/${tag}_synth_util.rpt"
    set cells [ncells {PRIMITIVE_GROUP == LUT}]
    set ff    [ncells {PRIMITIVE_GROUP == FLOP_LATCH}]
    set c4    [ncells {REF_NAME == CARRY4}]
    set ws    [rr_wns]
    set sl_s  [slice_luts]
    set pl "place failed"
    if {[catch {opt_design; place_design} err] == 0} {
        report_utilization    -file "$odir/${tag}_place_util.rpt"
        report_timing_summary -max_paths 5 -file "$odir/${tag}_place_timing.rpt"
        set pl "Slice LUTs [slice_luts]  WNS(reg-reg, post-place) [rr_wns]"
    } else { set pl "place failed: [lindex [split $err \n] 0]" }
    lappend summary [format "%-5s %-13s synth: LUT cells %4d  Slice LUTs %4s  FF %4d  CARRY4 %3d  WNS(reg-reg) %s" \
        $tag $top $cells $sl_s $ff $c4 $ws]
    lappend summary "      $pl"
}
run_dec dec2 fold_decode2
run_dec dec3 fold_decode3

puts "\n==================== PHASE C SUMMARY (paste this) ===================="
puts "Vivado [version -short], part $part, OOC, clk 5.000 ns"
foreach l $summary { puts $l }
puts "reports: $odir"
puts "======================================================================="
