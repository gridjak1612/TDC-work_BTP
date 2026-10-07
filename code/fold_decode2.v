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
// Latency 4: S1 bubble filter | S2 edges, chunk encode, n, launch | S3 merge |
// S4 code. Reference model: fold_model3.py (bit-exact).
// =============================================================================
module fold_decode2 #(
    parameter integer LAUNCH_W  = 32,
    parameter integer FOLD_W    = 136,
    parameter integer NCNT      = 8,
    parameter integer N_MAX     = 3,
    parameter integer FINE_BITS = 10
)(
    input  wire                            clk,
    input  wire                            rst,
    input  wire [LAUNCH_W+FOLD_W+NCNT-1:0] sampled,
    output reg  [FINE_BITS-1:0]            fine,
    output reg                             valid
);
    localparam integer SW  = LAUNCH_W + FOLD_W + NCNT;
    localparam integer CH  = 16;
    localparam integer NCH = (FOLD_W + CH - 1) / CH;
    localparam integer ZRUN = 6;                   // zeros required above a rising edge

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
    wire [NCH*CH-1:0] rise, fall;
    genvar g;
    generate
        for (g = 0; g < NCH*CH; g = g + 1) begin : g_edge
            if (g >= 1 && g < FOLD_W) begin : g_in
                // a rising edge counts only if its pulse follows: ZRUN zeros
                // above it, or zeros up to E plus counting tap 0 = 0. Rejects
                // the E artifact (...0110 at the top, tap 167 lagging).
                if (g + ZRUN <= FOLD_W) begin : g_mid
                    assign rise[g] = fa[g-1] & ~(|fa[g +: ZRUN]);
                end else begin : g_top
                    assign rise[g] = fa[g-1] & ~(|fa[FOLD_W-1:g]) & ~ca[0] & ~ca[1];
                end
                assign fall[g] = ~fa[g-1] &  fa[g];
            end else begin : g_out
                assign rise[g] = 1'b0;
                assign fall[g] = 1'b0;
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

    wire [NCNT:0] seq = {ca, fa[FOLD_W-1]};
    integer j;
    reg [3:0] n_c;
    always @(*) begin
        n_c = 4'd0;
        // E -> cnt[0] counts only if cnt[1] is 0 too: a ragged FALLING edge at
        // E can make tap 168 read 0 with the 1-gap above it (tap 190 = 1).
        n_c = {3'd0, seq[0] & ~seq[1] & ~seq[2]};
        for (j = 1; j < NCNT; j = j + 1) n_c = n_c + (seq[j] & ~seq[j+1]);
    end

    reg [NCH-1:0] any_b;
    reg [3:0]     hi_b   [0:NCH-1];
    reg [4:0]     rc_b   [0:NCH-1];
    reg [4:0]     fc_b   [0:NCH-1];
    reg [3:0]     n_b;
    reg [6:0]     lc_b;
    reg           lok_b, f0_b;
    integer c;
    always @(posedge clk) begin
        if (rst) begin
            any_b <= 0; n_b <= 0; lc_b <= 0; lok_b <= 1'b0; f0_b <= 1'b0;
            for (c = 0; c < NCH; c = c + 1) begin hi_b[c] <= 0; rc_b[c] <= 0; fc_b[c] <= 0; end
        end else begin
            for (c = 0; c < NCH; c = c + 1) begin
                any_b[c] <= |rise[c*CH +: CH];
                hi_b[c]  <= hi16 (rise[c*CH +: CH]);
                rc_b[c]  <= cnt16(rise[c*CH +: CH]);
                fc_b[c]  <= cnt16(fall[c*CH +: CH]);
            end
            n_b   <= n_c;
            lc_b  <= popl(la);
            lok_b <= therm_ok(la);
            f0_b  <= fa[0];
        end
    end

    // ------------------------------------------------------------ S3: merge chunks
    reg [7:0] r_c, rt_c, ft_c;
    integer m;
    always @(*) begin
        r_c = 8'd0; rt_c = 8'd0; ft_c = 8'd0;
        for (m = 0; m < NCH; m = m + 1) begin
            if (any_b[m]) r_c = m * CH + hi_b[m];      // highest chunk wins
            rt_c = rt_c + rc_b[m];
            ft_c = ft_c + fc_b[m];
        end
    end

    reg [7:0] r_d, rt_d, ft_d;
    reg [3:0] n_d;
    reg [6:0] lc_d;
    reg       lok_d, f0_d;
    always @(posedge clk) begin
        if (rst) begin r_d <= 0; rt_d <= 0; ft_d <= 0; n_d <= 0; lc_d <= 0; lok_d <= 1'b0; f0_d <= 1'b0; end
        else begin
            r_d <= r_c; rt_d <= rt_c; ft_d <= ft_c;
            n_d <= n_b; lc_d <= lc_b; lok_d <= lok_b; f0_d <= f0_b;
        end
    end

    // ------------------------------------------------------------ S4: code
    localparam [FINE_BITS-1:0] FMAX = {FINE_BITS{1'b1}};
    wire        in_launch = (lc_d < LAUNCH_W);
    wire [7:0]  pos       = (rt_d != 0) ? r_d : 8'd0;
    wire [15:0] full      = LAUNCH_W + n_d * FOLD_W + pos;
    wire        edges_ok  = ((rt_d == 8'd1) || (rt_d == 8'd2) || (rt_d == 8'd0 && !f0_d))
                          && (ft_d <= 8'd4) && (n_d <= N_MAX);

    always @(posedge clk) begin
        if (rst) begin fine <= 0; valid <= 1'b0; end
        else begin
            fine  <= in_launch ? {{(FINE_BITS-7){1'b0}}, lc_d}
                               : ((full > FMAX) ? FMAX : full[FINE_BITS-1:0]);
            valid <= lok_d & (in_launch | edges_ok);
        end
    end
endmodule
