# =============================================================================
# check_pulse_width.tcl -- FOLD (TWO_EDGE) builds. After open_run impl_1, next
# to check_placement_fold.tcl:
#   source "$cdir/check_pulse_width.tcl"
# Predicts each chain's negative-pulse birth width from the ROUTED delays and
# FAILs the build if a chain is outside [WMIN, WMAX] taps.
#
#   width_taps = C_TAP + ( d(hit -> CYINIT) - d(hit -> u_c/I0) - d(u_c I0->O)
#                          - d(s_c -> C's S pin) ) / TAP_PS
#
# The front leaves tap 0 when the hit reaches CYINIT and needs C_TAP taps to
# reach node C; the falling edge is launched at C when the hit has gone through
# u_c. Calibration (2026-11-17, v5 DUMP build 2c347a8, chain A): predicted
# 31..35 taps over the four delay corners, measured median 30..34 in the dump.
# Needed: the narrowest pulses sit ~17 taps below the median (both dumps), and
# every pulse must stay wider than the counting-tap pitch CNT_STEP = 22, so the
# median must be >= ~42 taps. WMAX keeps the pulse well inside a lap.
# 2026-11-17: C_TAP 36 -> 44 after build 4243a6b (hit LUT pinned at Y51)
# predicted A 38.2..38.7 / B 41.8..46.3 taps, i.e. below WMIN.
# Also checks that the hit LUT (core/g_mux.u_hit_*) landed where
# hit_loc_fold.xdc put it, if that file is in use.
# =============================================================================
set C_TAP  44        ;# must match tdc_channel_fold.v / gen_fold_loc.py
set TAP_PS 17.3      ;# ps per tap (dump_taps: 17.26)
set WMIN   42
set WMAX   75
set LUT_FALLBACK {FAST_MIN 40 FAST_MAX 60 SLOW_MIN 100 SLOW_MAX 124}   ;# ps, only if arcs are unreadable

proc pw_ps {v} {
    # timing-arc delays may come in ns (a LUT is < 1 ns), net delays come in ps
    if {$v eq ""} { return "" }
    if {$v < 5.0} { return [expr {$v * 1000.0}] }
    return [expr {double($v)}]
}
proc pw_net {pin corner} {
    set p [get_pins -quiet $pin]
    if {![llength $p]} { return "" }
    set n [get_nets -quiet -of_objects $p]
    if {![llength $n]} { return "" }
    set d [get_net_delays -quiet -of_objects $n -to $p]
    if {![llength $d]} { return "" }
    set v [get_property $corner $d]
    if {$v eq ""} { return "" }
    return [expr {double($v)}]          ;# get_net_delays reports ps
}
proc pw_lut {cell corner} {
    # u_c I0 -> O, the larger of rise/fall for this corner
    set arcs [get_timing_arcs -quiet -from [get_pins -quiet $cell/I0] -to [get_pins -quiet $cell/O]]
    set best ""
    foreach a $arcs {
        foreach pr [list_property $a] {
            if {[string match -nocase "DELAY_${corner}_*" $pr]} {
                set v [pw_ps [get_property $pr $a]]
                if {$v ne "" && ($best eq "" || $v > $best)} { set best $v }
            }
        }
    }
    return $best
}

set pw_bad {}
set pw_res [dict create]   ;# ch -> {wlo whi corner_line}, read by build_report.tcl
set c_c4  [expr {$C_TAP / 4}]
set c_bit [expr {$C_TAP % 4}]
foreach {ch hit_cell want_loc} {chan_a core/g_mux.u_hit_a SLICE_X36Y53 chan_b core/g_mux.u_hit_b SLICE_X49Y53} {
    set t "core/$ch/tdl_inst"
    set cy  "$t/g_c4\[0\].u_c4/CYINIT"
    set uc  "$t/u_c/I0"
    set sc  "$t/g_c4\[$c_c4\].u_c4/S\[$c_bit\]"
    # where does the hit come from?
    set drv [get_cells -quiet -of_objects [get_pins -quiet -leaf -filter {DIRECTION == OUT} \
                -of_objects [get_nets -quiet -of_objects [get_pins -quiet $cy]]]]
    set hc [get_cells -quiet $hit_cell]
    if {[llength $hc]} {
        set loc [get_property LOC $hc]; set bel [get_property BEL $hc]
        puts "$ch: hit LUT $hit_cell at $loc ($bel); CYINIT driven by [get_property NAME $drv]"
        if {$loc ne $want_loc} { lappend pw_bad "$ch: hit LUT at $loc, want $want_loc (hit_loc_fold.xdc not applied?)" }
        if {[get_property NAME $drv] ne [get_property NAME $hc]} { lappend pw_bad "$ch: CYINIT is not driven by $hit_cell" }
    } else {
        puts "$ch: no $hit_cell in this netlist (old RTL?); CYINIT driven by [get_property NAME $drv] at [get_property LOC $drv]"
    }
    set ws {}
    set line "$ch:"
    foreach corner {FAST_MIN FAST_MAX SLOW_MIN SLOW_MAX} {
        set dA [pw_net $cy $corner]
        set dC [pw_net $uc $corner]
        set dS [pw_net $sc $corner]
        set dL [pw_lut "$t/u_c" $corner]
        if {$dL eq ""} { set dL [dict get $LUT_FALLBACK $corner]; set lnote "*" } else { set lnote "" }
        if {$dA eq "" || $dC eq "" || $dS eq ""} { lappend pw_bad "$ch: missing net delay ($corner)"; continue }
        set w [expr {$C_TAP + ($dA - $dC - $dL - $dS) / $TAP_PS}]
        lappend ws $w
        append line [format "  %s skew %+.0f ps lut %.0f%s -> %.1f taps" $corner [expr {$dA - $dC}] $dL $lnote $w]
    }
    puts $line
    if {[llength $ws]} {
        set wlo [tcl::mathfunc::min {*}$ws]; set whi [tcl::mathfunc::max {*}$ws]
        puts [format "%s: predicted pulse width %.1f .. %.1f taps (need %d .. %d)" $ch $wlo $whi $WMIN $WMAX]
        dict set pw_res $ch [list $wlo $whi $line]
        if {$wlo < $WMIN} { lappend pw_bad [format "%s: pulse too narrow (%.1f < %d taps)" $ch $wlo $WMIN] }
        if {$whi > $WMAX} { lappend pw_bad [format "%s: pulse too wide (%.1f > %d taps)" $ch $whi $WMAX] }
    }
}
if {[llength $pw_bad] == 0} {
    puts "PULSE WIDTH PASS"
} else {
    foreach b $pw_bad { puts "  $b" }
    puts "PULSE WIDTH FAIL: [llength $pw_bad] problems"
}
