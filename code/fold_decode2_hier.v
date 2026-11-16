`timescale 1ns/1ps
// =============================================================================
// fold_decode2_hier -- PHASE A COST ANALYSIS ONLY. Not used by any build.
//
// Same function, ports, parameters and pipeline as fold_decode2.v (latency 5),
// with every combinational function moved into its own module so that
//   synth_design -flatten_hierarchy none
//   report_utilization -hierarchical
// shows LUTs per function. All flip-flops stay in this top module, in the
// same stages as fold_decode2. Cross-boundary optimisation is lost, so the sum
// of the parts is expected to be somewhat ABOVE the flat fold_decode2 count;
// the flat OOC run of fold_decode2 is the reference total.
//
//   S1  fdh_filter   bub_l, bub_f         (5-tap majority, launch + fold)
//   S2  fdh_edges    rise / fall / vfall vectors
//       fdh_cnt      cnt_r, cnt_f, cnt_vf (9 chunk popcounts each)
//       fdh_hi       hi_r, hi_vf          (9 chunk "any" + highest index)
//       fdh_lap      lap                  (n from E + counting taps)
//       fdh_launch   lnc                  (launch popcount + thermometer check)
//   S3  fdh_mpos     mp_r, mp_f           (highest chunk wins)
//       fdh_msum     ms_r, ms_f, ms_vf    (sum of 9 chunk counts)
//   S4  fdh_codes    codes                (code_r, code_f, ok_r, ok_f)
//   S5  fdh_out      outp                 (sum, saturate, valid)
// =============================================================================
module fold_decode2_hier #(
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

    // ------------------------------------------------------------ S1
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

    // ------------------------------------------------------------ S2
    wire [NCH*CH-1:0] rise, fall, vfall;
    fdh_edges #(.FOLD_W(FOLD_W), .NCNT(NCNT), .NB(NCH*CH)) edges (
        .fa(fa), .ca(ca), .rise(rise), .fall(fall), .vfall(vfall));

    wire [NCH*5-1:0] rc_w, fc_w, vfc_w;
    fdh_cnt #(.NCH(NCH)) cnt_r  (.v(rise),  .cnt(rc_w));
    fdh_cnt #(.NCH(NCH)) cnt_f  (.v(fall),  .cnt(fc_w));
    fdh_cnt #(.NCH(NCH)) cnt_vf (.v(vfall), .cnt(vfc_w));

    wire [NCH-1:0]   any_w, anyf_w;
    wire [NCH*4-1:0] hi_w, hif_w;
    fdh_hi #(.NCH(NCH)) hi_r  (.v(rise),  .any(any_w),  .hi(hi_w));
    fdh_hi #(.NCH(NCH)) hi_vf (.v(vfall), .any(anyf_w), .hi(hif_w));

    wire [3:0] n_w;
    fdh_lap #(.NCNT(NCNT)) lap (.seq({ca, fa[FOLD_W-1]}), .n(n_w));

    wire [6:0] lc_w;
    wire       lok_w;
    fdh_launch #(.LAUNCH_W(LAUNCH_W)) lnc (.v(la), .cnt(lc_w), .ok(lok_w));

    reg [NCH-1:0]   any_b, anyf_b;
    reg [NCH*4-1:0] hi_b, hif_b;
    reg [NCH*5-1:0] rc_b, fc_b, vfc_b;
    reg [3:0]       n_b;
    reg [6:0]       lc_b;
    reg             lok_b, f0_b;
    always @(posedge clk) begin
        if (rst) begin
            any_b <= 0; anyf_b <= 0; hi_b <= 0; hif_b <= 0; rc_b <= 0; fc_b <= 0; vfc_b <= 0;
            n_b <= 0; lc_b <= 0; lok_b <= 1'b0; f0_b <= 1'b0;
        end else begin
            any_b <= any_w; anyf_b <= anyf_w; hi_b <= hi_w; hif_b <= hif_w;
            rc_b <= rc_w; fc_b <= fc_w; vfc_b <= vfc_w;
            n_b <= n_w; lc_b <= lc_w; lok_b <= lok_w; f0_b <= fa[0];
        end
    end

    // ------------------------------------------------------------ S3
    wire [7:0] r_c, f_c, rt_c, ft_c, vft_c;
    fdh_mpos #(.NCH(NCH)) mp_r (.any(any_b),  .hi(hi_b),  .pos(r_c));
    fdh_mpos #(.NCH(NCH)) mp_f (.any(anyf_b), .hi(hif_b), .pos(f_c));
    fdh_msum #(.NCH(NCH)) ms_r  (.c(rc_b),  .s(rt_c));
    fdh_msum #(.NCH(NCH)) ms_f  (.c(fc_b),  .s(ft_c));
    fdh_msum #(.NCH(NCH)) ms_vf (.c(vfc_b), .s(vft_c));

    reg [7:0] r_d, rt_d, ft_d, f_d, vft_d;
    reg [3:0] n_d;
    reg [6:0] lc_d;
    reg       lok_d, f0_d;
    always @(posedge clk) begin
        if (rst) begin
            r_d <= 0; rt_d <= 0; ft_d <= 0; f_d <= 0; vft_d <= 0;
            n_d <= 0; lc_d <= 0; lok_d <= 1'b0; f0_d <= 1'b0;
        end else begin
            r_d <= r_c; rt_d <= rt_c; ft_d <= ft_c; f_d <= f_c; vft_d <= vft_c;
            n_d <= n_b; lc_d <= lc_b; lok_d <= lok_b; f0_d <= f0_b;
        end
    end

    // ------------------------------------------------------------ S4
    wire [11:0] code_r, code_f;
    wire        ok_r, ok_f, lz;
    fdh_codes #(.LAUNCH_W(LAUNCH_W), .FOLD_W(FOLD_W), .N_MAX(N_MAX)) codes (
        .r_d(r_d), .rt_d(rt_d), .ft_d(ft_d), .f_d(f_d), .vft_d(vft_d), .n_d(n_d),
        .lc_d(lc_d), .lok_d(lok_d), .f0_d(f0_d),
        .code_r(code_r), .code_f(code_f), .ok_r(ok_r), .ok_f(ok_f), .lz(lz));

    reg [11:0] cr_e, cf_e;
    reg        okr_e, okf_e, lz_e;
    always @(posedge clk) begin
        if (rst) begin cr_e <= 0; cf_e <= 0; okr_e <= 1'b0; okf_e <= 1'b0; lz_e <= 1'b0; end
        else begin cr_e <= code_r; cf_e <= code_f; okr_e <= ok_r; okf_e <= ok_f; lz_e <= lz; end
    end

    // ------------------------------------------------------------ S5
    wire [FINE_BITS-1:0] fine_w;
    wire                 valid_w;
    fdh_out #(.FINE_BITS(FINE_BITS), .SUM(SUM)) outp (
        .cr_e(cr_e), .cf_e(cf_e), .okr_e(okr_e), .okf_e(okf_e), .lz_e(lz_e),
        .fine(fine_w), .valid(valid_w));
    always @(posedge clk) begin
        if (rst) begin fine <= 0; valid <= 1'b0; end
        else     begin fine <= fine_w; valid <= valid_w; end
    end
endmodule

// ---------------------------------------------------------------------------
module fdh_edges #(parameter integer FOLD_W = 136, NCNT = 8, NB = 144) (
    input  wire [FOLD_W-1:0] fa,
    input  wire [NCNT-1:0]   ca,
    output wire [NB-1:0]     rise, fall, vfall
);
    localparam integer ZRUN = 6;
    genvar g;
    generate
        for (g = 0; g < NB; g = g + 1) begin : g_edge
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
endmodule

// ---------------------------------------------------------------------------
module fdh_cnt #(parameter integer NCH = 9) (
    input  wire [NCH*16-1:0] v,
    output reg  [NCH*5-1:0]  cnt
);
    integer c, k;
    reg [4:0] s;
    always @(*) begin
        cnt = 0;
        for (c = 0; c < NCH; c = c + 1) begin
            s = 5'd0;
            for (k = 0; k < 16; k = k + 1) s = s + v[c*16 + k];
            cnt[c*5 +: 5] = s;
        end
    end
endmodule

// ---------------------------------------------------------------------------
module fdh_hi #(parameter integer NCH = 9) (
    input  wire [NCH*16-1:0] v,
    output reg  [NCH-1:0]    any,
    output reg  [NCH*4-1:0]  hi
);
    integer c, k;
    reg [3:0] h;
    always @(*) begin
        any = 0; hi = 0;
        for (c = 0; c < NCH; c = c + 1) begin
            h = 4'd0;
            for (k = 0; k < 16; k = k + 1) if (v[c*16 + k]) h = k;
            hi[c*4 +: 4] = h;
            any[c] = |v[c*16 +: 16];
        end
    end
endmodule

// ---------------------------------------------------------------------------
module fdh_lap #(parameter integer NCNT = 8) (
    input  wire [NCNT:0] seq,
    output reg  [3:0]    n
);
    integer j;
    always @(*) begin
        n = {3'd0, seq[0] & ~seq[1] & ~seq[2]};
        for (j = 1; j < NCNT; j = j + 1) n = n + (seq[j] & ~seq[j+1]);
    end
endmodule

// ---------------------------------------------------------------------------
module fdh_launch #(parameter integer LAUNCH_W = 32) (
    input  wire [LAUNCH_W-1:0] v,
    output reg  [6:0]          cnt,
    output reg                 ok
);
    integer k;
    always @(*) begin
        cnt = 7'd0; ok = 1'b1;
        for (k = 0; k < LAUNCH_W; k = k + 1) cnt = cnt + v[k];
        for (k = 0; k < LAUNCH_W - 1; k = k + 1) if (~v[k] & v[k+1]) ok = 1'b0;
    end
endmodule

// ---------------------------------------------------------------------------
module fdh_mpos #(parameter integer NCH = 9) (
    input  wire [NCH-1:0]   any,
    input  wire [NCH*4-1:0] hi,
    output reg  [7:0]       pos
);
    integer m;
    always @(*) begin
        pos = 8'd0;
        for (m = 0; m < NCH; m = m + 1) if (any[m]) pos = m * 16 + hi[m*4 +: 4];
    end
endmodule

// ---------------------------------------------------------------------------
module fdh_msum #(parameter integer NCH = 9) (
    input  wire [NCH*5-1:0] c,
    output reg  [7:0]       s
);
    integer m;
    always @(*) begin
        s = 8'd0;
        for (m = 0; m < NCH; m = m + 1) s = s + c[m*5 +: 5];
    end
endmodule

// ---------------------------------------------------------------------------
module fdh_codes #(parameter integer LAUNCH_W = 32, FOLD_W = 136, N_MAX = 3) (
    input  wire [7:0]  r_d, rt_d, ft_d, f_d, vft_d,
    input  wire [3:0]  n_d,
    input  wire [6:0]  lc_d,
    input  wire        lok_d, f0_d,
    output wire [11:0] code_r, code_f,
    output wire        ok_r, ok_f, lz
);
    wire        in_launch = (lc_d < LAUNCH_W);
    wire [7:0]  pos       = (rt_d != 0) ? r_d : 8'd0;
    assign      code_r    = in_launch ? {5'd0, lc_d} : (LAUNCH_W + n_d * FOLD_W + pos);
    wire        straddle  = !in_launch && (rt_d != 0) && !((vft_d != 0) && (f_d > r_d));
    wire [3:0]  nf_d      = n_d + {3'd0, straddle};
    assign      code_f    = LAUNCH_W + nf_d * FOLD_W + f_d;
    assign      ok_r      = lok_d & (in_launch |
                            (((rt_d == 8'd1) || (rt_d == 8'd2) || (rt_d == 8'd0 && !f0_d))
                             && (ft_d <= 8'd4) && (n_d <= N_MAX)));
    assign      ok_f      = ((vft_d == 8'd1) || (vft_d == 8'd2)) && (nf_d <= N_MAX);
    assign      lz        = (lc_d == 7'd0);
endmodule

// ---------------------------------------------------------------------------
module fdh_out #(parameter integer FINE_BITS = 10, SUM = 1) (
    input  wire [11:0]          cr_e, cf_e,
    input  wire                 okr_e, okf_e, lz_e,
    output wire [FINE_BITS-1:0] fine,
    output wire                 valid
);
    localparam [FINE_BITS-1:0] FMAX = {FINE_BITS{1'b1}};
    wire [12:0] tot = cr_e + cf_e;
    generate if (SUM != 0) begin : g_sum
        assign fine  = lz_e ? {FINE_BITS{1'b0}} : ((tot > FMAX) ? FMAX : tot[FINE_BITS-1:0]);
        assign valid = okr_e & (lz_e | okf_e);
    end else begin : g_rise
        assign fine  = (cr_e > FMAX) ? FMAX : cr_e[FINE_BITS-1:0];
        assign valid = okr_e;
    end endgenerate
endmodule
