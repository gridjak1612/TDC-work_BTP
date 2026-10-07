`timescale 1ns/1ps
// =============================================================================
// fold_decode2 -- folding step 3 decoder (two-edge launch, negative pulses).
//
// Snapshot (SW = LAUNCH_W + FOLD_W + NCNT bits, LSB first):
//   [LAUNCH_W-1:0]  launch taps 0..31 (monotonic step, front = trailing edge)
//   next FOLD_W     fold taps B..E    (one negative pulse per lap)
//   top NCNT        counting taps E+1+CNT_STEP*j
//
// Reference = RISING (trailing) edges: 1 below, 0 above, going up the chain.
//   rise[i] = f[i-1] & ~f[i], i = 1..FOLD_W-1   (pos = i)
//   r_old   = highest rise bit = the OLDEST rising edge still in the fold
//   n       = rising edges already past E = #(s[j] & ~s[j+1]) along
//             s = {f[E], cnt[0..NCNT-1]}
//   code    = launch popcount                  if the front is still in launch
//           = LAUNCH_W + n*FOLD_W + r_old       otherwise
//   Front exactly at B (launch full, no rise in the fold, f[0] = 0): pos 0.
//   While B emits a pulse (f[0..] = 0 under a full launch) an older rising
//   edge is always in the fold, so that boundary is never used.
//
// valid = launch is a clean bottom-up thermometer
//       & (front in launch
//          | ((1 <= #rise <= 2  |  (#rise == 0 & f[0] == 0))
//             & #fall <= 4 & n <= N_MAX))
//   rising edge at i counts only if f[i..i+5] = 0, or (near E) f[i..E] = 0
//   and counting taps 0 AND 1 = 0. Rejects the fake rise made when a pulse's
//   ragged FALLING edge crosses E (taps 167/168 can both read 0 then; tap 190
//   is in the 1-gap above it, never in a real pulse's body for laps 0-1).
//
// STEP 4 (SUM = 1): the leading (falling) edge is decoded the same way:
//   vfall[i] = falling edge with ZRUN zeros (or all taps to B) below it
//   f_old = highest vfall, nf = n + (oldest pulse straddles E: rising edge in
//   the fold, no vfall above it), code_f = LAUNCH_W + nf*FOLD_W + f_old
//   fine = code_r + code_f (sum of positions; one LUT calibrates the sum),
//   0 before the hit; valid = valid_r & (1 <= #vfall <= 2) & nf <= N_MAX.
// SUM = 0 gives exactly the step-3 rising-edge code.
//
// Latency 5: S1 filter | S2 edges, chunks, n, nf, launch | S3 merge |
// S4 per-edge codes | S5 sum. Reference model: fold_model3.py (bit-exact).
// =============================================================================
module fold_decode2 #(
    parameter integer LAUNCH_W  = 32,
    parameter integer FOLD_W    = 136,
    parameter integer NCNT      = 8,
    parameter integer N_MAX     = 3,
    parameter integer FINE_BITS = 10,
    parameter integer SUM       = 1      // 1: step 4 sum of both edge codes; 0: rising edge only (step 3)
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
    localparam integer ZRUN = 6;                   // pulse-body zeros required next to an edge

    // ------------------------------------------------------------ S1: filter
    wire [LAUNCH_W-1:0] launch_c;
    wire [FOLD_W-1:0]   fold_c;
    bubble_correction #(.WIDTH(LAUNCH_W)) bub_l (.raw_therm(sampled[LAUNCH_W-1:0]),                 .corrected(launch_c));
    bubble_correction #(.WIDTH(FOLD_W))   bub_f (.raw_therm(sampled[LAUNCH_W+FOLD_W-1:LAUNCH_W]),   .corrected(fold_c));

    reg [LAUNCH_W-1:0] la;
    reg [FOLD_W-1:0]   fa;
    reg [NCNT-1:0]     ca;
    always @(posedge clk) begin
        if (rst) begin la <= 0; fa <= 0; ca <= 0; end
        else begin
            la <= launch_c;
            fa <= fold_c;
            ca <= sampled[SW-1:LAUNCH_W+FOLD_W];
        end
    end

    // ------------------------------------------------------------ S2
    // rise[g] : trailing (rising) edge with its pulse body (ZRUN zeros) ABOVE it;
    //           near E: zeros up to E and counting taps 0, 1 = 0.
    // vfall[g]: leading (falling) edge with its pulse body (ZRUN zeros, or all
    //           taps down to B) BELOW it.
    // fall[g] : any falling transition (validity count only).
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
                assign rise[g]  = 1'b0;
                assign fall[g]  = 1'b0;
                assign vfall[g] = 1'b0;
            end
        end
    endgenerate

    function [4:0] cnt16;
        input [CH-1:0] v;
        integer k;
        begin
            cnt16 = 5'd0;
            for (k = 0; k < CH; k = k + 1) cnt16 = cnt16 + v[k];
        end
    endfunction

    function [3:0] hi16;                  // index of the highest set bit (0 if none)
        input [CH-1:0] v;
        integer k;
        begin
            hi16 = 4'd0;
            for (k = 0; k < CH; k = k + 1) if (v[k]) hi16 = k;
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

    function therm_ok;                    // no 0 below a 1 (pure bottom-up step)
        input [LAUNCH_W-1:0] v;
        integer k;
        begin
            therm_ok = 1'b1;
            for (k = 0; k < LAUNCH_W - 1; k = k + 1) if (~v[k] & v[k+1]) therm_ok = 1'b0;
        end
    endfunction

    // lap counts along s = {E, cnt[0..NCNT-1]}
    //   n  : rising edges past E  (s[j]=1, s[j+1]=0); E->cnt0 needs cnt1 = 0
    //   nf (S4): falling edges past E = n + 1 if the oldest pulse straddles E
    //            (rising edge in the fold, no valid falling edge above it).
    //            No counting taps needed: late in the window the first pulse's
    //            leading edge is past tap 322 and even past the chain end.
    wire [NCNT:0] seq = {ca, fa[FOLD_W-1]};
    integer j;
    reg [3:0] n_c;
    always @(*) begin
        n_c = {3'd0, seq[0] & ~seq[1] & ~seq[2]};
        for (j = 1; j < NCNT; j = j + 1) n_c = n_c + (seq[j] & ~seq[j+1]);
    end

    reg [NCH-1:0] any_b, anyf_b;
    reg [3:0]     hi_b   [0:NCH-1];
    reg [3:0]     hif_b  [0:NCH-1];
    reg [4:0]     rc_b   [0:NCH-1];
    reg [4:0]     fc_b   [0:NCH-1];
    reg [4:0]     vfc_b  [0:NCH-1];
    reg [3:0]     n_b;
    reg [6:0]     lc_b;
    reg           lok_b, f0_b;
    integer c;
    always @(posedge clk) begin
        if (rst) begin
            any_b <= 0; anyf_b <= 0; n_b <= 0; lc_b <= 0; lok_b <= 1'b0; f0_b <= 1'b0;
            for (c = 0; c < NCH; c = c + 1) begin
                hi_b[c] <= 0; hif_b[c] <= 0; rc_b[c] <= 0; fc_b[c] <= 0; vfc_b[c] <= 0;
            end
        end else begin
            for (c = 0; c < NCH; c = c + 1) begin
                any_b[c]  <= |rise[c*CH +: CH];
                hi_b[c]   <= hi16 (rise[c*CH +: CH]);
                rc_b[c]   <= cnt16(rise[c*CH +: CH]);
                fc_b[c]   <= cnt16(fall[c*CH +: CH]);
                anyf_b[c] <= |vfall[c*CH +: CH];
                hif_b[c]  <= hi16 (vfall[c*CH +: CH]);
                vfc_b[c]  <= cnt16(vfall[c*CH +: CH]);
            end
            n_b   <= n_c;
            lc_b  <= popl(la);
            lok_b <= therm_ok(la);
            f0_b  <= fa[0];
        end
    end

    // ------------------------------------------------------------ S3: merge chunks
    reg [7:0] r_c, rt_c, ft_c, f_c, vft_c;
    integer m;
    always @(*) begin
        r_c = 8'd0; rt_c = 8'd0; ft_c = 8'd0; f_c = 8'd0; vft_c = 8'd0;
        for (m = 0; m < NCH; m = m + 1) begin
            if (any_b[m])  r_c = m * CH + hi_b[m];     // highest chunk wins
            if (anyf_b[m]) f_c = m * CH + hif_b[m];
            rt_c  = rt_c  + rc_b[m];
            ft_c  = ft_c  + fc_b[m];
            vft_c = vft_c + vfc_b[m];
        end
    end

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

    // ------------------------------------------------------------ S4: per-edge codes
    wire        in_launch = (lc_d < LAUNCH_W);
    wire [7:0]  pos       = (rt_d != 0) ? r_d : 8'd0;
    wire [11:0] code_r    = in_launch ? {5'd0, lc_d} : (LAUNCH_W + n_d * FOLD_W + pos);
    wire        straddle  = !in_launch && (rt_d != 0) && !((vft_d != 0) && (f_d > r_d));
    wire [3:0]  nf_d      = n_d + {3'd0, straddle};
    wire [11:0] code_f    = LAUNCH_W + nf_d * FOLD_W + f_d;
    wire        ok_r      = lok_d & (in_launch |
                            (((rt_d == 8'd1) || (rt_d == 8'd2) || (rt_d == 8'd0 && !f0_d))
                             && (ft_d <= 8'd4) && (n_d <= N_MAX)));
    wire        ok_f      = ((vft_d == 8'd1) || (vft_d == 8'd2)) && (nf_d <= N_MAX);

    reg [11:0] cr_e, cf_e;
    reg        okr_e, okf_e, lz_e;
    always @(posedge clk) begin
        if (rst) begin cr_e <= 0; cf_e <= 0; okr_e <= 1'b0; okf_e <= 1'b0; lz_e <= 1'b0; end
        else begin
            cr_e <= code_r; cf_e <= code_f; okr_e <= ok_r; okf_e <= ok_f;
            lz_e <= (lc_d == 7'd0);                    // before the hit: railed code 0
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
