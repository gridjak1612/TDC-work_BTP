`timescale 1ns/1ps
// =============================================================================
// tdc_channel_fold -- ONE TDC channel on a FOLDING delay line (folding steps 2-3).
//   TWO_EDGE = 1 (step 3): fold_tdl launches a negative pulse per hit (node C
//   at C_TAP, see fold_tdl) and decodes it with fold_decode2 (rising-edge
//   reference). Counting taps 168+22j, j<8 (176 sampled bits).
//
// Drop-in for tdc_channel (same ports, FINE_BITS = 10). Differences:
//   single_tdl        -> fold_tdl        (return path D -> B, loop_en gate)
//   352 sampled taps  -> 175: launch 0..31, fold 32..167, counting 168+30j
//   snapshot_pipeline -> snapshot_fold   (DUAL_SNAP decides on launch tap 8)
//   bubble+popcount   -> fold_decode     (lap count + position, latency 10)
//   loop_en flop      : closed only while armed AND the event line has been
//                       seen low (synchronised tap 30); opened at capture.
//   raw_out           : the captured 159-bit snapshot (for the DUMP build)
//
// Geometry (from the return-path probe, tau 17.26 ps/tap):
//   B = tap 32, D = tap 96 (K = 64), E = tap 167 (fold 136 taps; laps measured
//   112-131 taps, so the fold is never empty and lap boundaries overlap).
// The coarse counter, capture controller and pairing are untouched.
// =============================================================================
module tdc_channel_fold #(
    parameter integer NUM_CARRY4   = 88,
    parameter integer TDL_WIDTH    = 352,
    parameter integer FINE_BITS    = 10,
    parameter integer COARSE_BITS  = 14,
    parameter integer CAPTURE_LAG  = 4,
    parameter integer FINE_LATENCY = 12,   // fold_decode is 10 deep
    parameter integer SYNC_TAP     = 30,   // must stay inside the launch section
    parameter integer DUAL_SNAP    = 1,
    parameter integer B_C4         = 8,    // B = tap 32
    parameter integer K            = 64,   // B -> D
    parameter integer FOLD_W       = 136,  // B .. E (rev 2: > longest lap)
    parameter integer NCNT         = 8,    // step 3: 8 counting taps
    parameter integer CNT_STEP     = 22,   // 168 + 22j <= 322; < narrowest pulse in the counting region (~40)
    parameter integer OVL_TOP      = 28,   // fold_decode: older edge sits above FOLD_W-OVL_TOP in an overlap
    parameter integer HIT_TAP      = 8,
    parameter integer TWO_EDGE     = 1,    // step 3: two-edge launch
    parameter integer C_TAP        = 44,   // node C, B < C < D
    parameter integer Z_M          = 8,    // FOLD_Z: fold_decode_z sub-segments (8; M = 4 fails timing in stage 1)
    parameter integer Z_ARCH       = 3,    // FOLD_Z: fold_decode_z structure (3 = v5, latency 5; 1 = v3, latency 4)
    // ---- Step 4 (dead time); all defaults = the netlist before Step 4 ----
    // LOOP_MODE   0: loop opened at capture (done), closed again once the event is
    //                seen low through hs0/hs1 (tap SYNC_TAP).
    //             2: loop always closed (TWO_EDGE only). The follow-type return
    //                (u_ret INIT 4'b1011) has one static state with the hit low and
    //                none with it high, so nothing oscillates while idle; a hit that
    //                stays high keeps one pulse lapping until it falls, and when it
    //                falls the pulses die at C within a lap (fold_tdl level table).
    //                Removes the loop gate from the dead time, and hs0/hs1.
    // COARSE_MODE 0: coarse held at capture (coarse_cap2; overwritten by the next
    //                capture, so wrong if two captures are < DEC_LAT clocks apart).
    //             1: coarse_out = the free-running count itself, read by the user at
    //                `ready`. ready - sample edge is the same constant for every hit
    //                and both channels, so d_coarse is unchanged; absolute coarse is
    //                offset by that constant. No s1..s3 / held flops (-4 x COARSE_BITS FF).
    // SELF_REARM  0: self_rearm port ignored (tied 0). 1: port enables cap_fold2 self re-arm.
    parameter integer LOOP_MODE    = 0,
    parameter integer COARSE_MODE  = 0,
    parameter integer SELF_REARM   = 0,
    // ETOP_FIX    1: top-of-fold bubble fix in snapshot_fold (CAP_MODE 2 only); 0 = as before.
    parameter integer ETOP_FIX     = 0,
`ifdef CAP2
    parameter integer CAP_MODE     = 2     // CAP2: two-stage capture decided from the sampled taps
