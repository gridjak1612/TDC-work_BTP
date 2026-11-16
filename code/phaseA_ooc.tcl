# =============================================================================
# phaseA_ooc.tcl -- Phase A cost analysis (NO design change).
#
# Run in a SEPARATE "Vivado 2025.2 Tcl Shell" (non-project mode), NOT in the
# GUI Tcl console with the project open:
#     set cdir {D:/vivado_work/TDC_code/single tdl/design_code_with_dsp_calibration/code}
#     source "$cdir/phaseA_ooc.tcl"
#
# Out-of-context synthesis, part xc7s50csga324-1, clock 5.000 ns on port clk:
#   R1 dec_flat   fold_decode2        -flatten_hierarchy rebuilt  (reference total)
#   R2 dec_hier   fold_decode2_hier   -flatten_hierarchy none     (per-function split)
#   R3 snap_flat  snapshot_fold       WIDTH=176 DEPTH=4 HIT_BIT=8
#   R4 csnap_flat snapshot_pipeline   WIDTH=14  DEPTH=4           (coarse_snap)
# Reports go to $odir; a summary is printed at the end -- paste that block.
# Timing is a POST-SYNTH estimate (no placement/routing); only reg->reg paths.
# =============================================================================
if {![info exists cdir]} { error "set cdir first" }
set odir {D:/vivado_work/ooc_phaseA}
file mkdir $odir
set part xc7s50csga324-1
set summary {}

proc ncells {flt} { return [llength [get_cells -quiet -hierarchical -filter $flt]] }

proc run_ooc {tag top files flat generics} {
    global cdir odir part summary
    catch {close_design}
    catch {close_project}
    create_project -in_memory -part $part
    # read_verilog takes a LIST of files: a path with a space ("single tdl")
    # splits in two. Read bare file names from inside code/ instead.
    set here [pwd]
    cd $cdir
    foreach f $files { read_verilog $f }
    cd $here
    set gargs {}
    foreach g $generics { lappend gargs -generic $g }
    synth_design -mode out_of_context -top $top -part $part -flatten_hierarchy $flat {*}$gargs
    create_clock -period 5.000 -name clk [get_ports clk]
    report_utilization                              -file "$odir/${tag}_util.rpt"
    report_utilization -hierarchical -hierarchical_depth 4 -file "$odir/${tag}_util_hier.rpt"
    report_timing_summary -max_paths 5              -file "$odir/${tag}_timing.rpt"

    set lut  [ncells {PRIMITIVE_GROUP == LUT}]
    set ff   [ncells {PRIMITIVE_GROUP == FLOP_LATCH}]
    set srl  [ncells {REF_NAME =~ SRL*}]
    set c4   [ncells {REF_NAME == CARRY4}]
    set mf7  [ncells {REF_NAME == MUXF7}]
    set mf8  [ncells {REF_NAME == MUXF8}]
    set p    [get_timing_paths -quiet -setup -max_paths 1 -from [all_registers] -to [all_registers]]
    set wns  [expr {[llength $p] ? [get_property SLACK $p] : "n/a"}]
    set lvl  [expr {[llength $p] ? [get_property LOGIC_LEVELS $p] : "n/a"}]
    lappend summary [format "%-10s %-18s LUT %4d  FF %4d  SRL %3d  CARRY4 %3d  MUXF7 %3d  MUXF8 %3d  WNS(reg-reg, post-synth) %s ns  levels %s" \
        $tag $top $lut $ff $srl $c4 $mf7 $mf8 $wns $lvl]

    # per-submodule LUT / CARRY4 / FF (top-level hierarchical instances only)
    if {$flat eq "none"} {
        set inst_lut 0
        foreach h [lsort [get_cells -quiet -filter {IS_PRIMITIVE == 0}]] {
            set n  [llength [get_cells -quiet -hierarchical -filter "PRIMITIVE_GROUP == LUT && NAME =~ $h/*"]]
            set k  [llength [get_cells -quiet -hierarchical -filter "REF_NAME == CARRY4 && NAME =~ $h/*"]]
            set m  [llength [get_cells -quiet -hierarchical -filter "(REF_NAME == MUXF7 || REF_NAME == MUXF8) && NAME =~ $h/*"]]
            set inst_lut [expr {$inst_lut + $n}]
            lappend summary [format "    %-8s (%-12s) LUT %4d  CARRY4 %3d  MUXF %3d" \
                $h [get_property REF_NAME [get_cells $h]] $n $k $m]
        }
        set top_lut [expr {$lut - $inst_lut}]
        lappend summary [format "    %-8s (%-12s) LUT %4d  (glue in top)  FF %4d (all FFs are in top)" "<top>" $top $top_lut $ff]
    }
}

run_ooc dec_flat   fold_decode2      {bubble_correction.v fold_decode2.v}      rebuilt {}
run_ooc dec_hier   fold_decode2_hier {bubble_correction.v fold_decode2_hier.v} none    {}
run_ooc snap_flat  snapshot_fold     {snapshot_fold.v}                         rebuilt {WIDTH=176 DEPTH=4 HIT_BIT=8}
run_ooc csnap_flat snapshot_pipeline {snapshot.v}                              rebuilt {WIDTH=14 DEPTH=4}

puts "\n==================== PHASE A SUMMARY (paste this) ===================="
puts "Vivado [version -short], part $part, OOC, clk 5.000 ns"
foreach l $summary { puts $l }
puts "reports: $odir"
puts "======================================================================="
