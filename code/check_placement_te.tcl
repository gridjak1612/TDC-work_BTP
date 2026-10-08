# =============================================================================
# check_placement_te.tcl -- step 6b (TE) builds. After open_run impl_1:
#   source "$cdir/check_placement_te.tcl"
# 1. every LOC/BEL in tdl_loc_te.xdc
# 2. node C: u_c in the C slice, drives S directly, C's DI tied to 1
# 3. predicted lap-0 pulse width w0 = C_TAP - (d_C - d_A)/tau in BOTH delay
#    corners, d_A = hit -> CYINIT, d_C = hit -> u_c -> S, tau = CARRY4 CI->CO3/4
#    of the same corner. FAIL outside [w_min, w_max]: below ~35 the decode
#    degrades (fold_model3 sweep), above ~80 the falling edge leaves the
#    416-tap chain late in the window.
# 4. hit tie: chain A CYINIT <- u_hit_a, chain B CYINIT <- u_hit_b,
#    u_hit_b/I0 <- u_hit_a (every tied source shares one hit net)
# =============================================================================
set xdc_path [file join [file dirname [info script]] tdl_loc_te.xdc]
set c_tap 36
set w_min 35
set w_max 80
set fh [open $xdc_path r]
set n_lines 0; set n_ok 0; set bad {}
while {[gets $fh line] >= 0} {
    if {![regexp {^\s*set_property\s+(LOC|BEL)\s+(\S+)\s+\[get_cells\s+\{([^\}]+)\}\]} \
            $line -> prop want name]} { continue }
    incr n_lines
    set cc [get_cells -quiet $name]
    if {[llength $cc] != 1} { lappend bad "MISSING  $name"; continue }
    set got [get_property $prop $cc]
    if {$got eq $want} { incr n_ok } else { lappend bad "$prop  $name  want=$want  got=$got" }
}
close $fh
puts "tdl_loc_te.xdc: $n_lines LOC/BEL constraints, matched $n_ok"

proc te_driver {pin} {
    set net [get_nets -quiet -of_objects [get_pins -quiet $pin]]
    if {[llength $net] != 1} { return "" }
    return [get_cells -quiet -of_objects [get_pins -quiet -leaf -of_objects $net -filter {DIRECTION == OUT}]]
}
proc te_netd {pin key} {
    set p [get_pins -quiet $pin]
    set d [lindex [get_net_delays -quiet -of_objects [get_nets -of_objects $p] -to $p] 0]
    if {$d eq ""} { return "" }
    return [get_property $key $d]
}
proc te_arc {from to key} {
    set a [lindex [get_timing_arcs -quiet -from [get_pins $from] -to [get_pins $to]] 0]
    if {$a eq ""} { return "" }
    return [expr {1000.0 * [get_property $key $a]}]
}

set c_c4  [expr {$c_tap / 4}]
set c_bit [expr {$c_tap % 4}]
set c_bel [lindex {SLICEL.A6LUT SLICEL.B6LUT SLICEL.C6LUT SLICEL.D6LUT} $c_bit]
set ua [get_cells -quiet -hier -filter {NAME =~ *u_hit_a}]
set ub [get_cells -quiet -hier -filter {NAME =~ *u_hit_b}]
if {[llength $ua] != 1 || [llength $ub] != 1} { lappend bad "u_hit_a / u_hit_b not found (EVENT_SRC must be 4)" }

