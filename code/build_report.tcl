# =============================================================================
# build_report.tcl -- one-shot report + gate for a finished impl_1 build.
# Run in the Vivado GUI Tcl console with the project open:
#
#   set cdir {D:/vivado_work/TDC_code/single tdl/design_code_with_dsp_calibration/code}
#   set h   7039878          ;# git hash the build was made from (EDIT)
#   set tag fold_zc5p2       ;# fold_zc5p2 (DUMP=0) or fold_zc5p2_dump (DUMP=1)
#   source "$cdir/build_report.tcl"
#
# What it does (nothing here changes the project or the run):
#   1. prints and checks the build config: defines FOLD FOLD_Z CAP2, generic
#      EVENT_SRC=4 SYNC_TAP=30 DUAL_SNAP=1 and DUMP matching the tag
#      (tag *_dump* -> DUMP=1, else DUMP=0); impl_1 complete and not stale
#   2. opens impl_1 if it is not the current design
#   3. sources check_placement_fold.tcl and check_pulse_width.tcl; checks that
#      each channel has exactly one loop_en flop (fold.xdc false-path pattern
#      *chan_*/*loop_en*_reg) and that it drives that channel's u_ret/I1
#   4. writes ../data/util_<tag>_<h>.txt (report_utilization -hierarchical) and
#      reads the chan_a / chan_b / top rows (Total LUTs, FFs)
#   5. writes ../data/build_<tag>_<h>.txt (summary: config, WNS/WHS, both gates,
#      per-corner pulse lines, utilization, C)
#   6. ONLY if every check passed: copies impl_1/tdc_dual_board.bit to
#      $bitdir/<tag>_<h>.bit (default D:/vivado_work/bitstreams). A failing
#      build never gets a bitstream copy, so it cannot reach the board by name.
# Overrides (set before sourcing): bitdir, allow_stale 1 (copy even if impl_1
# NEEDS_REFRESH; the summary records it).
# =============================================================================
foreach br_v {cdir h tag} {
    if {![info exists $br_v]} { error "build_report.tcl: set $br_v first (see header)" }
}
if {[regexp {[<>]} "$h$tag"]} { error "build_report.tcl: h/tag contain < or > (placeholder not edited?)" }
if {![regexp {^[0-9a-f]{7,40}$} $h]} { error "build_report.tcl: h = '$h' is not a git hash" }
if {![info exists bitdir]}      { set bitdir {D:/vivado_work/bitstreams} }
if {![info exists allow_stale]} { set allow_stale 0 }
set br_ddir [file normalize [file join $cdir .. data]]
set br_fail {}
set br_out  {}
proc br_say {msg} { global br_out; lappend br_out $msg; puts $msg }

# ---------------------------------------------------------------- 1. config
set br_run     [get_runs impl_1]
set br_status  [get_property STATUS $br_run]
set br_refresh [get_property NEEDS_REFRESH $br_run]
set br_defs    [get_property verilog_define [current_fileset]]
set br_gen     [get_property generic [current_fileset]]
br_say "=== build_report: tag $tag  hash $h  ([clock format [clock seconds] -format {%Y-%m-%d %H:%M}])"
br_say "impl_1 status: $br_status   NEEDS_REFRESH: $br_refresh"
br_say "verilog_define: $br_defs"
br_say "generic: $br_gen"

