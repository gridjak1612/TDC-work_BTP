`timescale 1ns/1ps
// =============================================================================
// dt_measure -- Step 4 dead-time measurement: burst sequencer, per-channel
// result FIFOs and the DT frame streamer (clk200 domain). Instantiated by
// tdc_dual_board only when DT_MODE = 1, and active only while the source
// switches select the DT generator (sw_src = 00).
//
// Sequence per burst:
//   FIRE    toggle burst_tgl (dt_pulse_gen emits NPULSE pulses, period T(sel))
//   COLLECT wait CAPWAIT clocks: every capture of the burst reaches its FIFO
//   DRAIN   send every FIFO entry as a DT frame (A first, then B)
//   GAP     GAP clocks of idle line, then the next burst
//   Every BURSTS_PER_SET bursts, sel (the period select) advances (mod 16).
//
// Each channel's result is written at its own `ready` (self re-arm: results can
// come every 2 clocks), with idx = its capture number inside the burst.
//
// DT FRAME (8 bytes, 8N1, MSB first), header 0xA8 (read_tdc.py rejects it):
//   byte0   0xA8
//   byte1-6 payload[47:0]:
//           [47] ch (0 = A, 1 = B)   [46] valid   [45:35] fine[10:0]
//           [34:21] coarse[13:0]  (free-running count at `ready`, COARSE_MODE 1)
//           [20:13] burst[7:0]    [12:10] idx[2:0]   [9:6] sel[3:0]
//           [5] ovf (this channel's FIFO overflowed in this burst)
//           [4:1] npulse[3:0]     [0] 1 (marker)
//   byte7   CRC-8 (poly 0x07, init 0) over bytes 0..6
//   8 bytes = 40 us at 2 Mbaud; a burst of N pulses gives up to 2N frames.
// =============================================================================
module dt_measure #(
    parameter integer CLKS_PER_BIT   = 100,
    parameter integer FINE_BITS      = 11,
    parameter integer COARSE_BITS    = 14,
    parameter integer NPULSE         = 4,
    parameter integer DEPTH_LOG2     = 3,      // FIFO depth 8 per channel
    parameter integer CAPWAIT        = 200,    // clocks after FIRE before draining (1 us)
    parameter integer GAP            = 2000,   // idle clocks between bursts (10 us)
    parameter integer BURSTS_PER_SET = 1024
)(
    input  wire                   clk,
    input  wire                   rst,
    input  wire                   active,       // DT source selected (static during a run)
    // channel results (self re-arm), straight from the channels
    input  wire                   ready_a,
    input  wire [FINE_BITS-1:0]   fine_a,
    input  wire                   valid_a,
    input  wire [COARSE_BITS-1:0] coarse_a,
    input  wire                   ready_b,
    input  wire [FINE_BITS-1:0]   fine_b,
    input  wire                   valid_b,
    input  wire [COARSE_BITS-1:0] coarse_b,
    // generator control
    output reg                    burst_tgl,
    output reg  [3:0]             sel,
    output wire                   txd
);
    localparam integer DEPTH = 1 << DEPTH_LOG2;
    localparam integer EW    = 1 + FINE_BITS + COARSE_BITS + 3;   // valid, fine, coarse, idx

    // ---------------------------------------------------------------- FIFOs
    reg  [EW-1:0]       fa [0:DEPTH-1];
    reg  [EW-1:0]       fb [0:DEPTH-1];
    reg  [DEPTH_LOG2:0] wa, ra, wb, rb;       // one extra bit: full/empty
    reg  [2:0]          ia, ib;               // capture index inside the burst
    reg                 ovf_a, ovf_b;
    wire                empty_a = (wa == ra);
    wire                empty_b = (wb == rb);
    wire                full_a  = (wa[DEPTH_LOG2] != ra[DEPTH_LOG2]) && (wa[DEPTH_LOG2-1:0] == ra[DEPTH_LOG2-1:0]);
    wire                full_b  = (wb[DEPTH_LOG2] != rb[DEPTH_LOG2]) && (wb[DEPTH_LOG2-1:0] == rb[DEPTH_LOG2-1:0]);

    // ---------------------------------------------------------------- sequencer
    localparam [1:0] S_GAP = 2'd0, S_COLLECT = 2'd1, S_DRAIN = 2'd2;
    reg [1:0]  st;
    reg [15:0] tmr;
    reg [7:0]  burst;
    reg [15:0] nset;
    reg        in_burst;          // results are written only between FIRE and DRAIN

    // ---------------------------------------------------------------- streamer
    function [7:0] crc8_56;
        input [55:0] d;
        integer i;
        reg [7:0] c;
        begin
            c = 8'h00;
            for (i = 55; i >= 0; i = i - 1)
                c = {c[6:0], 1'b0} ^ ((c[7] ^ d[i]) ? 8'h07 : 8'h00);
            crc8_56 = c;
        end
    endfunction

    reg         send, sending, loaded;
    reg  [EW-1:0] he_r;          // head entry, registered (keeps the FIFO read out of the CRC path)
    reg         ch_r, ovf_r;
    reg  [7:0]  byte_r;
    reg  [63:0] sr;
    reg  [3:0]  nleft;
    wire        busy;

    wire [EW-1:0] ha = fa[ra[DEPTH_LOG2-1:0]];
    wire [EW-1:0] hb = fb[rb[DEPTH_LOG2-1:0]];
    wire          take_a = !empty_a;
    wire [EW-1:0] he     = take_a ? ha : hb;
    // he_r = {valid, fine, coarse, idx}
    wire          e_valid  = he_r[EW-1];
    wire [FINE_BITS-1:0]   e_fine   = he_r[EW-2 -: FINE_BITS];
    wire [COARSE_BITS-1:0] e_coarse = he_r[3 +: COARSE_BITS];
    wire [2:0]    e_idx    = he_r[2:0];
    wire [10:0]   fine11   = e_fine;
    wire [13:0]   coarse14 = e_coarse;
    wire [3:0]    np4      = NPULSE[3:0];
    wire [47:0]   payload  = {ch_r, e_valid, fine11, coarse14, burst, e_idx, sel,
                              ovf_r, np4, 1'b1};
    wire [55:0]   body     = {8'hA8, payload};
    wire [63:0]   frame    = {body, crc8_56(body)};

    always @(posedge clk) begin
        if (rst || !active) begin
            wa <= 0; ra <= 0; wb <= 0; rb <= 0; ia <= 0; ib <= 0; ovf_a <= 1'b0; ovf_b <= 1'b0;
            st <= S_GAP; tmr <= 16'd0; burst <= 8'd0; nset <= 16'd0; sel <= 4'd0;
            burst_tgl <= 1'b0; in_burst <= 1'b0;
            send <= 1'b0; sending <= 1'b0; byte_r <= 8'h00; sr <= 64'd0; nleft <= 4'd0;
            loaded <= 1'b0; he_r <= {EW{1'b0}}; ch_r <= 1'b0; ovf_r <= 1'b0;
        end else begin
            send <= 1'b0;

            // ---- FIFO writes (any time inside a burst; ready is a 1-clock pulse)
            if (ready_a && in_burst) begin
                if (!full_a) begin
                    fa[wa[DEPTH_LOG2-1:0]] <= {valid_a, fine_a, coarse_a, ia};
                    wa <= wa + 1'b1;
                end else ovf_a <= 1'b1;
                ia <= ia + 1'b1;
            end
            if (ready_b && in_burst) begin
                if (!full_b) begin
                    fb[wb[DEPTH_LOG2-1:0]] <= {valid_b, fine_b, coarse_b, ib};
                    wb <= wb + 1'b1;
                end else ovf_b <= 1'b1;
                ib <= ib + 1'b1;
            end

            // ---- sequencer
            case (st)
            S_GAP: begin
                if (tmr >= GAP[15:0]) begin
                    tmr <= 16'd0;
                    ia <= 3'd0; ib <= 3'd0; ovf_a <= 1'b0; ovf_b <= 1'b0;
                    in_burst  <= 1'b1;
                    burst_tgl <= ~burst_tgl;          // FIRE
                    st <= S_COLLECT;
                end else tmr <= tmr + 1'b1;
            end
            S_COLLECT: begin
                if (tmr >= CAPWAIT[15:0]) begin
                    tmr <= 16'd0;
                    in_burst <= 1'b0;
                    st <= S_DRAIN;
                end else tmr <= tmr + 1'b1;
            end
            S_DRAIN: begin
                if (!sending && !loaded && nleft == 4'd0 && empty_a && empty_b && !busy && !send) begin
                    burst <= burst + 1'b1;
                    if (nset >= BURSTS_PER_SET[15:0] - 1'b1) begin
                        nset <= 16'd0; sel <= sel + 1'b1;
                    end else nset <= nset + 1'b1;
                    st <= S_GAP;
                end
            end
            default: st <= S_GAP;
            endcase

            // ---- streamer: one FIFO entry per frame, A before B.
            // Stage 1 pops the head into he_r; stage 2 builds the frame (CRC) from it.
            if (st == S_DRAIN && !sending && !loaded && (!empty_a || !empty_b)) begin
                he_r <= he; ch_r <= ~take_a; ovf_r <= take_a ? ovf_a : ovf_b; loaded <= 1'b1;
                if (take_a) ra <= ra + 1'b1; else rb <= rb + 1'b1;
            end else if (loaded && !sending) begin
                sr <= frame; nleft <= 4'd8; sending <= 1'b1; loaded <= 1'b0;
            end else if (sending && !busy && !send) begin
                if (nleft == 4'd0) sending <= 1'b0;
                else begin
                    byte_r <= sr[63:56]; sr <= {sr[55:0], 8'h00};
                    send <= 1'b1; nleft <= nleft - 1'b1;
                end
            end
        end
    end

    uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_uart (
        .clk(clk), .rst(rst | ~active), .send(send), .data(byte_r), .tx(txd), .busy(busy));

    generate if (DEPTH < 2 * NPULSE / 2 || DEPTH_LOG2 < 1 || NPULSE > 7) begin : g_bad
        // idx is 3 bits and a burst may produce up to NPULSE results per channel
        DT_MEASURE_BAD_PARAMS u_err ();
    end endgenerate
endmodule
