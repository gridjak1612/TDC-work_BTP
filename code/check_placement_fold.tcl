# =============================================================================
# check_placement_fold.tcl -- FOLD builds. After open_run impl_1:
#   source {D:/vivado_work/TDC_code/single tdl/design_code_with_dsp_calibration/code/check_placement_fold.tcl}
# Verifies every LOC/BEL in tdl_loc_fold.xdc; that u_ret sits in its chain's B
# slice (CARRY4 #8) and drives S0 directly; step 3: that u_c sits in the C slice
# and drives C's S pin directly, and C's DI is tied to 1. Prints the WNS.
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
set c_tap 44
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
}
puts "impl_1 WNS: [get_property STATS.WNS [get_runs impl_1]] ns"
if {[llength $bad] == 0} {
    puts "PASS: fold placement is exactly as constrained"
} else {
    foreach b $bad { puts "  $b" }
    puts "FAIL: [llength $bad] problems"
}
