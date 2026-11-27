# =============================================================================
# dt_ro.xdc -- ONLY for DT_MODE = 1 builds (Step 4 dead-time measurement).
# Enable together with ro_multi.xdc (EVENT_SRC = 4). Disable in every other build
# (the cells do not exist there and the commands below would find nothing).
# =============================================================================

# The programmable ring (dt_pulse_gen: NAND + 36 inverters + 16:1 feedback mux) is a
# deliberate combinational loop. The mux may be split into LUT6/MUXF7/MUXF8 with
# nets of Vivado's choosing, so the property goes on every net of the generator.
set_property ALLOW_COMBINATORIAL_LOOPS TRUE [get_nets -hier -filter {NAME =~ *dt_gen/*}]

# The ring output clocks the generator's burst FSM (sync, counter, gate).
# 5 ns: the fastest setting (7 stages + mux) runs at roughly 6-8 ns.
create_clock -name dt_ro_clk -period 5.000 [get_pins -hier -filter {NAME =~ *dt_gen/u_tap/O}]
set_clock_groups -asynchronous \
    -group [get_clocks dt_ro_clk] \
    -group [get_clocks -of_objects [get_pins -hier -filter {NAME =~ *mmcm_adv_inst/CLKOUT0}]] \
    -group [get_clocks -of_objects [get_pins -hier -filter {NAME =~ *mmcm_adv_inst/CLKOUT1}]]

# burst request: clk200 toggle -> 3-FF synchroniser in the ring domain
set_property ASYNC_REG true [get_cells -hier -filter {NAME =~ *dt_gen/rq_reg*}]
# period select (clk200 flops) -> feedback mux inside the ring: changed only between
# bursts, never a timed path (same idea as sw_s2 -> source mux in ro_multi.xdc)
set_false_path -from [get_cells -hier -filter {NAME =~ *dt_meas/sel_reg*}]

# Keep the ring in the left column block, away from the chains and from pb_ro7 /
# pb_ro11 (ro_multi.xdc: SLICE_X0Y100:SLICE_X11Y149).
create_pblock pb_dtro
add_cells_to_pblock pb_dtro [get_cells -hier -filter {NAME =~ *dt_gen/* && IS_PRIMITIVE}]
resize_pblock pb_dtro -add {SLICE_X0Y75:SLICE_X11Y99}
