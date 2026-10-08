# =============================================================================
# check_placement_fold.tcl -- FOLD builds. After open_run impl_1:
#   source {D:/vivado_work/TDC_code/single tdl/design_code_with_dsp_calibration/code/check_placement_fold.tcl}
# Verifies every LOC/BEL in tdl_loc_fold.xdc; that u_ret sits in its chain's B
# slice (CARRY4 #8) and drives S0 directly; step 3: that u_c sits in the C slice
# and drives C's S pin directly, and C's DI is tied to 1. Prints the WNS.
# Step 5 (c_src >= 0): u_c/I0 is driven by launch tap c_src, and the untimed
# C path d_C = net(c_src -> u_c/I0) + LUT + net(u_c -> S) is reported with
# the predicted lap-0 pulse width w0 = (c_tap - c_src) - d_C/tau, where tau is
# the CARRY4 CI->CO3 delay / 4 in the SAME delay corner (ratio, not absolute).
# FAIL if w0 < 35 taps (fold_model3 --w0 sweep: decode degrades below ~35).
# =============================================================================
set xdc_path [file join [file dirname [info script]] tdl_loc_fold.xdc]
set fh [open $xdc_path r]
set n_lines 0
set n_ok 0
set bad {}
while {[gets $fh line] >= 0} {
    if {![regexp {^\s*set_property\s+(LOC|BEL)\s+(\S+)\s+\[get_cells\s+\{([^\}]+)\}\]} \
            $line -> prop want name]} { continue }
    incr n_lines
    set c [get_cells -quiet $name]
    if {[llength $c] != 1} { lappend bad "MISSING  $name"; continue }
    set got [get_property $prop $c]
    if {$got eq $want} { incr n_ok } else { lappend bad "$prop  $name  want=$want  got=$got" }
}
close $fh
puts "tdl_loc_fold.xdc: $n_lines LOC/BEL constraints, matched $n_ok"
# Step 3: node C. MUST match C_TAP in tdc_channel_fold.v / gen_fold_loc.py.
set c_tap 92
set c_src 4      ;# -1 = hit-driven C (step 4). MUST match C_SRC in tdc_channel_fold.v
set w0_min 35
set c_c4  [expr {$c_tap / 4}]
set c_bit [expr {$c_tap % 4}]
set c_bel [lindex {SLICEL.A6LUT SLICEL.B6LUT SLICEL.C6LUT SLICEL.D6LUT} $c_bit]

# Leaf cell driving a pin's net (to catch an inserted pass-through LUT).
proc pin_driver {pin} {
    set net [get_nets -quiet -of_objects [get_pins -quiet $pin]]
    if {[llength $net] != 1} { return "" }
    set drv [get_pins -quiet -leaf -of_objects $net -filter {DIRECTION == OUT}]
    return [get_cells -quiet -of_objects $drv]
}
# Worst MAX-type delay property of a delay object, in ps (ns values scaled).
proc worst_ps {obj} {
    set best ""
    foreach pr [list_property $obj] {
        if {![string match -nocase *MAX* $pr]} { continue }
        set v [get_property $pr $obj]
        if {![string is double -strict $v]} { continue }
        if {$v < 10.0} { set v [expr {$v * 1000.0}] }
        if {$best eq "" || $v > $best} { set best $v }
    }
    return $best
}
proc show_props {tag obj} {
    set s ""
    foreach pr [list_property $obj] { append s " $pr=[get_property $pr $obj]" }
    puts "    $tag:$s"
}
proc pin_net_type {pin} {
    set net [get_nets -quiet -of_objects [get_pins -quiet $pin]]
    if {[llength $net] != 1} { return "NONE" }
    return [get_property TYPE $net]
}

