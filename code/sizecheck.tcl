# =============================================================================
# sizecheck.tcl -- size-reduction plan, Steps 1 + 3: simulation and
# out-of-context size/timing. Changes nothing in the project.
# v2: tb_cap2_channel runs its default NHITS (cmd.exe split "NHITS=300");
#     fold.xdc's loop_en false path + loop properties applied before timing
#     (v1's -4.7 ns / 74 lvl channel WNS was loop_en -> u_ret -> chain);
#     summary adds Slices, C = Slice LUTs + FF, and the worst path's endpoints;
#     fold_decode_z default M = 4, channel runs at Z_M = 4 plus one at Z_M = 8.
# v3: M = 4 dropped (its stage 1 was never timed standalone: the decoder input
#     is a port, and v1/v2 reported reg->reg only; in context it is -9.7 ns).
#     Standalone decoder runs now get input delay 0.5 ns / output delay 0 and
#     report the worst path of ANY kind; channel runs stay reg->reg. Every run
#     prints the worst slack into each fold_decode_z stage (S1..S4).
#     fold_decode_z v3: S2/S3 rebalanced (latency 4 kept).
# v4: fold_decode_z ARCH 2 (A/B split S1) is the default; decz8v3 keeps ARCH 1;
#     stage lines keyed on lc_1 (both ARCHs); input delay on input ports only.
#
# Run in a "Vivado 2025.2 Tcl Shell" (non-project mode), NOT the GUI console
# with the project open:
#     set cdir {D:/vivado_work/TDC_code/single tdl/design_code_with_dsp_calibration/code}
#     source "$cdir/sizecheck.tcl"
#
#  1. xsim tb_fold_decode_z : 7177 vectors (fold_z_vectors.txt, M = 8 labels), fine AND valid
#  2. xsim tb_cap2_channel  : 1500 hits, two full channels on the behavioural
#                             delay line, current capture vs CAP2, FOLD_Z decoder;
#                             coarse/fine/valid/snapshot must be identical
#  3. OOC synth + opt + place, clk 5.000 ns:
#       dec2      fold_decode2             (reference decoder)
#       decz8     fold_decode_z M = 8 (v3, rebalanced S2/S3)
#       ch_ref    whole channel, today      (fold_decode2 + 6-stage capture)
#       ch_z      whole channel, FOLD_Z, M = 8         (Step 2)
#       ch_zc     whole channel, FOLD_Z + CAP2, M = 8  (Step 3)
#     Channel runs use ooc_chan_wrap (raw_out unconnected = a DUMP = 0 build).
#     Per run: LUT cells, FF, CARRY4 (the channel includes the 88 delay-line
#     CARRY4s), then after placement Slice LUTs, Slices, C = Slice LUTs + FF,
#     and the worst reg->reg path (slack, levels, start -> end).
# Paste the SIZE CHECK SUMMARY block. Reports: D:/vivado_work/sizecheck
# =============================================================================
if {![info exists cdir]} { error "set cdir first" }
set odir {D:/vivado_work/sizecheck}
set sdir "$odir/sim"
file mkdir $sdir
set part xc7s50csga324-1
set summary {}
set here [pwd]

# ------------------------------------------------------------------ simulation
foreach f {fold_decode_z.v tb_fold_decode_z.v fold_z_vectors.txt tb_cap2_channel.v tdc_channel_fold.v
           fold_tdl.v carry4_dly.v tdc_frontend.v capture_controller.v capture_fold2.v snapshot_fold.v
           snapshot.v fold_decode2.v bubble_correction.v fold_decode.v coarse_counter.v} {
    file copy -force [file join $cdir $f] [file join $sdir $f]
}
set xb [file nativename [file join $::env(XILINX_VIVADO) bin]]
proc xrun {args} { set rc [catch {exec cmd.exe /c {*}$args} out]; return [list $rc $out] }
proc tblines {tag r1 r2 r3} {
    global summary
    lappend summary "$tag: xvlog rc=[lindex $r1 0]  xelab rc=[lindex $r2 0]  xsim rc=[lindex $r3 0]"
    set n 0
    foreach l [split [lindex $r3 1] "\n"] { if {[string match "*TB*" $l]} { lappend summary "  $l"; incr n } }
    if {$n == 0} {
        lappend summary "  no TB lines -- tail of the tool output:"
        foreach r [list $r1 $r2 $r3] { foreach l [lrange [split [lindex $r 1] "\n"] end-8 end] { lappend summary "    $l" } }
    }
}
cd $sdir
set a1 [xrun "$xb\\xvlog.bat" fold_decode_z.v tb_fold_decode_z.v]
set a2 [xrun "$xb\\xelab.bat" tb_fold_decode_z -s tbz -debug off]
set a3 [xrun "$xb\\xsim.bat" tbz -R]
set b1 [xrun "$xb\\xvlog.bat" -d FOLD_Z tb_cap2_channel.v tdc_channel_fold.v fold_tdl.v carry4_dly.v tdc_frontend.v \
            capture_controller.v capture_fold2.v snapshot_fold.v snapshot.v fold_decode_z.v fold_decode2.v \
            bubble_correction.v fold_decode.v coarse_counter.v]
