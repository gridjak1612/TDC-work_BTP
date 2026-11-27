#!/bin/sh
iverilog -g2012 -DXILINX_SIMULATOR -DFOLD_Z -DCAP2 "$@" -o tbcm tb_coarse_mode.v tdc_channel_fold.v fold_tdl.v \
  carry4_dly.v tdc_frontend.v capture_controller.v capture_fold2.v snapshot_fold.v snapshot.v \
  fold_decode_z.v fold_decode2.v bubble_correction.v fold_decode.v coarse_counter.v interval_calculator.v && vvp -n tbcm
