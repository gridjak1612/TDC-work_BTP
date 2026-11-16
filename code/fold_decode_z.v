`timescale 1ns/1ps
// =============================================================================
// fold_decode_z -- Option 3 encoder: Zhou-style sum of ALL edge positions
// (Zhou et al., IEEE TIM 2023, Figs 7-9) adapted to the fold TDL.
// Bit-exact reference: fold_model_z.py (decode_z). Same ports as fold_decode2,
// FINE_BITS = 11, latency 4. Default M = 4 (size_reduction_v2: smaller and faster
// than M = 8 in the OOC run, identical codes on all 1177 real ea73937 snapshots).
//
//   C = lc + S + FOLD_W * X
//   lc : popcount of the 32 raw launch taps (ones-counter, bubble tolerant)
//   S  : sub-segment k = [launch tap 31] + fold taps k, k+M, .. + [cnt0];
//        a level change into sample j adds j-1. Summed over the M sub-segments,
//        an edge at fold position p adds exactly p (sum_k ceil((p-k)/M) = p),
//        so S = sum of the positions of all edges in the fold. No bubble filter:
//        a bubble next to an edge moves it by one sample in ONE sub-segment.
//   X  : edges past E = 2 * (1->0 changes going up inside cnt0..cnt7) + (cnt0 == 0)
//   valid = (lc != 0); lc == 0 -> fine = 0, valid = 0. No validity rules (as Zhou).
//   (A "same change count in every sub-segment" check rejected 10.6 % of real
//   ea73937 snapshots, all within 8 codes of the board's code -- dropped.)
//
// Sub-encoder (Zhou Fig. 8): groups of 5 samples (4 level changes) -> a
// 5-input function gives {num, local sum}; group g adds local_sum + 4g*num.
//
//   S1  groups + per-sub-segment sums L_k; lc; X
//   S2  pair sums of L_k; lc + FOLD_W*X
//   S3  total
//   S4  saturate -> fine, valid
// =============================================================================
module fold_decode_z #(
    parameter integer LAUNCH_W  = 32,
    parameter integer FOLD_W    = 136,
    parameter integer NCNT      = 8,
    parameter integer M         = 4,
    parameter integer FINE_BITS = 11
)(
    input  wire                            clk,
    input  wire                            rst,
    input  wire [LAUNCH_W+FOLD_W+NCNT-1:0] sampled,
    output reg  [FINE_BITS-1:0]            fine,
    output reg                             valid
);
    localparam integer NS  = FOLD_W / M;       // fold samples per sub-segment (34 for M = 4, 17 for M = 8)
    localparam integer NT  = NS + 1;           // level changes per sub-segment (35 / 18)
    localparam integer NG  = (NT + 3) / 4;     // 5-sample groups (9 / 5)
    // width of L_k: its maximum is 0+1+..+(NT-1) = NT*(NT-1)/2 (595 -> 10 bits for M = 4; 153 -> 8 bits for M = 8)
    function integer clog2;
        input integer v;
        integer r;
        begin r = 0; while ((1 << r) <= v) r = r + 1; clog2 = r; end
    endfunction
    localparam integer LKW = clog2(NT*(NT-1)/2);
    localparam integer E0  = LAUNCH_W + FOLD_W; // index of cnt0

    // ------------------------------------------------------------ S1
    wire [LKW*M-1:0] lk_c;
    genvar k, jj, g;
    generate
        for (k = 0; k < M; k = k + 1) begin : g_k
            wire [4*NG:0] s;                               // samples 0 .. 4*NG
            assign s[0] = sampled[LAUNCH_W-1];             // launch top (below B)
            for (jj = 1; jj <= 4*NG; jj = jj + 1) begin : g_s
                if (jj <= NS) begin : g_f
                    assign s[jj] = sampled[LAUNCH_W + k + M*(jj-1)];
                end else begin : g_top                     // cnt0, repeated as padding
                    assign s[jj] = sampled[E0];
                end
            end
            wire [3*NG-1:0] lsv, nmv;
            for (g = 0; g < NG; g = g + 1) begin : g_g
                wire [4:0] w  = s[4*g +: 5];
                wire       t1 = w[0] ^ w[1];
                wire       t2 = w[1] ^ w[2];
                wire       t3 = w[2] ^ w[3];
                wire       t4 = w[3] ^ w[4];
                assign nmv[3*g +: 3] = {2'b00, t1} + {2'b00, t2} + {2'b00, t3} + {2'b00, t4};
                assign lsv[3*g +: 3] = {2'b00, t2} + {1'b0, t3, 1'b0} + ({2'b00, t4} + {1'b0, t4, 1'b0});
            end
            reg [LKW-1:0] lk;
            integer q;
            always @(*) begin
                lk = {LKW{1'b0}};
                for (q = 0; q < NG; q = q + 1)
                    lk = lk + lsv[3*q +: 3] + 4 * q * nmv[3*q +: 3];
            end
            assign lk_c[LKW*k +: LKW] = lk;
        end
    endgenerate

    reg [6:0] lc_c;
    reg [3:0] nr_c;
    integer i;
    always @(*) begin
        lc_c = 7'd0;
        for (i = 0; i < LAUNCH_W; i = i + 1) lc_c = lc_c + sampled[i];
        nr_c = 4'd0;
        for (i = 1; i < NCNT; i = i + 1) nr_c = nr_c + (sampled[E0+i-1] & ~sampled[E0+i]);
    end
    wire [4:0] x_c = {nr_c, 1'b0} + {4'd0, ~sampled[E0]};

    reg [LKW*M-1:0] lk_1;
    reg [6:0]       lc_1;
    reg [4:0]       x_1;
    always @(posedge clk) begin
        if (rst) begin lk_1 <= 0; lc_1 <= 0; x_1 <= 0; end
        else     begin lk_1 <= lk_c; lc_1 <= lc_c; x_1 <= x_c; end
    end

    // ------------------------------------------------------------ S2
    localparam integer NP = (M + 1) / 2;
    reg [(LKW+1)*NP-1:0] ps_c;
    integer p;
    always @(*) begin
        ps_c = 0;
        for (p = 0; p < NP; p = p + 1)
            ps_c[(LKW+1)*p +: LKW+1] = lk_1[LKW*(2*p) +: LKW] +
                                       ((2*p+1 < M) ? lk_1[LKW*(2*p+1) +: LKW] : {LKW{1'b0}});
    end
    wire [13:0] lx_c = {7'd0, lc_1} + FOLD_W * x_1;

    reg [(LKW+1)*NP-1:0] ps_2;
    reg                  lz_2;
    reg [13:0]           lx_2;
    always @(posedge clk) begin
        if (rst) begin ps_2 <= 0; lz_2 <= 1'b1; lx_2 <= 0; end
        else     begin ps_2 <= ps_c; lz_2 <= (lc_1 == 7'd0); lx_2 <= lx_c; end
    end

    // ------------------------------------------------------------ S3
    reg [15:0] tot_c;
    always @(*) begin
        tot_c = {2'b00, lx_2};
        for (p = 0; p < NP; p = p + 1) tot_c = tot_c + ps_2[(LKW+1)*p +: LKW+1];
    end
    reg [15:0] tot_3;
    reg        ok_3, lz_3;
    always @(posedge clk) begin
        if (rst) begin tot_3 <= 0; ok_3 <= 1'b0; lz_3 <= 1'b1; end
        else     begin tot_3 <= tot_c; ok_3 <= ~lz_2; lz_3 <= lz_2; end
    end

    // ------------------------------------------------------------ S4
    localparam [FINE_BITS-1:0] FMAX = {FINE_BITS{1'b1}};
    always @(posedge clk) begin
        if (rst) begin fine <= 0; valid <= 1'b0; end
        else begin
            fine  <= lz_3 ? {FINE_BITS{1'b0}} : ((tot_3 > FMAX) ? FMAX : tot_3[FINE_BITS-1:0]);
            valid <= ok_3;
        end
    end

    generate if ((FOLD_W % M) != 0 || NT > 63) begin : g_bad
        FOLD_DECODE_Z_BAD_PARAMS u_err ();
    end endgenerate
endmodule
