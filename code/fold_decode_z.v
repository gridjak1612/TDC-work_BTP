`timescale 1ns/1ps
// =============================================================================
// fold_decode_z -- Option 3 encoder: Zhou-style sum of ALL edge positions
// (Zhou et al., IEEE TIM 2023, Figs 7-9) adapted to the fold TDL.
// Bit-exact reference: fold_model_z.py (decode_z). Same ports as fold_decode2,
// FINE_BITS = 11, latency 4.
// v3: the final sum is rebalanced. v1 added lx + 4 pair sums (5 operands, 16 bit)
// in S3, the worst path in OOC (-0.39 ns, 8 levels). Now S2 forms two half sums
// (M/2 operands each, 10 bit for M = 8) next to lx, and S3 adds 3 operands. Same
// function (bit-exact), same latency, fewer S2 registers (2 x 10 vs 4 x 9 bit).
// M = 4 is NOT usable: its S1 is 19-21 levels in context (-9.7 ns OOC).
// v4 (ARCH = 2, default): S1 was the limit in the routed FOLD_Z + CAP2 build
// (-0.163 ns default flow, +0.0008 with aggressive directives; pipe0 -> lk_1,
// 5 LUT levels). L_k = A_k + 4*B_k with A_k = sum_g lsv_g and B_k = sum_g g*nmv_g,
// so S1 now registers A_k and B_k (two short sums in parallel) instead of L_k;
// S2 forms SA = sum_k A_k and SB = sum_k B_k (narrow 8-operand sums) next to lx;
// S3 adds lx + SA + 4*SB. Same function (bit-exact), same latency 4, about +22 FF.
// ARCH = 1 keeps the v3 structure (for comparison builds).
// v5 (ARCH = 3, default): v4 made S1 worse (-0.372, the weighted B sum is as deep
// as L_k) and created an 8-operand S2 (-0.495). ARCH 3 pipelines S1 itself:
// S1a registers two halves of L_k (groups 0..QS-1 and QS..NG-1), S1b adds them;
// S2/S3/S4 are v3's (half sums, 3-operand total, saturate). LATENCY = 5.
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
//   ARCH = 3 (v5, latency 5): S1a L_lo/L_hi; S1b L_k = L_lo + L_hi, lx = lc + FOLD_W*X;
//                             S2 H0, H1; S3 lx + H0 + H1; S4 saturate.
//   ARCH = 2 (v4)                                ARCH = 1 (v3)
//   S1  A_k, B_k per sub-segment; lc; X          L_k per sub-segment; lc; X
//   S2  SA = sum A_k, SB = sum B_k; lc+FOLD_W*X  H0, H1 (half sums of L_k); lc+FOLD_W*X
//   S3  total = lx + SA + 4*SB                   total = lx + H0 + H1
//   S4  saturate -> fine, valid
// =============================================================================
module fold_decode_z #(
    parameter integer LAUNCH_W  = 32,
    parameter integer FOLD_W    = 136,
    parameter integer NCNT      = 8,
    parameter integer M         = 8,
    parameter integer FINE_BITS = 11,
    parameter integer ARCH      = 3       // 3 = v5 (S1 pipelined, latency 5, default); 2 = v4; 1 = v3
)(
    input  wire                            clk,
    input  wire                            rst,
    input  wire [LAUNCH_W+FOLD_W+NCNT-1:0] sampled,
    output reg  [FINE_BITS-1:0]            fine,
    output reg                             valid
);
    localparam integer NS  = FOLD_W / M;       // fold samples per sub-segment (17)
    localparam integer NT  = NS + 1;           // level changes per sub-segment (18)
    localparam integer NG  = (NT + 3) / 4;     // 5-sample groups (5)
    // width of L_k: its maximum is 0+1+..+(NT-1) = NT*(NT-1)/2 (153 for M = 8 -> 8 bits)
    function integer clog2;
        input integer v;
        integer r;
        begin r = 0; while ((1 << r) <= v) r = r + 1; clog2 = r; end
    endfunction
    localparam integer LKW = clog2(NT*(NT-1)/2);
    localparam integer E0  = LAUNCH_W + FOLD_W; // index of cnt0
    localparam integer LATENCY = (ARCH == 3) ? 5 : 4;
    // ARCH 3: L_k = L_lo (groups 0..QS-1, positions 0..4QS-1) + L_hi (groups QS..NG-1)
    localparam integer QS  = (NG + 1) / 2;                                   // 3 for NG = 5
    localparam integer LLW = clog2((4*QS) * (4*QS - 1) / 2);                 // 66 -> 7 bits
    localparam integer LHW = clog2(NT*(NT-1)/2 - (4*QS)*(4*QS - 1)/2);       // 87 -> 7 bits

    // ------------------------------------------------------------ S1
    // A_k = sum_g lsv_g <= 6*NG; B_k = sum_g g*nmv_g <= 4*NG*(NG-1)/2
    localparam integer AW  = clog2(6 * NG);                 // 30 -> 5 bits (M = 8)
    localparam integer BW  = clog2(4 * (NG*(NG-1)/2));      // 40 -> 6 bits
    localparam integer SAW = clog2(M * 6 * NG);             // 240 -> 8 bits
    localparam integer SBW = clog2(M * 4 * (NG*(NG-1)/2));  // 320 -> 9 bits
    wire [LKW*M-1:0] lk_c;
    wire [AW*M-1:0]  a_c;
    wire [BW*M-1:0]  b_c;
    wire [LLW*M-1:0] lo_c;
    wire [LHW*M-1:0] hi_c;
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
            reg [AW-1:0]  ak;
            reg [BW-1:0]  bk;
            reg [LLW-1:0] lo;
            reg [LHW-1:0] hi;
            integer q;
            always @(*) begin
                lk = {LKW{1'b0}};
                ak = {AW{1'b0}};
                bk = {BW{1'b0}};
                lo = {LLW{1'b0}};
                hi = {LHW{1'b0}};
                for (q = 0; q < NG; q = q + 1) begin
                    lk = lk + lsv[3*q +: 3] + 4 * q * nmv[3*q +: 3];
                    ak = ak + lsv[3*q +: 3];
                    bk = bk + q * nmv[3*q +: 3];
                    if (q < QS) lo = lo + lsv[3*q +: 3] + 4 * q * nmv[3*q +: 3];
                    else        hi = hi + lsv[3*q +: 3] + 4 * q * nmv[3*q +: 3];
                end
            end
            assign lk_c[LKW*k +: LKW] = lk;   // ARCH 1 only (trimmed otherwise)
            assign a_c [AW*k  +: AW]  = ak;   // ARCH 2 only
            assign b_c [BW*k  +: BW]  = bk;
            assign lo_c[LLW*k +: LLW] = lo;   // ARCH 3 only
            assign hi_c[LHW*k +: LHW] = hi;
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

    wire [15:0] tot_c;     // operand sum, aligned with lz_s, registered in S3
    wire        lz_s;      // lc == 0, same alignment
    integer p;
    localparam integer MH = M / 2;
    localparam integer HW = clog2(MH * (NT*(NT-1)/2));  // half-sum width (612 -> 10 bits for M = 8)
    generate if (ARCH == 3) begin : g_v5
        // ------------------------------------------------ S1a: L_lo, L_hi; lc; X
        reg [LLW*M-1:0] lo_1;
        reg [LHW*M-1:0] hi_1;
        reg [6:0]       lc_1;
        reg [4:0]       x_1;
        always @(posedge clk) begin
            if (rst) begin lo_1 <= 0; hi_1 <= 0; lc_1 <= 0; x_1 <= 0; end
            else     begin lo_1 <= lo_c; hi_1 <= hi_c; lc_1 <= lc_c; x_1 <= x_c; end
        end
        // ------------------------------------------------ S1b: L_k; lx = lc + FOLD_W*X
        reg [LKW*M-1:0] lk_c3;
        always @(*) begin
            for (p = 0; p < M; p = p + 1)
                lk_c3[LKW*p +: LKW] = lo_1[LLW*p +: LLW] + hi_1[LHW*p +: LHW];
        end
        reg [LKW*M-1:0] lk_1b;
        reg [13:0]      lx_1b;
        reg             lz_1b;
        always @(posedge clk) begin
            if (rst) begin lk_1b <= 0; lx_1b <= 0; lz_1b <= 1'b1; end
            else     begin lk_1b <= lk_c3; lx_1b <= {7'd0, lc_1} + FOLD_W * x_1; lz_1b <= (lc_1 == 7'd0); end
        end
        // ------------------------------------------------ S2: half sums (v3)
        reg [HW-1:0] h0_c, h1_c;
        always @(*) begin
            h0_c = {HW{1'b0}};
            h1_c = {HW{1'b0}};
            for (p = 0; p < MH; p = p + 1) begin
                h0_c = h0_c + lk_1b[LKW*p        +: LKW];
                h1_c = h1_c + lk_1b[LKW*(p + MH) +: LKW];
            end
        end
        reg [HW-1:0] h0_2, h1_2;
        reg [13:0]   lx_2;
        reg          lz_2;
        always @(posedge clk) begin
            if (rst) begin h0_2 <= 0; h1_2 <= 0; lx_2 <= 0; lz_2 <= 1'b1; end
            else     begin h0_2 <= h0_c; h1_2 <= h1_c; lx_2 <= lx_1b; lz_2 <= lz_1b; end
        end
        assign tot_c = {2'b00, lx_2} + {{(16-HW){1'b0}}, h0_2} + {{(16-HW){1'b0}}, h1_2};
        assign lz_s  = lz_2;
    end else begin : g_v34
        reg [6:0] lc_1;
        reg [4:0] x_1;
        always @(posedge clk) begin
            if (rst) begin lc_1 <= 0; x_1 <= 0; end
            else     begin lc_1 <= lc_c; x_1 <= x_c; end
        end
        wire [13:0] lx_c = {7'd0, lc_1} + FOLD_W * x_1;
        reg          lz_2;
        reg [13:0]   lx_2;
        always @(posedge clk) begin
            if (rst) begin lz_2 <= 1'b1; lx_2 <= 0; end
            else     begin lz_2 <= (lc_1 == 7'd0); lx_2 <= lx_c; end
        end
        assign lz_s = lz_2;
        if (ARCH == 1) begin : g_v3
            // -------------------------------------------- v3: S1 L_k, S2 half sums
            reg [LKW*M-1:0] lk_1;
            always @(posedge clk) begin
                if (rst) lk_1 <= 0; else lk_1 <= lk_c;
            end
            reg [HW-1:0] h0_c, h1_c;
            always @(*) begin
                h0_c = {HW{1'b0}};
                h1_c = {HW{1'b0}};
                for (p = 0; p < MH; p = p + 1) begin
                    h0_c = h0_c + lk_1[LKW*p        +: LKW];
                    h1_c = h1_c + lk_1[LKW*(p + MH) +: LKW];
                end
            end
            reg [HW-1:0] h0_2, h1_2;
            always @(posedge clk) begin
                if (rst) begin h0_2 <= 0; h1_2 <= 0; end
                else     begin h0_2 <= h0_c; h1_2 <= h1_c; end
            end
            assign tot_c = {2'b00, lx_2} + {{(16-HW){1'b0}}, h0_2} + {{(16-HW){1'b0}}, h1_2};
        end else begin : g_v4
            // -------------------------------------------- v4: S1 A_k/B_k, S2 SA/SB
            reg [AW*M-1:0] a_1;
            reg [BW*M-1:0] b_1;
            always @(posedge clk) begin
                if (rst) begin a_1 <= 0; b_1 <= 0; end
                else     begin a_1 <= a_c; b_1 <= b_c; end
            end
            reg [SAW-1:0] sa_c;
            reg [SBW-1:0] sb_c;
            always @(*) begin
                sa_c = {SAW{1'b0}};
                sb_c = {SBW{1'b0}};
                for (p = 0; p < M; p = p + 1) begin
                    sa_c = sa_c + a_1[AW*p +: AW];
                    sb_c = sb_c + b_1[BW*p +: BW];
                end
            end
            reg [SAW-1:0] sa_2;
            reg [SBW-1:0] sb_2;
            always @(posedge clk) begin
                if (rst) begin sa_2 <= 0; sb_2 <= 0; end
                else     begin sa_2 <= sa_c; sb_2 <= sb_c; end
            end
            assign tot_c = {2'b00, lx_2} + {{(16-SAW){1'b0}}, sa_2} + {{(14-SBW){1'b0}}, sb_2, 2'b00};
        end
    end endgenerate
    reg [15:0] tot_3;
    reg        ok_3, lz_3;
    always @(posedge clk) begin
        if (rst) begin tot_3 <= 0; ok_3 <= 1'b0; lz_3 <= 1'b1; end
        else     begin tot_3 <= tot_c; ok_3 <= ~lz_s; lz_3 <= lz_s; end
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

    generate if ((FOLD_W % M) != 0 || (M % 2) != 0 || NT > 63 || (ARCH < 1 || ARCH > 3) || SBW > 14) begin : g_bad
        FOLD_DECODE_Z_BAD_PARAMS u_err ();
    end endgenerate
endmodule