foreach ch {chan_a chan_b} {
    set t "core/$ch/tdl_inst"
    set c  [get_cells -quiet "$t/g_c4\[$c_c4\].u_c4"]
    set uc [get_cells -quiet $t/u_c]
    if {[llength $c] != 1 || [llength $uc] != 1} { lappend bad "$ch: C CARRY4 or u_c not found"; continue }
    puts "$ch: C (tap $c_tap) at [get_property LOC $c] S$c_bit, u_c at [get_property LOC $uc] ([get_property BEL $uc])"
    if {[get_property LOC $c] ne [get_property LOC $uc]} { lappend bad "$ch: u_c not in the C slice" }
    if {[get_property BEL $uc] ne $c_bel} { lappend bad "$ch: u_c not on $c_bel" }
    if {[te_driver "$t/g_c4\[$c_c4\].u_c4/S\[$c_bit\]"] ne $uc} { lappend bad "$ch: C S$c_bit not driven by u_c" }
    set dnet [get_nets -quiet -of_objects [get_pins -quiet "$t/g_c4\[$c_c4\].u_c4/DI\[$c_bit\]"]]
    if {[llength $dnet] != 1 || [get_property TYPE $dnet] ne "POWER"} { lappend bad "$ch: C DI$c_bit not tied to 1" }

    # hit tie
    set drv [te_driver "$t/g_c4\[0\].u_c4/CYINIT"]
    set want [expr {$ch eq "chan_a" ? $ua : $ub}]
    puts "$ch: CYINIT driven by $drv"
    if {$drv ne $want} { lappend bad "$ch: CYINIT driven by '$drv', want '$want'" }
    if {[te_driver "$t/u_c/I0"] ne $want} { lappend bad "$ch: u_c/I0 not on the same hit net as CYINIT" }

    # predicted width, both corners
    foreach corner {SLOW FAST} {
        set dA  [te_netd "$t/g_c4\[0\].u_c4/CYINIT" ${corner}_MAX]
        set dN  [te_netd "$t/u_c/I0" ${corner}_MAX]
        set dS  [te_netd "$t/g_c4\[$c_c4\].u_c4/S\[$c_bit\]" ${corner}_MAX]
        set dL  [te_arc "$t/u_c/I0" "$t/u_c/O" DELAY_${corner}_MAX_RISE]
        set dC4 [te_arc "$t/g_c4\[10\].u_c4/CI" "$t/g_c4\[10\].u_c4/CO\[3\]" DELAY_${corner}_MAX_RISE]
        if {$dA eq "" || $dN eq "" || $dS eq "" || $dL eq "" || $dC4 eq ""} {
            lappend bad "$ch: $corner delays unreadable"; continue
        }
        set tau [expr {$dC4 / 4.0}]
        set dC  [expr {$dN + $dL + $dS}]
        set w0  [expr {$c_tap - ($dC - $dA) / $tau}]
        puts [format "%s %s: hit->CYINIT %.0f ps, hit->u_c->S %.0f ps (net %.0f + LUT %.0f + %.0f), tau %.1f ps -> w0 %.1f taps" \
                  $ch $corner $dA $dC $dN $dL $dS $tau $w0]
        if {$w0 < $w_min || $w0 > $w_max} {
            lappend bad "$ch: $corner predicted width [format %.1f $w0] outside $w_min..$w_max taps"
        }
    }
}
if {[llength $ub] == 1 && [te_driver "[get_property NAME $ub]/I0"] ne $ua} { lappend bad "u_hit_b/I0 not driven by u_hit_a" }
foreach corner {SLOW FAST} {
    set a [te_netd "core/chan_a/tdl_inst/g_c4\[0\].u_c4/CYINIT" ${corner}_MAX]
    set b1 [te_netd "[get_property NAME $ub]/I0" ${corner}_MAX]
    set b2 [te_arc "[get_property NAME $ub]/I0" "[get_property NAME $ub]/O" DELAY_${corner}_MAX_RISE]
    set b3 [te_netd "core/chan_b/tdl_inst/g_c4\[0\].u_c4/CYINIT" ${corner}_MAX]
    if {$a ne "" && $b1 ne "" && $b2 ne "" && $b3 ne ""} {
        puts [format "tied A-B launch skew (%s, info only): A %.0f ps, B %.0f ps -> B later by %.0f ps" \
                  $corner $a [expr {$b1 + $b2 + $b3}] [expr {$b1 + $b2 + $b3 - $a}]]
    }
}
puts "impl_1 WNS: [get_property STATS.WNS [get_runs impl_1]] ns"
if {[llength $bad] == 0} {
    puts "PASS: TE placement, node C, predicted width and hit tie as constrained"
} else {
    foreach b $bad { puts "  $b" }
    puts "FAIL: [llength $bad] problems"
}
