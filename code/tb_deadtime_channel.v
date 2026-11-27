`timescale 1ns/1ps
// =============================================================================
// tb_deadtime_channel -- Step 4: dead time of one folded channel (CAP2, FOLD_Z),
// behavioural delay line (fold_tdl BEHAV = 1: carry4_dly transport delays,
// return path, node C), so fronts, laps, pulse death after the hit falls and
// the drain of old pulses through the counting taps are all modelled.
//
// Stimulus per trial: two hits on one line, random phase (1 ps steps):
//      hit1 high W1 ns, low G ns, hit2 high W2 ns   (rise-to-rise = W1 + G)
// DUTs (same line):
//   u_b : today's channel, re-armed by the TB the clock after `done` rises
//         (an ideal, immediate clear_status; the board waits for the UART)
//   u_0 : SELF_REARM, COARSE_MODE 1, LOOP_MODE 0 (today's loop gate)
//   u_2 : SELF_REARM, COARSE_MODE 1, LOOP_MODE 2 (loop always closed)
// References: u_r1 sees hit1 alone, u_r2 hit2 alone (today's channel, cleared
// between trials). A DUT result is CORRECT when fine and valid equal the
// reference's and coarse differs from it by the same constant as on an
// isolated hit. Per trial and DUT: OK2 (both hits correct), MISS2 (hit 2 not
// captured, hit 1 correct), MISS1 (hit 1 not captured: too narrow), BAD (a
// captured result is wrong, or an extra result appears).
//
// Pass line (the claims Step 4 rests on):
//   "TB PASS: deadtime" when, for u_2, every trial with W1 >= 5.2, G >= 5.2,
//   W2 >= 5.2 ns is OK2 and u_2 never produces a BAD result (any W, G).
//   u_b and u_0 are negative controls: with a fast re-arm, today's loop gate DOES
//   produce wrong codes (the loop is open during a captured hit's first lap).
// Icarus: see run_tb_deadtime.sh
// =============================================================================
module tb_deadtime_channel;
    localparam integer FB = 11;
    localparam integer SW = 176;
    parameter integer NTRIAL = 24;       // trials per (W1, G) cell
    parameter integer SEED   = 7;
    parameter integer GSET   = 0;        // 0: gaps 2..16 ns (fine); 1: gaps 10..60 ns (today's channel); 2: boundary

    reg clk = 1'b0;
    always #2.5 clk = ~clk;
    reg rst = 1'b1;
    reg h1 = 1'b0, h2 = 1'b0;
    wire hit = h1 | h2;
    reg clr_ref = 1'b0, clr_b = 1'b0;

    wire [13:0] cnt;
    coarse_counter #(.WIDTH(14)) u_cnt (.clk(clk), .rst(rst), .count(cnt));

    // ---------------------------------------------------------------- DUTs
    wire [13:0] co_b, co_0, co_2, co_r1, co_r2;
    wire [FB-1:0] fi_b, fi_0, fi_2, fi_r1, fi_r2;
    wire va_b, va_0, va_2, va_r1, va_r2, rd_b, rd_0, rd_2, rd_r1, rd_r2, dn_b, dn_0, dn_2, dn_r1, dn_r2;

    tdc_channel_fold #(.FINE_BITS(FB), .CAP_MODE(2)) u_b (
        .clk(clk), .rst(rst), .event_in(hit), .clear_status(clr_b), .self_rearm(1'b0), .coarse_count(cnt),
        .coarse_out(co_b), .fine_out(fi_b), .valid_out(va_b), .ready(rd_b), .done(dn_b), .raw_out());
    tdc_channel_fold #(.FINE_BITS(FB), .CAP_MODE(2), .SELF_REARM(1), .COARSE_MODE(1), .LOOP_MODE(0)) u_0 (
        .clk(clk), .rst(rst), .event_in(hit), .clear_status(1'b0), .self_rearm(1'b1), .coarse_count(cnt),
        .coarse_out(co_0), .fine_out(fi_0), .valid_out(va_0), .ready(rd_0), .done(dn_0), .raw_out());
    tdc_channel_fold #(.FINE_BITS(FB), .CAP_MODE(2), .SELF_REARM(1), .COARSE_MODE(1), .LOOP_MODE(2)) u_2 (
        .clk(clk), .rst(rst), .event_in(hit), .clear_status(1'b0), .self_rearm(1'b1), .coarse_count(cnt),
        .coarse_out(co_2), .fine_out(fi_2), .valid_out(va_2), .ready(rd_2), .done(dn_2), .raw_out());
    tdc_channel_fold #(.FINE_BITS(FB), .CAP_MODE(2)) u_r1 (
        .clk(clk), .rst(rst), .event_in(h1), .clear_status(clr_ref), .self_rearm(1'b0), .coarse_count(cnt),
        .coarse_out(co_r1), .fine_out(fi_r1), .valid_out(va_r1), .ready(rd_r1), .done(dn_r1), .raw_out());
    tdc_channel_fold #(.FINE_BITS(FB), .CAP_MODE(2)) u_r2 (
        .clk(clk), .rst(rst), .event_in(h2), .clear_status(clr_ref), .self_rearm(1'b0), .coarse_count(cnt),
        .coarse_out(co_r2), .fine_out(fi_r2), .valid_out(va_r2), .ready(rd_r2), .done(dn_r2), .raw_out());
    defparam u_b.tdl_inst.BEHAV  = 1;
    defparam u_0.tdl_inst.BEHAV  = 1;
    defparam u_2.tdl_inst.BEHAV  = 1;
    defparam u_r1.tdl_inst.BEHAV = 1;
    defparam u_r2.tdl_inst.BEHAV = 1;

    // ideal immediate re-arm for u_b: one-clock clear the clock after done rises
    reg dn_b_d = 1'b0;
    always @(posedge clk) begin
        dn_b_d <= dn_b;
        clr_b  <= dn_b & ~dn_b_d;
    end

    // ---------------------------------------------------------------- result logs
    // up to 4 results per DUT per trial: coarse, fine, valid
    integer nb, n0, n2, nr1, nr2;
    reg [13:0] cb [0:3], c0 [0:3], c2 [0:3]; reg [FB-1:0] fb_ [0:3], f0 [0:3], f2 [0:3]; reg vb [0:3], v0 [0:3], v2 [0:3];
    reg [13:0] cr1, cr2; reg [FB-1:0] fr1, fr2; reg vr1, vr2;
    always @(posedge clk) begin
        if (rd_b)  begin if (nb < 4) begin cb[nb] <= co_b; fb_[nb] <= fi_b; vb[nb] <= va_b; end nb <= nb + 1; end
        if (rd_0)  begin if (n0 < 4) begin c0[n0] <= co_0; f0[n0]  <= fi_0; v0[n0] <= va_0; end n0 <= n0 + 1; end
        if (rd_2)  begin if (n2 < 4) begin c2[n2] <= co_2; f2[n2]  <= fi_2; v2[n2] <= va_2; end n2 <= n2 + 1; end
        if (rd_r1) begin cr1 <= co_r1; fr1 <= fi_r1; vr1 <= va_r1; nr1 <= nr1 + 1; end
        if (rd_r2) begin cr2 <= co_r2; fr2 <= fi_r2; vr2 <= va_r2; nr2 <= nr2 + 1; end
    end

    // coarse offsets DUT - reference, learned on isolated hits (must stay constant)
    integer kb = -99999, k0 = -99999, k2 = -99999;

    // classification counters per DUT: [cell][class]
    localparam integer NW = 4, NG = 9;
    real    wlist [0:NW-1];
    real    glist [0:NG-1];
    integer ok2 [0:2][0:NW-1][0:NG-1];
    integer ms2 [0:2][0:NW-1][0:NG-1];
    integer ms1 [0:2][0:NW-1][0:NG-1];
    integer bad [0:2][0:NW-1][0:NG-1];
    integer badtot [0:2];
    integer gate_fail = 0, nbadprint = 0;

    function integer cdiff; input [13:0] a, b; begin cdiff = (a - b) & 14'h3FFF; if (cdiff > 8191) cdiff = cdiff - 16384; end endfunction

    // classify one DUT's results against the references; returns 0 OK2, 1 MISS2, 2 MISS1, 3 BAD
    task classify;
        input integer d;           // 0 = u_b, 1 = u_0, 2 = u_2
        input integer n;
        input [13:0] ca0, ca1; input [FB-1:0] fa0, fa1; input va0, va1;
        output integer cls;
        integer k, ka, kb2;
        begin
            k = (d == 0) ? kb : (d == 1) ? k0 : k2;
            if (n == 0) cls = 2;
            else begin
                ka = cdiff(ca0, cr1);
                if (fa0 == fr1 && va0 == vr1 && ka == k) begin
                    if (n == 1) cls = 1;
                    else if (n == 2) begin
                        kb2 = cdiff(ca1, cr2);
                        cls = (fa1 == fr2 && va1 == vr2 && kb2 == k) ? 0 : 3;
                    end else cls = 3;
                end else begin
                    // first result might be hit 2 if hit 1 was too narrow to be seen
                    kb2 = cdiff(ca0, cr2);
                    if (n == 1 && nr1 == 0 && fa0 == fr2 && va0 == vr2 && kb2 == k) cls = 2;
                    else cls = 3;
                end
            end
        end
    endtask

    integer wi, gi, t, ph, cls, d, base_nr1, base_nr2;
    real w1, g, w2;
    integer seed;
    initial begin
        seed = SEED;
        if (GSET == 2) begin
            wlist[0] = 4.9;  wlist[1] = 5.1; wlist[2] = 5.2; wlist[3] = 60.0;   // 60 ns: long hit, pulse laps until it falls
        end else begin
            wlist[0] = 4.0;  wlist[1] = 5.2; wlist[2] = 6.0; wlist[3] = 9.0;
        end
        if (GSET == 0) begin
            glist[0] = 2.0;  glist[1] = 3.5; glist[2] = 4.5; glist[3] = 5.2; glist[4] = 6.0;
            glist[5] = 7.0;  glist[6] = 9.0; glist[7] = 12.0; glist[8] = 16.0;
        end else if (GSET == 1) begin
            glist[0] = 10.0; glist[1] = 15.0; glist[2] = 20.0; glist[3] = 25.0; glist[4] = 30.0;
            glist[5] = 35.0; glist[6] = 40.0; glist[7] = 50.0; glist[8] = 60.0;
        end else begin
            glist[0] = 4.8;  glist[1] = 4.9;  glist[2] = 5.0;  glist[3] = 5.1;  glist[4] = 5.2;
            glist[5] = 5.5;  glist[6] = 6.5;  glist[7] = 8.0;  glist[8] = 11.0;
        end
        for (d = 0; d < 3; d = d + 1) begin
            badtot[d] = 0;
            for (wi = 0; wi < NW; wi = wi + 1) for (gi = 0; gi < NG; gi = gi + 1) begin
                ok2[d][wi][gi] = 0; ms2[d][wi][gi] = 0; ms1[d][wi][gi] = 0; bad[d][wi][gi] = 0;
            end
        end
        nb = 0; n0 = 0; n2 = 0; nr1 = 0; nr2 = 0;
        repeat (20) @(posedge clk);
        rst = 1'b0;
        repeat (40) @(posedge clk);

        // ---- learn the coarse offsets on one isolated, wide hit (hit 1 only)
        @(posedge clk); #1.234; h1 = 1'b1; #40; h1 = 1'b0;
        repeat (40) @(posedge clk);
        kb = cdiff(cb[0], cr1); k0 = cdiff(c0[0], cr1); k2 = cdiff(c2[0], cr1);
        if (nb != 1 || n0 != 1 || n2 != 1 || nr1 != 1 || fb_[0] != fr1 || f0[0] != fr1 || f2[0] != fr1) begin
            $display("TB FAIL: isolated hit not identical across DUTs (n %0d %0d %0d ref %0d; fine %0d %0d %0d ref %0d)",
                     nb, n0, n2, nr1, fb_[0], f0[0], f2[0], fr1);
            $finish;
        end
        $display("TB: coarse offsets DUT-ref: u_b %0d, u_0 %0d, u_2 %0d (isolated hit, fine %0d)", kb, k0, k2, fr1);
        clr_ref = 1'b1; repeat (3) @(posedge clk); clr_ref = 1'b0;
        repeat (20) @(posedge clk);

        for (wi = 0; wi < NW; wi = wi + 1)
        for (gi = 0; gi < NG; gi = gi + 1)
        for (t = 0; t < NTRIAL; t = t + 1) begin
            w1 = wlist[wi]; w2 = wlist[wi]; g = glist[gi];
            nb = 0; n0 = 0; n2 = 0; nr1 = 0; nr2 = 0;
            @(posedge clk);
            ph = $urandom(seed) % 5000; seed = seed + 1;
            #(ph / 1000.0);
            h1 = 1'b1; #(w1); h1 = 1'b0;
            #(g);
            h2 = 1'b1; #(w2); h2 = 1'b0;
            repeat (30) @(posedge clk);
            for (d = 0; d < 3; d = d + 1) begin
                if (d == 0)      classify(0, nb, cb[0], cb[1], fb_[0], fb_[1], vb[0], vb[1], cls);
                else if (d == 1) classify(1, n0, c0[0], c0[1], f0[0], f0[1], v0[0], v0[1], cls);
                else             classify(2, n2, c2[0], c2[1], f2[0], f2[1], v2[0], v2[1], cls);
                case (cls)
                    0: ok2[d][wi][gi] = ok2[d][wi][gi] + 1;
                    1: ms2[d][wi][gi] = ms2[d][wi][gi] + 1;
                    2: ms1[d][wi][gi] = ms1[d][wi][gi] + 1;
                    default: begin
                        bad[d][wi][gi] = bad[d][wi][gi] + 1; badtot[d] = badtot[d] + 1;
                        if (nbadprint < 12) begin
                            nbadprint = nbadprint + 1;
                            $display("TB: BAD dut %0d W %.1f G %.1f ph %0d: n=%0d ref1 n%0d f%0d v%0d ref2 n%0d f%0d v%0d | got f %0d %0d v %0d %0d",
                                d, w1, g, ph, (d==0)?nb:(d==1)?n0:n2, nr1, fr1, vr1, nr2, fr2, vr2,
                                (d==0)?fb_[0]:(d==1)?f0[0]:f2[0], (d==0)?fb_[1]:(d==1)?f0[1]:f2[1],
                                (d==0)?vb[0]:(d==1)?v0[0]:v2[0], (d==0)?vb[1]:(d==1)?v0[1]:v2[1]);
                        end
                    end
                endcase
                if (d == 2 && w1 >= 5.2 && g >= 5.2 && cls != 0) gate_fail = gate_fail + 1;
            end
            // references and u_b back to armed and idle
            clr_ref = 1'b1; repeat (3) @(posedge clk); clr_ref = 1'b0;
            repeat (10) @(posedge clk);
        end

        // ---------------------------------------------------------------- report
        $display("TB: per cell OK2/MISS2/MISS1/BAD out of %0d trials (W = W1 = W2 high, G = low gap, rise-to-rise = W + G)", NTRIAL);
        for (d = 0; d < 3; d = d + 1) begin
            $display("TB: ---- %s", (d == 0) ? "u_b: today's channel + ideal immediate clear_status" :
                                     (d == 1) ? "u_0: self re-arm, loop gate as today (LOOP_MODE 0)" :
                                                "u_2: self re-arm, loop always closed (LOOP_MODE 2)");
            for (wi = 0; wi < NW; wi = wi + 1) begin
                $write("TB:   W %4.1f |", wlist[wi]);
                for (gi = 0; gi < NG; gi = gi + 1)
                    $write(" G%4.1f:%2d/%2d/%2d/%2d", glist[gi], ok2[d][wi][gi], ms2[d][wi][gi], ms1[d][wi][gi], bad[d][wi][gi]);
                $write("\n");
            end
        end
        $display("TB: BAD totals u_b %0d, u_0 %0d, u_2 %0d; u_2 failures with W,G >= 5.2 ns: %0d", badtot[0], badtot[1], badtot[2], gate_fail);
        // u_b and u_0 are NEGATIVE controls: with a fast re-arm, today's loop gate (opened on
        // done, closed through hs0/hs1) lets a hit be captured while its first lap ran with the
        // loop open -> wrong code. Today's board is safe only because re-arm waits ~50 us
        // for the UART. Neither may be built with a fast re-arm. Only u_2 is judged.
        $display("TB: negative controls (expected BAD > 0): u_b %0d, u_0 %0d", badtot[0], badtot[1]);
        if (badtot[2] == 0 && gate_fail == 0) $display("TB PASS: deadtime");
        else $display("TB FAIL: deadtime");
        $finish;
    end
endmodule