set br_names {}
foreach d $br_defs { lappend br_names [lindex [split $d =] 0] }
foreach d {FOLD FOLD_Z CAP2} {
    if {[lsearch -exact $br_names $d] < 0} { lappend br_fail "define $d missing" }
}
foreach {k v} {EVENT_SRC 4 SYNC_TAP 30 DUAL_SNAP 1} {
    if {![regexp "(^|\\s)$k=(\\d+)" $br_gen -> - got]} { lappend br_fail "generic $k missing"
    } elseif {$got != $v} { lappend br_fail "generic $k=$got, want $v" }
}
set br_want_dump [expr {[string match *dump* $tag] ? 1 : 0}]
if {![regexp {(^|\s)DUMP=(\d+)} $br_gen -> - br_dump]} {
    lappend br_fail "generic DUMP missing"; set br_dump ?
} elseif {$br_dump != $br_want_dump} {
    lappend br_fail "generic DUMP=$br_dump but tag '$tag' wants DUMP=$br_want_dump"
}
# Step 4 keys (absent = 0 = the netlist before Step 4)
foreach k {LOOP_MODE COARSE_MODE DT_MODE} {
    set br_$k 0
    regexp "(^|\\s)$k=(\\d+)" $br_gen -> - br_$k
}
br_say "step 4: LOOP_MODE $br_LOOP_MODE  COARSE_MODE $br_COARSE_MODE  DT_MODE $br_DT_MODE"
set br_want_dt [string match *_dt* $tag]
if {$br_want_dt != ($br_DT_MODE == 1)} {
    lappend br_fail "generic DT_MODE=$br_DT_MODE but tag '$tag' [expr {$br_want_dt ? {wants DT_MODE=1} : {wants DT_MODE=0 (DT builds use a tag with _dt)}}]"
}
if {$br_DT_MODE == 1 && ($br_LOOP_MODE != 2 || $br_COARSE_MODE != 1)} {
    lappend br_fail "DT_MODE=1 needs LOOP_MODE=2 and COARSE_MODE=1 (got $br_LOOP_MODE / $br_COARSE_MODE)"
}
if {$br_DT_MODE == 1} {
    set br_dtx 0
    foreach f [get_files -quiet -of_objects [get_filesets constrs_1]] {
        if {[file tail $f] eq "dt_ro.xdc" && [get_property IS_ENABLED $f]} { set br_dtx 1 }
    }
    if {!$br_dtx} { lappend br_fail "DT_MODE=1 but dt_ro.xdc is not an enabled constraint file" }
}
if {![string match "*write_bitstream Complete*" $br_status]} {
    lappend br_fail "impl_1 is not complete through write_bitstream ($br_status)"
}
if {$br_refresh} {
    if {$allow_stale} { br_say "WARNING: impl_1 NEEDS_REFRESH=1 (sources/config changed after the build); allow_stale=1"
    } else { lappend br_fail "impl_1 NEEDS_REFRESH=1: project config changed after this build (printed generic/defines may not be what was built)" }
}

# ---------------------------------------------------------------- 2. open
set br_cur ""
catch {set br_cur [get_property NAME [current_design]]}
if {$br_cur ne "impl_1"} {
    br_say "opening impl_1 (current design: '$br_cur')"
    open_run impl_1
}

# ---------------------------------------------------------------- 3. gates
set bad {}; set pw_bad {}; set pw_res [dict create]
source [file join $cdir check_placement_fold.tcl]
source [file join $cdir check_pulse_width.tcl]
set br_wns [get_property STATS.WNS $br_run]
set br_whs [get_property STATS.WHS $br_run]
if {[llength $bad]}    { lappend br_fail "check_placement_fold: [llength $bad] problems: [join $bad {; }]" }
if {[llength $pw_bad]} { lappend br_fail "check_pulse_width: [llength $pw_bad] problems: [join $pw_bad {; }]" }
if {$br_wns eq "" || $br_wns < 0} { lappend br_fail "WNS $br_wns < 0" }
if {$br_whs eq "" || $br_whs < 0} { lappend br_fail "WHS $br_whs < 0" }
br_say "placement: [expr {[llength $bad] ? "FAIL ([llength $bad])" : "PASS"}]  ($n_ok / $n_lines LOC/BEL matched)"
br_say "WNS $br_wns ns   WHS $br_whs ns"
foreach ch {chan_a chan_b} {
    if {[dict exists $pw_res $ch]} {
        lassign [dict get $pw_res $ch] wlo whi wline
        br_say [format "pulse %s: %.1f .. %.1f taps   |%s" $ch $wlo $whi $wline]
    } else { br_say "pulse $ch: no result"; lappend br_fail "no pulse-width result for $ch" }
}
br_say "pulse gate: [expr {[llength $pw_bad] ? "FAIL ([llength $pw_bad])" : "PASS"}]"
# loop_en: one flop per channel (same pattern as fold.xdc's false path), driving its own u_ret
set br_le_ok 1
foreach ch {chan_a chan_b} {
    set le  [get_cells -quiet -hier -filter "NAME =~ core/${ch}/*loop_en*_reg && IS_PRIMITIVE"]
    set ret [get_cells -quiet core/$ch/tdl_inst/u_ret]
    set drv ""
    if {[llength $ret] == 1} {
        set n   [get_nets -quiet -of_objects [get_pins -quiet $ret/I1]]
        set drv [get_cells -quiet -of_objects [get_pins -quiet -leaf -of_objects $n -filter {DIRECTION == OUT}]]
    }
    br_say "loop_en $ch: flop {[join $le { }]}  u_ret/I1 driven by {$drv}"
    if {[llength $le] != 1} {
        set br_le_ok 0; lappend br_fail "loop_en $ch: [llength $le] cells match *loop_en*_reg (want 1)"
    } elseif {$drv ne $le} {
        set br_le_ok 0; lappend br_fail "loop_en $ch: u_ret/I1 driven by '$drv', not its own flop '$le'"
    }
}
br_say "loop_en: [expr {$br_le_ok ? "PASS" : "FAIL"}]"

