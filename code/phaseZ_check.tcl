# =============================================================================
# phaseZ_check.tcl -- Option 3 encoder (fold_decode_z). No project change.
# Run in a "Vivado 2025.2 Tcl Shell" (non-project mode):
#     set cdir {D:/vivado_work/TDC_code/single tdl/design_code_with_dsp_calibration/code}
#     source "$cdir/phaseZ_check.tcl"
#  1. xsim tb_fold_decode_z on fold_z_vectors.txt (7177 vectors: 1177 real ea73937
#     snapshots + synthetic + fuzz; labels from fold_model_z.py), fine AND valid.
#  2. Same OOC flow for fold_decode2 (reference) and fold_decode_z with M = 8 and 4:
#     synth (LUT cells, FF, CARRY4, reg->reg WNS) -> opt + place (Slice LUTs, WNS).
# Paste the PHASE Z SUMMARY block.
# =============================================================================
if {![info exists cdir]} { error "set cdir first" }
set odir {D:/vivado_work/ooc_phaseZ}
set sdir "$odir/sim"
file mkdir $sdir
set part xc7s50csga324-1
set summary {}
set here [pwd]

foreach f {fold_decode_z.v tb_fold_decode_z.v fold_z_vectors.txt} {
    file copy -force [file join $cdir $f] [file join $sdir $f]
}
set xb [file nativename [file join $::env(XILINX_VIVADO) bin]]
proc xrun {args} { set rc [catch {exec cmd.exe /c {*}$args} out]; return [list $rc $out] }
cd $sdir
set r1 [xrun "$xb\\xvlog.bat" fold_decode_z.v tb_fold_decode_z.v]
set r2 [xrun "$xb\\xelab.bat" tb_fold_decode_z -s tbz -debug off]
set r3 [xrun "$xb\\xsim.bat" tbz -R]
cd $here
lappend summary "xvlog rc=[lindex $r1 0]  xelab rc=[lindex $r2 0]  xsim rc=[lindex $r3 0]"
set tbl {}
foreach l [split [lindex $r3 1] "\n"] { if {[string match "*TB*" $l]} { lappend tbl "  $l" } }
if {[llength $tbl] == 0} {
    lappend summary "  no TB lines -- tail of the tool output:"
    foreach r [list $r1 $r2 $r3] { foreach l [lrange [split [lindex $r 1] "\n"] end-8 end] { lappend summary "    $l" } }
} else { set summary [concat $summary $tbl] }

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
proc run_dec {tag top files generics} {
    global cdir odir part summary
    catch {close_design}
    catch {close_project}
    create_project -in_memory -part $part
    set here [pwd]
    cd $cdir
    foreach f $files { read_verilog $f }
    cd $here
    set gargs {}
    foreach g $generics { lappend gargs -generic $g }
    synth_design -mode out_of_context -top $top -part $part -flatten_hierarchy rebuilt {*}$gargs
    create_clock -period 5.000 -name clk [get_ports clk]
    report_utilization -file "$odir/${tag}_synth_util.rpt"
    set cells [ncells {PRIMITIVE_GROUP == LUT}]
    set ff    [ncells {PRIMITIVE_GROUP == FLOP_LATCH}]
    set c4    [ncells {REF_NAME == CARRY4}]
    set ws    [rr_wns]
    set sl_s  [slice_luts]
    if {[catch {opt_design; place_design} err] == 0} {
        report_utilization    -file "$odir/${tag}_place_util.rpt"
        report_timing_summary -max_paths 5 -file "$odir/${tag}_place_timing.rpt"
        set pl "Slice LUTs [slice_luts]  WNS(reg-reg, post-place) [rr_wns]"
    } else { set pl "place failed: [lindex [split $err \n] 0]" }
    lappend summary [format "%-6s %-14s synth: LUT cells %4d  Slice LUTs %4s  FF %4d  CARRY4 %3d  WNS(reg-reg) %s" \
        $tag $top $cells $sl_s $ff $c4 $ws]
    lappend summary "       $pl"
}
run_dec dec2  fold_decode2  {bubble_correction.v fold_decode2.v} {}
run_dec decz8 fold_decode_z {fold_decode_z.v} {M=8}
run_dec decz4 fold_decode_z {fold_decode_z.v} {M=4}

puts "\n==================== PHASE Z SUMMARY (paste this) ===================="
puts "Vivado [version -short], part $part, OOC, clk 5.000 ns"
foreach l $summary { puts $l }
puts "reports: $odir"
puts "======================================================================="
