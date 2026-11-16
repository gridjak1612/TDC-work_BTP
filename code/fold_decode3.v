`timescale 1ns/1ps
// =============================================================================
// fold_decode3 -- Target 1 encoder: the SAME function as fold_decode2.v
// (fine and valid identical on every input; reference model fold_model3.py),
// same ports, parameters and latency (5). Only the implementation changes.
//
// Facts used (all follow from the edge rules, ZRUN = 6):
//   F1  two valid rising edges are >= 7 taps apart
//       (rise at i needs f[i..i+5] = 0, a rise at j needs f[j-1] = 1)
//   F2  two valid falling edges are >= 7 taps apart (mirror argument)
//   F3  two falls (0 -> 1) are >= 2 taps apart
//   F4  the counts are only ever compared with small constants:
//       #rise in {0}, {1,2}, {>=3};  #vfall in {0}, {1,2}, {>=3};  #fall <= 4
//
// Per 16-tap chunk (unchanged chunking, 9 chunks):
//   windows W0 = [0..6], W1 = [7..13], W2 = [14..15] hold at most ONE valid
//   edge each (F1, F2), so
//     count  = |W0 + |W1 + |W2               (2 bits, exact)
//     index  = one-hot -> binary per window (ORs), highest window wins
//   falls: pairs (2k, 2k+1) hold at most one fall (F3), so
//     count  = popcount of 8 pair-ORs, saturated at 5 (3 bits)
// Merge (S3): highest chunk wins (as before); counts are SATURATING sums
//   (#rise, #vfall at 3, #fall at 5), which preserves every comparison in F4.
//
// fold_decode2's  n <= N_MAX  term in ok_r is implied by ok_f when SUM = 1
// (nf >= n, and valid needs nf <= N_MAX outside the launch section); it is
// kept for SUM = 0 only.
//
// Latency 5: S1 filter | S2 edges + chunk encode, n, launch | S3 merge |
// S4 per-edge codes | S5 sum.  Formally proven equivalent to fold_decode2.
// =============================================================================
module fold_decode3 #(
    parameter integer LAUNCH_W  = 32,
    parameter integer FOLD_W    = 136,
    parameter integer NCNT      = 8,
    parameter integer N_MAX     = 3,
    parameter integer FINE_BITS = 10,
    parameter integer SUM       = 1
)(
    input  wire                            clk,
    input  wire                            rst,
    input  wire [LAUNCH_W+FOLD_W+NCNT-1:0] sampled,
    output reg  [FINE_BITS-1:0]            fine,
    output reg                             valid
);
    localparam integer SW   = LAUNCH_W + FOLD_W + NCNT;
    localparam integer CH   = 16;
    localparam integer NCH  = (FOLD_W + CH - 1) / CH;
    localparam integer ZRUN = 6;

    // ------------------------------------------------------------ S1: filter
    wire [LAUNCH_W-1:0] launch_c;
    wire [FOLD_W-1:0]   fold_c;
    bubble_correction #(.WIDTH(LAUNCH_W)) bub_l (.raw_therm(sampled[LAUNCH_W-1:0]),               .corrected(launch_c));
    bubble_correction #(.WIDTH(FOLD_W))   bub_f (.raw_therm(sampled[LAUNCH_W+FOLD_W-1:LAUNCH_W]), .corrected(fold_c));

    reg [LAUNCH_W-1:0] la;
    reg [FOLD_W-1:0]   fa;
    reg [NCNT-1:0]     ca;
    always @(posedge clk) begin
        if (rst) begin la <= 0; fa <= 0; ca <= 0; end
        else begin la <= launch_c; fa <= fold_c; ca <= sampled[SW-1:LAUNCH_W+FOLD_W]; end
    end

    // ------------------------------------------------------------ S2: edges
    wire [NCH*CH-1:0] rise, fall, vfall;
    genvar g;
    generate
        for (g = 0; g < NCH*CH; g = g + 1) begin : g_edge
            if (g >= 1 && g < FOLD_W) begin : g_in
                if (g + ZRUN <= FOLD_W) begin : g_mid
                    assign rise[g] = fa[g-1] & ~(|fa[g +: ZRUN]);
                end else begin : g_top
                    assign rise[g] = fa[g-1] & ~(|fa[FOLD_W-1:g]) & ~ca[0] & ~ca[1];
                end
                if (g >= ZRUN) begin : g_fhi
                    assign vfall[g] = fa[g] & ~(|fa[g-ZRUN +: ZRUN]);
                end else begin : g_flo
                    assign vfall[g] = fa[g] & ~(|fa[g-1:0]);
                end
                assign fall[g] = ~fa[g-1] & fa[g];
            end else begin : g_out
                assign rise[g] = 1'b0; assign fall[g] = 1'b0; assign vfall[g] = 1'b0;
            end
        end
    endgenerate

    // one-hot (at most one bit set) 7-bit window -> 3-bit index
    function [2:0] oh7;
        input [6:0] v;
        oh7 = {v[4] | v[5] | v[6], v[2] | v[3] | v[6], v[1] | v[3] | v[5]};
    endfunction

    // sparse chunk (F1/F2): {any, count[1:0], highest index[3:0]}
    function [6:0] enc16;
        input [CH-1:0] v;
        reg a0, a1, a2;
        reg [3:0] h;
        begin
            a0 = |v[6:0];  a1 = |v[13:7];  a2 = |v[15:14];
            h  = a2 ? {3'b111, v[15]} : (a1 ? (4'd7 + {1'b0, oh7(v[13:7])}) : {1'b0, oh7(v[6:0])});
            enc16 = {a0 | a1 | a2, {1'b0, a0} + {1'b0, a1} + {1'b0, a2}, h};
        end
    endfunction

    // falls in a chunk (F3), saturated at 5
    function [2:0] fcnt16;
        input [CH-1:0] v;
        integer k;
        reg [3:0] s;
        begin
            s = 4'd0;
            for (k = 0; k < CH/2; k = k + 1) s = s + (v[2*k] | v[2*k+1]);
            fcnt16 = (s > 4'd5) ? 3'd5 : s[2:0];
        end
    endfunction

    function [6:0] popl;
        input [LAUNCH_W-1:0] v;
        integer k;
        begin
            popl = 7'd0;
            for (k = 0; k < LAUNCH_W; k = k + 1) popl = popl + v[k];
        end
    endfunction

    function therm_ok;
        input [LAUNCH_W-1:0] v;
        integer k;
        begin
            therm_ok = 1'b1;
            for (k = 0; k < LAUNCH_W - 1; k = k + 1) if (~v[k] & v[k+1]) therm_ok = 1'b0;
        end
    endfunction

    wire [NCNT:0] seq = {ca, fa[FOLD_W-1]};
    integer j;
    reg [3:0] n_c;
    always @(*) begin
        n_c = {3'd0, seq[0] & ~seq[1] & ~seq[2]};
        for (j = 1; j < NCNT; j = j + 1) n_c = n_c + (seq[j] & ~seq[j+1]);
    end

    reg [NCH-1:0]   any_b, anyf_b;
    reg [NCH*4-1:0] hi_b, hif_b;
    reg [NCH*2-1:0] rc_b, vfc_b;
    reg [NCH*3-1:0] fc_b;
    reg [3:0]       n_b;
    reg [6:0]       lc_b;
    reg             lok_b, f0_b;
    reg [6:0]       er, ef;
    integer c;
    always @(posedge clk) begin
        if (rst) begin
            any_b <= 0; anyf_b <= 0; hi_b <= 0; hif_b <= 0; rc_b <= 0; vfc_b <= 0; fc_b <= 0;
            n_b <= 0; lc_b <= 0; lok_b <= 1'b0; f0_b <= 1'b0;
        end else begin
            for (c = 0; c < NCH; c = c + 1) begin
                er = enc16(rise [c*CH +: CH]);
                ef = enc16(vfall[c*CH +: CH]);
                any_b[c]       <= er[6];  rc_b[c*2 +: 2]  <= er[5:4];  hi_b[c*4 +: 4]  <= er[3:0];
                anyf_b[c]      <= ef[6];  vfc_b[c*2 +: 2] <= ef[5:4];  hif_b[c*4 +: 4] <= ef[3:0];
                fc_b[c*3 +: 3] <= fcnt16(fall[c*CH +: CH]);
            end
            n_b   <= n_c;
            lc_b  <= popl(la);
            lok_b <= therm_ok(la);
            f0_b  <= fa[0];
        end
    end

    // ------------------------------------------------------------ S3: merge
    reg [7:0] r_c, f_c;
    reg [1:0] rt_c, vft_c;
    reg [2:0] ft_c;
    reg [2:0] t2;
    reg [3:0] t3;
    integer m;
    always @(*) begin
        r_c = 8'd0; f_c = 8'd0; rt_c = 2'd0; vft_c = 2'd0; ft_c = 3'd0;
        for (m = 0; m < NCH; m = m + 1) begin
            if (any_b[m])  r_c = m * CH + hi_b[m*4 +: 4];
            if (anyf_b[m]) f_c = m * CH + hif_b[m*4 +: 4];
            t2 = {1'b0, rt_c}  + {1'b0, rc_b[m*2 +: 2]};   rt_c  = (t2 > 3'd3) ? 2'd3 : t2[1:0];
            t2 = {1'b0, vft_c} + {1'b0, vfc_b[m*2 +: 2]};  vft_c = (t2 > 3'd3) ? 2'd3 : t2[1:0];
            t3 = {1'b0, ft_c}  + {1'b0, fc_b[m*3 +: 3]};   ft_c  = (t3 > 4'd5) ? 3'd5 : t3[2:0];
        end
    end

    reg [7:0] r_d, f_d;
    reg [1:0] rt_d, vft_d;
    reg [2:0] ft_d;
    reg [3:0] n_d;
    reg [6:0] lc_d;
    reg       lok_d, f0_d;
    always @(posedge clk) begin
        if (rst) begin
            r_d <= 0; f_d <= 0; rt_d <= 0; vft_d <= 0; ft_d <= 0;
            n_d <= 0; lc_d <= 0; lok_d <= 1'b0; f0_d <= 1'b0;
        end else begin
            r_d <= r_c; f_d <= f_c; rt_d <= rt_c; vft_d <= vft_c; ft_d <= ft_c;
            n_d <= n_b; lc_d <= lc_b; lok_d <= lok_b; f0_d <= f0_b;
        end
    end

    // ------------------------------------------------------------ S4: per-edge codes
    wire        in_launch = (lc_d < LAUNCH_W);
    wire        any_r     = (rt_d != 2'd0);
    wire        any_f     = (vft_d != 2'd0);
    wire [11:0] code_r    = in_launch ? {5'd0, lc_d} : (LAUNCH_W + n_d * FOLD_W + r_d);
    wire        straddle  = !in_launch && any_r && !(any_f && (f_d > r_d));
    wire [3:0]  nf_d      = n_d + {3'd0, straddle};
    wire [11:0] code_f    = LAUNCH_W + nf_d * FOLD_W + f_d;
    wire        n_ok      = (SUM != 0) ? 1'b1 : (n_d <= N_MAX);   // implied by ok_f when SUM = 1
    wire        ok_r      = lok_d & (in_launch |
                            (((rt_d == 2'd1) || (rt_d == 2'd2) || (rt_d == 2'd0 && !f0_d))
                             && (ft_d != 3'd5) && n_ok));
    wire        ok_f      = ((vft_d == 2'd1) || (vft_d == 2'd2)) && (nf_d <= N_MAX);

    reg [11:0] cr_e, cf_e;
    reg        okr_e, okf_e, lz_e;
    always @(posedge clk) begin
        if (rst) begin cr_e <= 0; cf_e <= 0; okr_e <= 1'b0; okf_e <= 1'b0; lz_e <= 1'b0; end
        else begin
            cr_e <= code_r; cf_e <= code_f; okr_e <= ok_r; okf_e <= ok_f;
            lz_e <= (lc_d == 7'd0);
        end
    end

    // ------------------------------------------------------------ S5: output
    localparam [FINE_BITS-1:0] FMAX = {FINE_BITS{1'b1}};
    wire [12:0] tot = cr_e + cf_e;
    always @(posedge clk) begin
        if (rst) begin fine <= 0; valid <= 1'b0; end
        else if (SUM != 0) begin
            fine  <= lz_e ? {FINE_BITS{1'b0}} : ((tot > FMAX) ? FMAX : tot[FINE_BITS-1:0]);
            valid <= okr_e & (lz_e | okf_e);
        end else begin
            fine  <= (cr_e > FMAX) ? FMAX : cr_e[FINE_BITS-1:0];
            valid <= okr_e;
        end
    end
endmodule
