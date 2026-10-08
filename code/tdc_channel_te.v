`timescale 1ns/1ps
// =============================================================================
// tdc_channel_te -- ONE TDC channel, step 6b: NON-FOLDED two-edge control.
//   te_tdl (104 CARRY4 = 416 taps, node C at C_TAP, hit-driven as in fold 4)
//   -> all 416 taps sampled -> te_decode (fine = rising + falling position).
//
// Purpose: separate "two edges help" from "folding saves taps". Same node C
// (tap 36) and the same sum-of-positions code as fold step 4, but no return
// path: the pulse simply runs up a longer chain. 416 taps so the leading
// (falling) edge, ~58 taps ahead of the front, stays inside the chain for the
// whole 5 ns window (front <= ~330 taps).
//
// Drop-in for tdc_channel_fold (same ports). Capture as the fold channel:
// SYNC_TAP 30, DUAL_SNAP decided on HIT_TAP 8 (taps below C behave like the
// fold's launch section: 0 before the hit, 1 after it).
// =============================================================================
module tdc_channel_te #(
    parameter integer NUM_CARRY4   = 104,
    parameter integer TDL_WIDTH    = 416,
    parameter integer FINE_BITS    = 10,
    parameter integer COARSE_BITS  = 14,
    parameter integer CAPTURE_LAG  = 4,
    parameter integer FINE_LATENCY = 12,   // te_decode is 5 deep
    parameter integer SYNC_TAP     = 30,
    parameter integer DUAL_SNAP    = 1,
    parameter integer HIT_TAP      = 8,
    parameter integer C_TAP        = 36,
    parameter integer RAW_W        = 176
)(
    input  wire                    clk,
    input  wire                    rst,
    input  wire                    event_in,
    input  wire                    clear_status,
    input  wire [COARSE_BITS-1:0]  coarse_count,
    output wire [COARSE_BITS-1:0]  coarse_out,
    output wire [FINE_BITS-1:0]    fine_out,
    output wire                    valid_out,
    output wire                    ready,
    output wire                    done,
    output wire [RAW_W-1:0]        raw_out
);
    wire event_cond;
    tdc_frontend frontend_inst (.event_in(event_in), .event_out(event_cond));

    wire [TDL_WIDTH-1:0] tdl_taps;
    te_tdl #(.NUM_CARRY4(NUM_CARRY4), .C_TAP(C_TAP)) tdl_inst (
        .trigger(event_cond), .taps(tdl_taps));

    wire sync_src = tdl_taps[SYNC_TAP];

    wire capture_enable;
    capture_controller cap_ctrl_inst (
        .capture_clk(clk), .rst(rst), .stop_pulse(sync_src),
        .clear_status(clear_status), .capture_enable(capture_enable), .done(done));

    wire [TDL_WIDTH-1:0] sampled;
    wire                 prev_hit;
    wire                 use_prev = (DUAL_SNAP != 0) && prev_hit;

    snapshot_fold #(.WIDTH(TDL_WIDTH), .DEPTH(CAPTURE_LAG), .HIT_BIT(HIT_TAP)) tap_snap_inst (
        .clk(clk), .rst(rst), .capture_enable(capture_enable), .use_prev(use_prev),
        .din(tdl_taps), .captured(sampled), .prev_hit(prev_hit));

    snapshot_pipeline #(.WIDTH(COARSE_BITS), .DEPTH(CAPTURE_LAG)) coarse_snap_inst (
        .clk(clk), .rst(rst), .capture_enable(capture_enable),
        .din(coarse_count), .captured(coarse_out),
        .use_prev(use_prev), .top_now());

    assign raw_out = sampled[RAW_W-1:0];

    te_decode #(.W(TDL_WIDTH), .FINE_BITS(FINE_BITS)) dec_inst (
        .clk(clk), .rst(rst), .sampled(sampled), .fine(fine_out), .valid(valid_out));

    reg [FINE_LATENCY-1:0] cap_pipe;
    always @(posedge clk) begin
        if (rst) cap_pipe <= {FINE_LATENCY{1'b0}};
        else     cap_pipe <= {cap_pipe[FINE_LATENCY-2:0], capture_enable};
    end
    assign ready = cap_pipe[FINE_LATENCY-1];

    generate if (SYNC_TAP >= C_TAP || HIT_TAP >= C_TAP || TDL_WIDTH != 4 * NUM_CARRY4 ||
                 FINE_LATENCY < 8) begin : g_bad
        TDC_CHANNEL_TE_BAD_PARAMS u_err ();
    end endgenerate
endmodule
