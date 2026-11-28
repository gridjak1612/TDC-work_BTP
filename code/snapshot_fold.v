`timescale 1ns/1ps
// =============================================================================
// snapshot_fold -- snapshot_pipeline with the dead-zone test moved.
//
// Identical free-running history of the sampled bits (reach back a late
// capture_enable to the right clock edge), but the DUAL_SNAP decision bit is
// no longer "top tap of the chosen edge" (meaningless on a folding chain,
// whose top tap toggles as laps pass). It is
//     prev_hit = pipe[DEPTH-1][HIT_BIT]
// = "had the hit already reached launch tap HIT_BIT at the PREVIOUS edge?"
// The launch section never sees return edges, so that bit is monotonic.
// If yes, the previous edge is the golden edge and the channel uses it.
// For a plain chain this is equivalent to the old tap-351 test.
//
// SRL = 1 (Phase D, same behaviour, fewer flip-flops):
//   tap_reg (sampling, LOC-locked) and pipe0 (metastability settling) stay
//   flip-flops. pipe[1..DEPTH-1] become one SRL per bit; its dynamic address
//   picks pipe[DEPTH-2] or pipe[DEPTH-1], so the SRL also replaces the 2:1
//   use_prev mux. prev_hit keeps its own small flip-flop chain.
//   Only difference from SRL = 0: the SRL history is not cleared by rst.
//   No capture can read it: capture_controller (same rst) issues
//   capture_enable >= 3 edges after rst is released, by which time every
//   history stage that can be read holds post-reset samples.
// SRL = 0: the original 6-stage flip-flop pipeline, unchanged.
// SHORT = 1 (CAP2, capture_fold2.v): tap_reg -> pipe0 only; `stream` = pipe0
//   feeds the decoder every clock and the channel decides the capture from
//   pipe0's own launch taps. pipe1 / `captured` exist only for raw_out (DUMP).
// =============================================================================
module snapshot_fold #(
    parameter integer WIDTH   = 159,
    parameter integer DEPTH   = 4,
    parameter integer HIT_BIT = 8,
    parameter integer SRL     = 0,
    parameter integer SHORT   = 0,    // 1 = CAP2 two-stage capture (see below)
    // ETOP_FIX = 1 (SHORT only): top-of-fold bubble fix between tap_reg and pipe0.
    //   ETOP_BIT = index of the first counting tap (cnt0 = node E) in the vector.
    //   If cnt0 reads 1 and the 1..3 fold bits just below it read 0 with a 1 below
    //   them, those bits are set to 1. A real pulse is >= 22 taps wide (measured
    //   >= 27), so a zero run that short under a 1 at E is never a pulse edge pair;
    //   on hardware it is a runt the sum decoder sees in only 1-3 of its 8
    //   sub-segments (+32 / +64 codes: the 0.3-0.7 % outliers of the LOOP_MODE 2
    //   builds). Idempotent, so a dump of pipe1 decodes the same in the model.
    parameter integer ETOP_FIX = 0,
    parameter integer ETOP_BIT = 168
)(
    input  wire             clk,
    input  wire             rst,
    input  wire             capture_enable,
    input  wire             use_prev,
    input  wire [WIDTH-1:0] din,
    output reg  [WIDTH-1:0] captured,
    output wire             prev_hit,
    output wire [WIDTH-1:0] stream     // SHORT = 1: pipe0, read by the decoder every clock
);
    // sampling flop: name and attributes unchanged (tdl_loc_fold.xdc locks tap_reg_reg[*])
    (* SHREG_EXTRACT = "NO", DONT_TOUCH = "TRUE" *)
    reg [WIDTH-1:0] tap_reg;
    always @(posedge clk) tap_reg <= din;

    generate if (SHORT != 0) begin : g_short
        // CAP2: tap_reg (sampling) -> pipe0 (metastability settling) only.
        // The decoder reads pipe0 continuously; the channel decides the capture
        // from pipe0's own launch taps one clock later, so the snapshot that
        // goes with a capture is the one in pipe1. pipe1 and `captured` feed
        // only raw_out (DUMP builds); with raw_out unused synthesis trims both.
        (* SHREG_EXTRACT = "NO" *)
        reg [WIDTH-1:0] pipe0;
        reg [WIDTH-1:0] pipe1;
        wire [WIDTH-1:0] tap_fix;
        if (ETOP_FIX != 0) begin : g_etop
            wire c0 = tap_reg[ETOP_BIT];
            wire t1 = tap_reg[ETOP_BIT-1];
            wire t2 = tap_reg[ETOP_BIT-2];
            wire t3 = tap_reg[ETOP_BIT-3];
            wire t4 = tap_reg[ETOP_BIT-4];
            wire n1 = t1 | (c0 & (t2 | t3 | t4));
            wire n2 = t2 | (c0 & ~t1 & (t3 | t4));
            wire n3 = t3 | (c0 & ~t1 & ~t2 & t4);
            assign tap_fix = {tap_reg[WIDTH-1:ETOP_BIT], n1, n2, n3, tap_reg[ETOP_BIT-4:0]};
        end else begin : g_noetop
            assign tap_fix = tap_reg;
        end
        always @(posedge clk) begin
            pipe0 <= tap_fix;
            pipe1 <= pipe0;
        end
        always @(posedge clk) begin
            if (rst)                 captured <= {WIDTH{1'b0}};
            else if (capture_enable) captured <= pipe1;
        end
        assign stream   = pipe0;
        assign prev_hit = 1'b0;

    end else if (SRL == 0) begin : g_ff
        reg [WIDTH-1:0] pipe [0:DEPTH-1];
        integer i;
        always @(posedge clk) begin
            if (rst) begin
                for (i = 0; i < DEPTH; i = i + 1) pipe[i] <= {WIDTH{1'b0}};
                captured <= {WIDTH{1'b0}};
            end else begin
                pipe[0] <= tap_reg;
                for (i = 1; i < DEPTH; i = i + 1) pipe[i] <= pipe[i-1];
                if (capture_enable) captured <= use_prev ? pipe[DEPTH-1] : pipe[DEPTH-2];
            end
        end
        assign prev_hit = pipe[DEPTH-1][HIT_BIT];
        assign stream   = {WIDTH{1'b0}};

    end else begin : g_srl
        localparam integer L = DEPTH - 1;          // SRL length: sh[k] == pipe[k+1]

        (* SHREG_EXTRACT = "NO" *)
        reg [WIDTH-1:0] pipe0;                     // == pipe[0], stays a flip-flop
        reg [L-1:0]     hh;                        // == pipe[1..DEPTH-1][HIT_BIT]
        always @(posedge clk) begin
            if (rst) begin pipe0 <= {WIDTH{1'b0}}; hh <= {L{1'b0}}; end
            else begin
                pipe0 <= tap_reg;
                hh    <= {hh[L-2:0], pipe0[HIT_BIT]};
            end
        end
        assign prev_hit = hh[L-1];                 // == pipe[DEPTH-1][HIT_BIT]
        assign stream   = {WIDTH{1'b0}};

        // One SRL16E per bit, D = pipe0, Q = shift[A] (shift[0] = newest),
        // shift[k] == pipe[k+1]: A = DEPTH-3 -> pipe[DEPTH-2] (default edge),
        //                        A = DEPTH-2 -> pipe[DEPTH-1] (previous edge).
        // Instantiated (not inferred): inference gave 3 SRLs + a mux LUT per bit.
        localparam [3:0] A_NOW  = DEPTH - 3;
        localparam [3:0] A_PREV = DEPTH - 2;
        wire [3:0] addr = use_prev ? A_PREV : A_NOW;
        wire [WIDTH-1:0] sel;
        genvar b;
        for (b = 0; b < WIDTH; b = b + 1) begin : g_bit
            SRL16E #(.INIT(16'h0000)) u_srl (
                .Q(sel[b]), .A0(addr[0]), .A1(addr[1]), .A2(addr[2]), .A3(addr[3]),
                .CE(1'b1), .CLK(clk), .D(pipe0[b]));
        end

        always @(posedge clk) begin
            if (rst)                 captured <= {WIDTH{1'b0}};
            else if (capture_enable) captured <= sel;
        end
    end endgenerate

    generate if (SHORT == 0 && (DEPTH < 3 || DEPTH > 17)) begin : g_bad
        SNAPSHOT_FOLD_BAD_DEPTH u_err ();
    end endgenerate
endmodule