`else
    parameter integer CAP_MODE     = 0     // 0: capture_controller + 6-stage snapshot_fold (DUAL_SNAP)
`endif
)(
    input  wire                    clk,
    input  wire                    rst,
    input  wire                    event_in,
    input  wire                    clear_status,
    input  wire                    self_rearm,      // SELF_REARM = 1 builds only (static)
    input  wire [COARSE_BITS-1:0]  coarse_count,
    output wire [COARSE_BITS-1:0]  coarse_out,
    output wire [FINE_BITS-1:0]    fine_out,
    output wire                    valid_out,
    output wire                    ready,
    output wire                    done,
    output wire [4*B_C4+FOLD_W+NCNT-1:0] raw_out
);
    localparam integer LAUNCH_W = 4 * B_C4;
    localparam integer SW       = LAUNCH_W + FOLD_W + NCNT;

    wire event_cond;
    tdc_frontend frontend_inst (.event_in(event_in), .event_out(event_cond));

    // ---------------------------------------------------------------- chain
    wire [TDL_WIDTH-1:0] tdl_taps;
    reg                  loop_en;
    fold_tdl #(.NUM_CARRY4(NUM_CARRY4), .B_C4(B_C4), .K(K), .TWO_EDGE(TWO_EDGE), .C_TAP(C_TAP)) tdl_inst (
        .trigger(event_cond), .loop_en(loop_en), .taps(tdl_taps));

    wire sync_src = tdl_taps[SYNC_TAP];

    // Decoder latency (clock edges from its input to fine/valid)
`ifdef FOLD_Z
    localparam integer DEC_LAT = (Z_ARCH == 3) ? 5 : 4;    // fold_decode_z (must match its LATENCY)
`else
    localparam integer DEC_LAT = 5;    // fold_decode2
`endif

    // ---------------------------------------------------------------- capture
    wire          capture_enable;
    wire [SW-1:0] stream;              // CAP2: pipe0, the decoder input every clock
    generate if (CAP_MODE == 2) begin : g_cap2
        // 2 of 3 launch taps around HIT_TAP: one bubble cannot move the decision
        wire hit_now = (stream[HIT_TAP-1] & stream[HIT_TAP]) |
                       (stream[HIT_TAP]   & stream[HIT_TAP+1]) |
                       (stream[HIT_TAP-1] & stream[HIT_TAP+1]);
        cap_fold2 cap_ctrl_inst (
            .clk(clk), .rst(rst), .hit_in(hit_now), .clear_status(clear_status),
            .self_rearm((SELF_REARM != 0) ? self_rearm : 1'b0),
            .capture(capture_enable), .done(done));
    end else begin : g_cap0
        capture_controller cap_ctrl_inst (
            .capture_clk(clk), .rst(rst), .stop_pulse(sync_src),
            .clear_status(clear_status), .capture_enable(capture_enable), .done(done));
    end endgenerate

    generate if (LOOP_MODE == 2) begin : g_loop2
        // Loop always closed (see LOOP_MODE). One flop PER CHANNEL: both channels'
        // flops have D = ~rst, and without DONT_TOUCH synthesis merged them (chan_b's
        // u_ret was driven by chan_a's flop). fold.xdc's false path matches
        // *chan_*/*loop_en*_reg (here g_loop2.loop_en_q_reg); build_report.tcl checks
        // one flop per channel, each driving its own u_ret.
        (* DONT_TOUCH = "TRUE" *) reg loop_en_q = 1'b0;
        always @(posedge clk) loop_en_q <= ~rst;
        always @(*) loop_en = loop_en_q;
    end else begin : g_loop0
        // Event level, synchronised, for the loop gate only.
        (* ASYNC_REG = "TRUE" *) reg hs0 = 1'b0;
        (* ASYNC_REG = "TRUE" *) reg hs1 = 1'b0;
        always @(posedge clk) begin hs0 <= sync_src; hs1 <= hs0; end

        // Close the loop once the channel is armed and the line has been seen
        // low; open it as soon as a capture is taken (done). While it is open the
        // fold is a plain chain and cannot oscillate.
        always @(posedge clk) begin
            if (rst)        loop_en <= 1'b0;
            else if (done)  loop_en <= 1'b0;
            else if (!hs1)  loop_en <= 1'b1;
        end
    end endgenerate

    // ---------------------------------------------------------------- sampling
    wire [SW-1:0] sampled_in;
    assign sampled_in[LAUNCH_W+FOLD_W-1:0] = tdl_taps[LAUNCH_W+FOLD_W-1:0];
    genvar j;
    generate
        for (j = 0; j < NCNT; j = j + 1) begin : g_cnt
            assign sampled_in[LAUNCH_W+FOLD_W+j] = tdl_taps[LAUNCH_W+FOLD_W+CNT_STEP*j];
        end
    endgenerate

    wire [SW-1:0] sampled;
    wire          prev_hit;
    wire          use_prev = (CAP_MODE == 0) && (DUAL_SNAP != 0) && prev_hit;

    // tap_snap_inst stays outside any generate block: tdl_loc_fold.xdc locks
    // chan_x/tap_snap_inst/tap_reg_reg[*] by full name.
    snapshot_fold #(.WIDTH(SW), .DEPTH(CAPTURE_LAG), .HIT_BIT(HIT_TAP), .SHORT(CAP_MODE == 2),
                    .ETOP_FIX(ETOP_FIX), .ETOP_BIT(LAUNCH_W + FOLD_W)) tap_snap_inst (
        .clk(clk), .rst(rst), .capture_enable(capture_enable), .use_prev(use_prev),
        .din(sampled_in), .captured(sampled), .prev_hit(prev_hit), .stream(stream));

    generate if (CAP_MODE == 2 && COARSE_MODE == 1) begin : g_cc2r
        // coarse read at `ready` (see COARSE_MODE)
        assign coarse_out = coarse_count;
    end else if (CAP_MODE == 2) begin : g_cc2
        coarse_cap2 #(.WIDTH(COARSE_BITS)) coarse_snap_inst (
            .clk(clk), .rst(rst), .capture(capture_enable), .din(coarse_count), .held(coarse_out));
    end else begin : g_cc0
        snapshot_pipeline #(.WIDTH(COARSE_BITS), .DEPTH(CAPTURE_LAG)) coarse_snap_inst (
            .clk(clk), .rst(rst), .capture_enable(capture_enable),
            .din(coarse_count), .captured(coarse_out),
            .use_prev(use_prev), .top_now());
    end endgenerate

    // raw_out: the snapshot that was decoded (held; trimmed when unused, DUMP = 0)
    assign raw_out = sampled;
    // CAP_MODE 2: the decoder reads pipe0 every clock; CAP_MODE 0: the held snapshot
    wire [SW-1:0] dec_in = (CAP_MODE == 2) ? stream : sampled;

    // ---------------------------------------------------------------- decode
    generate if (TWO_EDGE != 0) begin : g_dec2
`ifdef FOLD_Z
        // Option 3: Zhou-style sum of all edge positions, FINE_BITS = 11, latency 4
        fold_decode_z #(.LAUNCH_W(LAUNCH_W), .FOLD_W(FOLD_W), .NCNT(NCNT), .M(Z_M), .FINE_BITS(FINE_BITS), .ARCH(Z_ARCH)) dec_inst (
            .clk(clk), .rst(rst), .sampled(dec_in), .fine(fine_out), .valid(valid_out));
