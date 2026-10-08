# =============================================================================
# route_c.tcl -- impl_1 ROUTE_DESIGN post-hook (step 5, self-timed node C).
#
# The C_SRC tap -> u_c/I0 net is untimed (its startpoint is the async hit), so
# the router treats it as don't-care -- attempt 2 routed it longer than the
# ~1.3 ns budget and C never fired in time. set_max_delay cannot bind here (no
# valid startpoint). Instead: rip up that one connection and re-route it in
# DELAY MODE (route_design -pins ... -max_delay, ps), then fix the route.
#
# Acts only when u_c/I0 is driven by a CARRY4 (self-timed C). With C_SRC = -1
# (hit-driven C, step 4) it does nothing, so the hook can stay installed.
#
# Install once (Vivado Tcl console, project open):
#   set_property STEPS.ROUTE_DESIGN.TCL.POST "$cdir/route_c.tcl" [get_runs impl_1]
# Remove:
#   set_property STEPS.ROUTE_DESIGN.TCL.POST {} [get_runs impl_1]
# =============================================================================
set rc_target_ps 300
foreach rc_ch {chan_a chan_b} {
    set rc_p [get_pins -quiet core/$rc_ch/tdl_inst/u_c/I0]
    if {[llength $rc_p] != 1} { puts "ROUTE_C $rc_ch: u_c/I0 not found -- skipped"; continue }
    set rc_n [get_nets -of_objects $rc_p]
    set rc_drv [get_cells -quiet -of_objects [get_pins -quiet -leaf -of_objects $rc_n -filter {DIRECTION == OUT}]]
    if {[get_property REF_NAME $rc_drv] ne "CARRY4"} {
        puts "ROUTE_C $rc_ch: u_c driven by [get_property REF_NAME $rc_drv] (hit-driven C) -- skipped"
        continue
    }
    set_property IS_ROUTE_FIXED 0 $rc_n
    route_design -unroute -pins $rc_p
    route_design -pins $rc_p -max_delay $rc_target_ps
    if {[get_property ROUTE_STATUS $rc_n] ne "ROUTED"} {
        puts "ROUTE_C $rc_ch: delay-mode route left $rc_n [get_property ROUTE_STATUS $rc_n] -- normal route"
        route_design -nets $rc_n
    }
    set_property IS_ROUTE_FIXED 1 $rc_n
    puts "ROUTE_C $rc_ch: $rc_n re-routed (target $rc_target_ps ps), status [get_property ROUTE_STATUS $rc_n]"
}