foreach ch {chan_a chan_b} {
    set b   [get_cells -quiet "core/$ch/tdl_inst/g_c4\[8\].u_c4"]
    set ret [get_cells -quiet core/$ch/tdl_inst/u_ret]
    if {[llength $b] != 1 || [llength $ret] != 1} { lappend bad "$ch: B CARRY4 or u_ret not found"; continue }
    set bl [get_property LOC $b]
    set rl [get_property LOC $ret]
    puts "$ch: B at $bl, u_ret at $rl ([get_property BEL $ret])"
    if {$bl ne $rl} { lappend bad "$ch: u_ret not in the B slice" }
    if {[get_property BEL $ret] ne "SLICEL.A6LUT"} { lappend bad "$ch: u_ret not on A6LUT" }
    set d [pin_driver "core/$ch/tdl_inst/g_c4\[8\].u_c4/S\[0\]"]
    if {$d ne $ret} { lappend bad "$ch: B S0 driven by '$d', not u_ret" }

    # node C
    set c  [get_cells -quiet "core/$ch/tdl_inst/g_c4\[$c_c4\].u_c4"]
    set uc [get_cells -quiet core/$ch/tdl_inst/u_c]
    if {[llength $c] != 1 || [llength $uc] != 1} { lappend bad "$ch: C CARRY4 or u_c not found"; continue }
    set cl [get_property LOC $c]
    set ul [get_property LOC $uc]
    puts "$ch: C (tap $c_tap) at $cl S$c_bit, u_c at $ul ([get_property BEL $uc])"
    if {$cl ne $ul} { lappend bad "$ch: u_c not in the C slice" }
    if {[get_property BEL $uc] ne $c_bel} { lappend bad "$ch: u_c not on $c_bel" }
    set d [pin_driver "core/$ch/tdl_inst/g_c4\[$c_c4\].u_c4/S\[$c_bit\]"]
    if {$d ne $uc} { lappend bad "$ch: C S$c_bit driven by '$d', not u_c" }
    set dt [pin_net_type "core/$ch/tdl_inst/g_c4\[$c_c4\].u_c4/DI\[$c_bit\]"]
    puts "$ch: C DI$c_bit net type $dt (want POWER = tied 1)"
    if {$dt ne "POWER"} { lappend bad "$ch: C DI$c_bit is $dt, not tied to 1" }

    # step 5: self-timed C source and the untimed d_C path
    if {$c_src >= 0} {
        set s_c4 [expr {$c_src / 4}]
        set s_cell [get_cells -quiet "core/$ch/tdl_inst/g_c4\[$s_c4\].u_c4"]
        set p_in  [get_pins -quiet core/$ch/tdl_inst/u_c/I0]
        set p_out [get_pins -quiet core/$ch/tdl_inst/u_c/O]
        set p_s   [get_pins -quiet "core/$ch/tdl_inst/g_c4\[$c_c4\].u_c4/S\[$c_bit\]"]
        set d [pin_driver $p_in]
        if {$d ne $s_cell} { lappend bad "$ch: u_c/I0 driven by '$d', not CARRY4 #$s_c4 (tap $c_src)"; continue }
        set n1 [get_nets -of_objects $p_in]
        set drvpin [get_pins -leaf -of_objects $n1 -filter {DIRECTION == OUT}]
        puts "$ch: u_c/I0 <- $drvpin (want CO\[[expr {$c_src % 4}]\]), net $n1, [get_property ROUTE_STATUS $n1], fixed=[get_property IS_ROUTE_FIXED $n1], LUT pin [get_site_pins -quiet -of_objects $p_in]"
        set nd1 [lindex [get_net_delays -quiet -of_objects $n1 -to $p_in] 0]
        set nd2 [lindex [get_net_delays -quiet -of_objects [get_nets -of_objects $p_out] -to $p_s] 0]
        set arc [lindex [get_timing_arcs -quiet -from $p_in -to $p_out] 0]
        set ccell [get_cells "core/$ch/tdl_inst/g_c4\[10\].u_c4"]
        set carc [lindex [get_timing_arcs -quiet -from [get_pins $ccell/CI] -to [get_pins "$ccell/CO\[3\]"]] 0]
        foreach {tag o} [list "net src->u_c" $nd1 "LUT u_c" $arc "net u_c->S" $nd2 "CARRY4 CI->CO3" $carc] {
            if {$o eq ""} { puts "    $tag: (no delay object)"; continue }
            show_props $tag $o
        }
        if {$nd1 eq "" || $nd2 eq "" || $arc eq "" || $carc eq ""} {
            lappend bad "$ch: could not read all d_C delays -- paste the lines above"; continue
        }
        set dn1 [worst_ps $nd1]; set dl [worst_ps $arc]; set dn2 [worst_ps $nd2]; set dc [worst_ps $carc]
        if {$dn1 eq "" || $dl eq "" || $dn2 eq "" || $dc eq ""} {
            lappend bad "$ch: delay properties not numeric -- paste the lines above"; continue
        }
        set dC  [expr {$dn1 + $dl + $dn2}]
        set tau [expr {$dc / 4.0}]
        set w0  [expr {($c_tap - $c_src) - $dC / $tau}]
        puts [format "%s: d_C = %.0f + %.0f + %.0f = %.0f ps (worst corner), tau %.1f ps -> d_C %.1f taps, predicted w0 %.1f taps (need >= %d)" \
                  $ch $dn1 $dl $dn2 $dC $tau [expr {$dC / $tau}] $w0 $w0_min]
        if {$w0 < $w0_min} { lappend bad "$ch: predicted lap-0 width [format %.1f $w0] < $w0_min taps (d_C too long)" }
    }
}
puts "impl_1 WNS: [get_property STATS.WNS [get_runs impl_1]] ns"
if {[llength $bad] == 0} {
    puts "PASS: fold placement is exactly as constrained"
} else {
    foreach b $bad { puts "  $b" }
    puts "FAIL: [llength $bad] problems"
}
