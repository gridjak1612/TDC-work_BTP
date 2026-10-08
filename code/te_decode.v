`timescale 1ns/1ps
// =============================================================================
// te_decode -- step 6b decoder: NON-FOLDED two-edge (negative pulse) chain.
//
// Snapshot g (after the 5-tap majority filter, virtual 1s below bit 0):
//   [0, r) = 1   behind the rising front (launched at tap 0 by the hit)
//   [r, f) = 0   pulse body
//   [f, W) = 1   ahead of the falling edge (launched at node C)
//   before the hit: 0..C-1 = 0, C.. = 1  (g[0] = 0)
//
//   rise[i] = g[i-1] & ~g[i]   (i = 1..W-1)      r = OR of rise indices
//   fall[i] = ~g[i-1] & g[i]   (i = 1..W-1)      f = OR of fall indices
//   (exact when there is exactly one of each -- the only valid case)
//
//   g[0] = 0 : fine = 0,                     valid = (#rise == 0) & (#fall == 1)
//   g[0] = 1 : fine = min(r + f, 2^FB - 1),  valid = (#rise == 1) & (#fall == 1)
//                                                   & (f - r >= ZRUN)
//   A pulse whose falling edge has left the chain (no fall) is invalid.
//
// Latency 5: S1 filter | S2 per-chunk edges | S3a 4-chunk groups |
// S3b merge | S4 output. Counts saturate at 2. Reference: te_model.py.
// =============================================================================
module te_decode #(
    parameter integer W         = 416,
    parameter integer FINE_BITS = 10,
    parameter integer ZRUN      = 6
)(
    input  wire                 clk,
    input  wire                 rst,
    input  wire [W-1:0]         sampled,
    output reg  [FINE_BITS-1:0] fine,
    output reg                  valid
);
    localparam integer CH  = 16;
    localparam integer NCH = (W + CH - 1) / CH;     // 26
    localparam integer GS  = 4;                     // chunks per group
    localparam integer NG  = (NCH + GS - 1) / GS;   // 7
    localparam integer PB  = 9;                     // position bits (W <= 512)

    // ------------------------------------------------------------ S1: filter
    wire [W-1:0] g_c;
    bubble_correction #(.WIDTH(W)) bub (.raw_therm(sampled), .corrected(g_c));
    reg [W-1:0] g;
    always @(posedge clk) begin
        if (rst) g <= {W{1'b0}};
        else     g <= g_c;
    end

    // ------------------------------------------------------------ S2: chunks
    wire [NCH*CH-1:0] rise, fall;
    genvar i;
    generate
        for (i = 0; i < NCH*CH; i = i + 1) begin : g_e
            if (i >= 1 && i < W) begin : g_in
                assign rise[i] = g[i-1] & ~g[i];
                assign fall[i] = ~g[i-1] & g[i];
            end else begin : g_out
                assign rise[i] = 1'b0;
                assign fall[i] = 1'b0;
            end
        end
    endgenerate

    function [3:0] or16;                    // OR of the indices of set bits
        input [CH-1:0] v;
        integer k;
        begin
            or16 = 4'd0;
            for (k = 0; k < CH; k = k + 1) if (v[k]) or16 = or16 | k[3:0];
        end
    endfunction

    function [1:0] sat16;                   // popcount saturated at 2
        input [CH-1:0] v;
        integer k, s;
        begin
            s = 0;
            for (k = 0; k < CH; k = k + 1) s = s + v[k];
            sat16 = (s >= 2) ? 2'd2 : s[1:0];
        end
    endfunction

    function [1:0] sadd;                    // saturating add, cap 2
        input [1:0] a, b;
        reg [2:0] s;
        begin
            s = a + b;
            sadd = (s >= 3'd2) ? 2'd2 : s[1:0];
        end
    endfunction

    reg [PB-1:0] rpos_b [0:NCH-1];
    reg [PB-1:0] fpos_b [0:NCH-1];
    reg [1:0]    rc_b   [0:NCH-1];
    reg [1:0]    fc_b   [0:NCH-1];
    reg          hit_b;
    integer c;
    always @(posedge clk) begin
        if (rst) begin
            hit_b <= 1'b0;
            for (c = 0; c < NCH; c = c + 1) begin
                rpos_b[c] <= 0; fpos_b[c] <= 0; rc_b[c] <= 0; fc_b[c] <= 0;
            end
        end else begin
            hit_b <= g[0];
            for (c = 0; c < NCH; c = c + 1) begin
                rpos_b[c] <= (|rise[c*CH +: CH]) ? ((c * CH) | or16(rise[c*CH +: CH])) : {PB{1'b0}};
                fpos_b[c] <= (|fall[c*CH +: CH]) ? ((c * CH) | or16(fall[c*CH +: CH])) : {PB{1'b0}};
                rc_b[c]   <= sat16(rise[c*CH +: CH]);
                fc_b[c]   <= sat16(fall[c*CH +: CH]);
            end
        end
    end

    // ------------------------------------------------------------ S3a: groups of GS chunks
    reg [PB-1:0] rpos_g [0:NG-1];
    reg [PB-1:0] fpos_g [0:NG-1];
    reg [1:0]    rc_g   [0:NG-1];
    reg [1:0]    fc_g   [0:NG-1];
    reg          hit_g;
    integer q, k2;
    reg [PB-1:0] ro, fo;
    reg [1:0]    rs, fs;
    always @(posedge clk) begin
        if (rst) begin
            hit_g <= 1'b0;
            for (q = 0; q < NG; q = q + 1) begin
                rpos_g[q] <= 0; fpos_g[q] <= 0; rc_g[q] <= 0; fc_g[q] <= 0;
            end
        end else begin
            hit_g <= hit_b;
            for (q = 0; q < NG; q = q + 1) begin
                ro = 0; fo = 0; rs = 0; fs = 0;
                for (k2 = 0; k2 < GS; k2 = k2 + 1)
                    if (q * GS + k2 < NCH) begin
                        ro = ro | rpos_b[q*GS + k2];
                        fo = fo | fpos_b[q*GS + k2];
                        rs = sadd(rs, rc_b[q*GS + k2]);
                        fs = sadd(fs, fc_b[q*GS + k2]);
                    end
                rpos_g[q] <= ro; fpos_g[q] <= fo; rc_g[q] <= rs; fc_g[q] <= fs;
            end
        end
    end

    // ------------------------------------------------------------ S3b: merge
    reg [PB-1:0] r_m, f_m;
    reg [1:0]    rc_m, fc_m;
    reg          hit_m;
    integer m;
    reg [PB-1:0] ro2, fo2;
    reg [1:0]    rs2, fs2;
    always @(posedge clk) begin
        if (rst) begin
            r_m <= 0; f_m <= 0; rc_m <= 0; fc_m <= 0; hit_m <= 1'b0;
        end else begin
            ro2 = 0; fo2 = 0; rs2 = 0; fs2 = 0;
            for (m = 0; m < NG; m = m + 1) begin
                ro2 = ro2 | rpos_g[m];
                fo2 = fo2 | fpos_g[m];
                rs2 = sadd(rs2, rc_g[m]);
                fs2 = sadd(fs2, fc_g[m]);
            end
            r_m <= ro2; f_m <= fo2; rc_m <= rs2; fc_m <= fs2; hit_m <= hit_g;
        end
    end

    // ------------------------------------------------------------ S4: output
    localparam [FINE_BITS-1:0] FMAX = {FINE_BITS{1'b1}};
    wire [PB:0] tot   = r_m + f_m;
    wire        wide  = (f_m >= r_m) && ((f_m - r_m) >= ZRUN);
    always @(posedge clk) begin
        if (rst) begin fine <= 0; valid <= 1'b0; end
        else if (!hit_m) begin
            fine  <= {FINE_BITS{1'b0}};
            valid <= (rc_m == 2'd0) && (fc_m == 2'd1);
        end else begin
            fine  <= (tot > FMAX) ? FMAX : tot[FINE_BITS-1:0];
            valid <= (rc_m == 2'd1) && (fc_m == 2'd1) && wide;
        end
    end
endmodule