set b2 [xrun "$xb\\xelab.bat" tb_cap2_channel -s tbc -debug off]
set b3 [xrun "$xb\\xsim.bat" tbc -R]
cd $here
tblines "tb_fold_decode_z" $a1 $a2 $a3
tblines "tb_cap2_channel " $b1 $b2 $b3

# ------------------------------------------------------------------ OOC size
proc ncells {flt} { return [llength [get_cells -quiet -hierarchical -filter $flt]] }
proc rr_wns {all} {
    if {$all} {
        set p [get_timing_paths -quiet -setup -max_paths 1]
    } else {
        set p [get_timing_paths -quiet -setup -max_paths 1 -from [all_registers] -to [all_registers]]
    }
    if {[llength $p]} {
        set sp [get_property NAME [get_property STARTPOINT_PIN $p]]
        set ep [get_property NAME [get_property ENDPOINT_PIN $p]]
        return [list [get_property SLACK $p] [get_property LOGIC_LEVELS $p] $sp $ep]
    }
    return [list n/a - - -]
}
proc util_val {s label} {
    # first row "| <label> | <used> |" of report_utilization
    if {[regexp -line "^\\|\\s*${label}\\*?\\s*\\|\\s*(\\d+)" $s -> v]} { return $v }
    return "?"
}
# fold.xdc, applied to the OOC netlist: the loops are deliberate and loop_en
# (clk flop) -> u_ret -> chain is never a timed path.
proc fold_xdc {} {
    set n1 [get_nets -quiet -hier -filter {NAME =~ *tdl_inst/co[*]}]
    set n2 [get_nets -quiet -hier -filter {NAME =~ *tdl_inst/s0}]
    if {[llength $n1]} { set_property ALLOW_COMBINATORIAL_LOOPS TRUE $n1 }
    if {[llength $n2]} { set_property ALLOW_COMBINATORIAL_LOOPS TRUE $n2 }
    set le [get_cells -quiet -hier -filter {NAME =~ *loop_en_reg}]
    if {[llength $le]} { set_false_path -from $le }
    return [llength $le]
}
# worst setup slack into each fold_decode_z stage (empty for fold_decode2)
proc stage_slack {} {
    set out {}
    if {![llength [get_cells -quiet -hier -filter {NAME =~ *lc_1_reg*}]]} { return "" }
    foreach {st pat} {S1 {*_1_reg*} S2 {*_2_reg*} S3 {*_3_reg*} S4 {*/fine_reg* fine_reg* */valid_reg* valid_reg*}} {
        set cells {}
        foreach pp $pat {
            foreach c [get_cells -quiet -hier -filter "NAME =~ $pp && IS_SEQUENTIAL"] {
                if {[string match {*dec_inst*} $c] || ![string match {*/*} $c]} { lappend cells $c }
            }
        }
        if {![llength $cells]} { continue }
        set p [get_timing_paths -quiet -setup -max_paths 1 -to $cells]
        if {[llength $p]} { lappend out "$st [get_property SLACK $p]/[get_property LOGIC_LEVELS $p]lvl" }
    }
    return [join $out "  "]
}
proc run_ooc {tag top files generics defines} {
    global cdir odir part summary
    catch {close_design}
    catch {close_project}
    create_project -in_memory -part $part
    set here [pwd]
    cd $cdir
    foreach f $files { read_verilog $f }
    cd $here
    set args {}
    foreach g $generics { lappend args -generic $g }
    foreach d $defines  { lappend args -verilog_define $d }
    if {[catch {synth_design -mode out_of_context -top $top -part $part -flatten_hierarchy rebuilt {*}$args} err]} {
        lappend summary [format "%-7s synth FAILED: %s" $tag [lindex [split $err \n] 0]]
        return
    }
    create_clock -period 5.000 -name clk [get_ports clk]
    set nle [fold_xdc]
    set dec_only [expr {$top ne "ooc_chan_wrap"}]
    if {$dec_only} {
        # standalone decoder: the input port stands for a register (capture
        # stage) -> time port -> S1 too; 0.5 ns ~ clock-to-out + local route
        set_input_delay  -clock clk 0.5 [get_ports -filter {DIRECTION == IN && NAME != clk}]
        set_output_delay -clock clk 0.0 [all_outputs]
    }
    report_utilization -file "$odir/${tag}_synth_util.rpt"
    set cells [ncells {PRIMITIVE_GROUP == LUT}]
    set ff    [ncells {PRIMITIVE_GROUP == FLOP_LATCH}]
    set c4    [ncells {REF_NAME == CARRY4}]
    set srl   [ncells {REF_NAME =~ SRL*}]
    if {[catch {opt_design; place_design} err] == 0} {
        report_utilization -file "$odir/${tag}_place_util.rpt"
        report_utilization -hierarchical -hierarchical_depth 3 -file "$odir/${tag}_place_util_hier.rpt"
        report_timing_summary -max_paths 5 -file "$odir/${tag}_place_timing.rpt"
        set u   [report_utilization -return_string]
        set sl  [util_val $u {Slice LUTs}]
        set sc  [util_val $u {Slice}]
        set ffp [util_val $u {Slice Registers}]
        set cc  [expr {[string is integer -strict $sl] && [string is integer -strict $ffp] ? $sl + $ffp : "?"}]
        lassign [rr_wns $dec_only] wns lvl sp ep
        set fpnote [expr {$nle ? "  (loop_en false-pathed)" : ($dec_only ? "  (all paths, in 0.5 / out 0)" : "")}]
        lappend summary [format "%-7s LUT cells %4d  FF %4d  CARRY4 %3d  SRL %3d | Slice LUTs %4s  Slices %4s  C %4s | WNS %s ns (%s lvl)%s" \
            $tag $cells $ff $c4 $srl $sl $sc $cc $wns $lvl $fpnote]
        lappend summary "          worst: $sp -> $ep"
        set ss [stage_slack]
        if {$ss ne ""} { lappend summary "          stages (slack ns/levels): $ss" }
    } else {
        lappend summary [format "%-7s LUT cells %4d  FF %4d  CARRY4 %3d  SRL %3d | place failed: %s" \
            $tag $cells $ff $c4 $srl [lindex [split $err \n] 0]]
    }
}
set chan_files {ooc_chan_wrap.v tdc_channel_fold.v fold_tdl.v tdc_frontend.v capture_controller.v capture_fold2.v
                snapshot_fold.v snapshot.v fold_decode_z.v fold_decode2.v bubble_correction.v fold_decode.v}
run_ooc dec2   fold_decode2  {bubble_correction.v fold_decode2.v} {}    {}
run_ooc decz8  fold_decode_z {fold_decode_z.v}                    {M=8} {}
run_ooc decz8v3 fold_decode_z {fold_decode_z.v}                   {M=8 ARCH=1} {}
run_ooc ch_ref ooc_chan_wrap $chan_files {}                    {}
run_ooc ch_z   ooc_chan_wrap $chan_files {FINE_BITS=11 Z_M=8}    {FOLD_Z=1}
run_ooc ch_zc  ooc_chan_wrap $chan_files {FINE_BITS=11 Z_M=8}    {FOLD_Z=1 CAP2=1}

puts "\n==================== SIZE CHECK SUMMARY (paste this) ===================="
puts "Vivado [version -short], part $part, OOC, clk 5.000 ns"
foreach l $summary { puts $l }
puts "reports: $odir"
puts "==========================================================================="