# ---------------------------------------------------------------- 4. utilization
file mkdir $br_ddir
set br_uf [file join $br_ddir "util_${tag}_${h}.txt"]
report_utilization -hierarchical -file $br_uf
proc br_util_rows {path names} {
    # returns dict name -> {lut ff}; Vivado hierarchical table: | Instance | Module | Total LUTs | ... | FFs | ...
    set fh [open $path r]; set txt [read $fh]; close $fh
    set il -1; set iff -1; set res [dict create]
    foreach ln [split $txt "\n"] {
        set ln [string trimright $ln "\r"]
        if {![string match "|*|" [string trim $ln]]} { continue }
        set cols {}
        foreach c [lrange [split [string trim $ln] |] 1 end-1] { lappend cols [string trim $c] }
        if {[lindex $cols 0] eq "Instance"} {
            set il [lsearch -exact $cols "Total LUTs"]; set iff [lsearch -exact $cols "FFs"]; continue
        }
        if {$il < 0 || $iff < 0} { continue }
        # tolerate "chan_a", "core/chan_a", "(chan_a)"
        set nm [string trim [lindex $cols 0] "()"]
        set nm [lindex [split $nm /] end]
        if {[lsearch -exact $names $nm] >= 0 && ![dict exists $res $nm]} {
            dict set res $nm [list [lindex $cols $il] [lindex $cols $iff]]
        }
    }
    return $res
}
set br_u [br_util_rows $br_uf {tdc_dual_board chan_a chan_b}]
foreach nm {chan_a chan_b tdc_dual_board} {
    if {[dict exists $br_u $nm]} {
        lassign [dict get $br_u $nm] l f
        if {[string is integer -strict $l] && [string is integer -strict $f]} {
            br_say [format "util %-15s LUT %5d  FF %5d  C = %5d" $nm $l $f [expr {$l + $f}]]
        } else { br_say "util $nm: unparsed '$l' '$f'" }
    } else {
        br_say "WARNING: util $nm: row not found in $br_uf (read it by hand; this does not block the bitstream)"
    }
}

# ---------------------------------------------------------------- 5/6. verdict, copy
set br_bit [file join [get_property DIRECTORY $br_run] tdc_dual_board.bit]
if {![file exists $br_bit]} { lappend br_fail "no bitstream at $br_bit" }
if {[llength $br_fail] == 0} {
    file mkdir $bitdir
    set br_dst [file join $bitdir "${tag}_${h}.bit"]
    file copy -force $br_bit $br_dst
    br_say "bitstream: [clock format [file mtime $br_bit] -format {%Y-%m-%d %H:%M:%S}], [file size $br_bit] bytes -> $br_dst"
    br_say "BUILD REPORT: ALL CHECKS PASS"
} else {
    foreach b $br_fail { br_say "  FAIL: $b" }
    br_say "BUILD REPORT: FAIL ([llength $br_fail] problems) -- bitstream NOT copied, do not put this build on the board"
}
set br_sf [file join $br_ddir "build_${tag}_${h}.txt"]
set fh [open $br_sf w]; puts $fh [join $br_out "\n"]; close $fh
puts "summary -> $br_sf"
puts "utilization -> $br_uf"
