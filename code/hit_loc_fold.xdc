# =============================================================================
# hit_loc_fold.xdc -- FOLD + EVENT_SRC = 4 builds (with tdl_loc_fold.xdc).
# Pins each chain's last hit LUT (core/g_mux.u_hit_*, tdc_dual_top.v) in the
# slice that shares a CLB with node C (u_c, C_TAP 36 -> CARRY4 #9, row Y51).
#
# Why: that LUT drives both CYINIT (tap 0, row Y42) and u_c (row Y51). The
# negative pulse is born with
#     width = (route LUT -> CYINIT) + 36 taps - (route LUT -> u_c) - LUT(u_c)
# Unplaced, the router gave chain A +46..+60 ps of skew in one build (pulse
# ~32 taps) and much more in another (~49 taps); pulses narrower than the
# counting-tap pitch (22) then broke the code. Next to u_c, the u_c branch is
# short and the CYINIT branch ~9 rows long in every build.
# Verify after implementation with check_pulse_width.tcl (target >= 42 taps).
# If the width comes out too small or too large, move the Y here (higher Y =
# longer CYINIT branch) and rebuild; do not touch the chain.
# =============================================================================
set_property LOC SLICE_X36Y51 [get_cells {core/g_mux.u_hit_a}]
set_property BEL A6LUT        [get_cells {core/g_mux.u_hit_a}]
set_property LOC SLICE_X49Y51 [get_cells {core/g_mux.u_hit_b}]
set_property BEL A6LUT        [get_cells {core/g_mux.u_hit_b}]