`else
        // step 3: trailing (rising) edge of the newest-but-oldest pulse, latency 4
        fold_decode2 #(.LAUNCH_W(LAUNCH_W), .FOLD_W(FOLD_W), .NCNT(NCNT), .FINE_BITS(FINE_BITS)) dec_inst (
            .clk(clk), .rst(rst), .sampled(dec_in), .fine(fine_out), .valid(valid_out));
`endif
    end else begin : g_dec1
        fold_decode #(.LAUNCH_W(LAUNCH_W), .FOLD_W(FOLD_W), .NCNT(NCNT), .OVL_TOP(OVL_TOP), .FINE_BITS(FINE_BITS)) dec_inst (
            .clk(clk), .rst(rst), .sampled(dec_in), .fine(fine_out), .valid(valid_out));
    end endgenerate

    generate if (CAP_MODE == 2) begin : g_rdy2
        // capture is high in cycle e+2 for sample e; the decoder shows sample e
        // during cycle e+1+DEC_LAT, so ready = capture delayed by DEC_LAT-1.
        reg [DEC_LAT-2:0] rdy_pipe;
        always @(posedge clk) begin
            if (rst) rdy_pipe <= {(DEC_LAT-1){1'b0}};
            else     rdy_pipe <= {rdy_pipe[DEC_LAT-3:0], capture_enable};
        end
        assign ready = rdy_pipe[DEC_LAT-2];
    end else begin : g_rdy0
        reg [FINE_LATENCY-1:0] cap_pipe;
        always @(posedge clk) begin
            if (rst) cap_pipe <= {FINE_LATENCY{1'b0}};
            else     cap_pipe <= {cap_pipe[FINE_LATENCY-2:0], capture_enable};
        end
        assign ready = cap_pipe[FINE_LATENCY-1];
    end endgenerate

    generate if (SYNC_TAP >= LAUNCH_W || HIT_TAP >= LAUNCH_W ||
                 (LAUNCH_W + FOLD_W + CNT_STEP*(NCNT-1)) >= TDL_WIDTH ||
                 FINE_LATENCY < 11 ||
                 (CAP_MODE == 2 && (TWO_EDGE == 0 || HIT_TAP < 1 || HIT_TAP + 1 >= LAUNCH_W)) ||
                 (LOOP_MODE != 0 && (LOOP_MODE != 2 || TWO_EDGE == 0)) ||
                 (COARSE_MODE != 0 && CAP_MODE != 2) ||
                 (SELF_REARM != 0 && (CAP_MODE != 2 || COARSE_MODE != 1)) ||
                 (ETOP_FIX != 0 && (CAP_MODE != 2 || NCNT < 1))) begin : g_bad
        TDC_CHANNEL_FOLD_BAD_PARAMS u_err ();
    end endgenerate
endmodule
