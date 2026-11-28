# =============================================================================
# fold.xdc -- FOLD builds only (enable together with tdl_loc_fold.xdc; disable
# tdl_loc.xdc). The two folding loops are deliberate combinational loops.
# =============================================================================
set_property ALLOW_COMBINATORIAL_LOOPS TRUE [get_nets -hier -filter {NAME =~ *tdl_inst/co[*]}]
set_property ALLOW_COMBINATORIAL_LOOPS TRUE [get_nets -hier -filter {NAME =~ *tdl_inst/s0}]
# loop_en (clk200 flop) -> u_ret -> chain: never a timed path.
# The flop sits in a generate block, so Vivado names it <chan>/g_loop0.loop_en_reg
# or <chan>/g_loop2.loop_en_q_reg; the old pattern *chan_*/loop_en_reg matched
# neither (critical warning on e17c222 / c6745ae). build_report.tcl checks that this
# pattern finds exactly one flop per channel.
set_false_path -from [get_cells -hier -filter {NAME =~ *chan_*/*loop_en*_reg}]
