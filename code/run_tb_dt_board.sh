#!/bin/sh
# Icarus run of tb_dt_board. sim_clk_wiz_0_icarus.v stands in for the clk_wiz_0 IP:
# Icarus only, never add it to the Vivado project.
iverilog -g2012 -DXILINX_SIMULATOR -DFOLD -DFOLD_Z -DCAP2 "$@" -o tbdtb tb_dt_board.v sim_clk_wiz_0_icarus.v \
  tdc_dual_board.v tdc_dual_top.v tdc_channel_fold.v fold_tdl.v carry4_dly.v tdc_frontend.v \
  capture_controller.v capture_fold2.v snapshot_fold.v snapshot.v fold_decode_z.v fold_decode2.v \
  bubble_correction.v fold_decode.v coarse_counter.v interval_calculator.v calibration.v uart.v dump_tx.v \
  ring_osc_event.v dt_pulse_gen.v dt_measure.v && vvp -n tbdtb
