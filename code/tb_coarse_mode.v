`timescale 1ns/1ps
// =============================================================================
// tb_coarse_mode -- COARSE_MODE 1 (coarse read at `ready`) must give the SAME
// d_coarse as COARSE_MODE 0 (coarse held at capture) for every A/B pair.
//
// Two A/B channel pairs (CAP2, FOLD_Z, behavioural line) see the same START and
// STOP events; pair 0 uses COARSE_MODE 0, pair 1 COARSE_MODE 1. Each pair feeds
// its own interval_calculator. START/STOP: random phase, STOP from 60 ns BEFORE
// to 400 ns AFTER START (both orders, same and different clocks), re-armed after
// every record as the board does. Every record must match in d_coarse, fine_a,
// fine_b, valid_a, valid_b and timeout.
// Pass line: "TB PASS: coarse_mode d_coarse identical on N pairs".
// =============================================================================
module tb_coarse_mode;
    localparam integer FB = 11;
    parameter integer NPAIR = 400;
    reg clk = 1'b0;
    always #2.5 clk = ~clk;
    reg rst = 1'b1, ea = 1'b0, eb = 1'b0, clr = 1'b0;
    wire [13:0] cnt;
    coarse_counter #(.WIDTH(14)) u_cnt (.clk(clk), .rst(rst), .count(cnt));

    wire [13:0] ca0, cb0, ca1, cb1, dc0, dc1;
    wire [FB-1:0] fa0, fb0, fa1, fb1, ofa0, ofb0, ofa1, ofb1;
    wire va0, vb0, va1, vb1, ra0, rb0, ra1, rb1, ova0, ovb0, ova1, ovb1, to0, to1, mr0, mr1;

    tdc_channel_fold #(.FINE_BITS(FB), .CAP_MODE(2), .COARSE_MODE(0)) a0 (.clk(clk), .rst(rst), .event_in(ea), .clear_status(clr), .self_rearm(1'b0),
        .coarse_count(cnt), .coarse_out(ca0), .fine_out(fa0), .valid_out(va0), .ready(ra0), .done(), .raw_out());
    tdc_channel_fold #(.FINE_BITS(FB), .CAP_MODE(2), .COARSE_MODE(0)) b0 (.clk(clk), .rst(rst), .event_in(eb), .clear_status(clr), .self_rearm(1'b0),
        .coarse_count(cnt), .coarse_out(cb0), .fine_out(fb0), .valid_out(vb0), .ready(rb0), .done(), .raw_out());
    tdc_channel_fold #(.FINE_BITS(FB), .CAP_MODE(2), .COARSE_MODE(1)) a1 (.clk(clk), .rst(rst), .event_in(ea), .clear_status(clr), .self_rearm(1'b0),
        .coarse_count(cnt), .coarse_out(ca1), .fine_out(fa1), .valid_out(va1), .ready(ra1), .done(), .raw_out());
    tdc_channel_fold #(.FINE_BITS(FB), .CAP_MODE(2), .COARSE_MODE(1)) b1 (.clk(clk), .rst(rst), .event_in(eb), .clear_status(clr), .self_rearm(1'b0),
        .coarse_count(cnt), .coarse_out(cb1), .fine_out(fb1), .valid_out(vb1), .ready(rb1), .done(), .raw_out());
    defparam a0.tdl_inst.BEHAV = 1; defparam b0.tdl_inst.BEHAV = 1;
    defparam a1.tdl_inst.BEHAV = 1; defparam b1.tdl_inst.BEHAV = 1;

    interval_calculator #(.COARSE_BITS(14), .FINE_BITS(FB), .TIMEOUT_CYCLES(400)) ic0 (.clk(clk), .rst(rst),
        .ready_a(ra0), .coarse_a(ca0), .fine_a(fa0), .valid_a(va0), .ready_b(rb0), .coarse_b(cb0), .fine_b(fb0), .valid_b(vb0),
        .d_coarse(dc0), .fine_a_out(ofa0), .fine_b_out(ofb0), .valid_a_out(ova0), .valid_b_out(ovb0), .timeout(to0), .meas_ready(mr0));
    interval_calculator #(.COARSE_BITS(14), .FINE_BITS(FB), .TIMEOUT_CYCLES(400)) ic1 (.clk(clk), .rst(rst),
        .ready_a(ra1), .coarse_a(ca1), .fine_a(fa1), .valid_a(va1), .ready_b(rb1), .coarse_b(cb1), .fine_b(fb1), .valid_b(vb1),
        .d_coarse(dc1), .fine_a_out(ofa1), .fine_b_out(ofb1), .valid_a_out(ova1), .valid_b_out(ovb1), .timeout(to1), .meas_ready(mr1));

    // records are latched at meas_ready (d_coarse is combinational, valid on that cycle)
    reg [13:0] r_dc0, r_dc1; reg [FB-1:0] r_fa0, r_fb0, r_fa1, r_fb1; reg r_va0, r_vb0, r_va1, r_vb1, r_to0, r_to1;
    integer n0 = 0, n1 = 0;
    always @(posedge clk) begin
        if (mr0) begin r_dc0 <= dc0; r_fa0 <= ofa0; r_fb0 <= ofb0; r_va0 <= ova0; r_vb0 <= ovb0; r_to0 <= to0; n0 <= n0 + 1; end
        if (mr1) begin r_dc1 <= dc1; r_fa1 <= ofa1; r_fb1 <= ofb1; r_va1 <= ova1; r_vb1 <= ovb1; r_to1 <= to1; n1 <= n1 + 1; end
    end

    integer i, seed = 3, ph, off, errs = 0, g0, g1, k, dmin = 99999, dmax = -99999, dsig;
    initial begin
        repeat (20) @(posedge clk); rst = 1'b0; repeat (40) @(posedge clk);
        for (i = 0; i < NPAIR; i = i + 1) begin
            g0 = n0; g1 = n1;
            @(posedge clk);
            ph  = $urandom(seed) % 5000; seed = seed + 1;
            off = ($urandom(seed) % 460000) - 60000; seed = seed + 1;     // ps, STOP - START
            #(ph / 1000.0);
            if (off >= 0) begin
                ea = 1'b1; #(off / 1000.0); eb = 1'b1;
            end else begin
                eb = 1'b1; #(-off / 1000.0); ea = 1'b1;
            end
            #40; ea = 1'b0; eb = 1'b0;
            k = 0;
            while ((n0 == g0 || n1 == g1) && k < 600) begin @(posedge clk); k = k + 1; end
            @(posedge clk);
            if (n0 != g0 + 1 || n1 != g1 + 1 || r_dc0 !== r_dc1 || r_fa0 !== r_fa1 || r_fb0 !== r_fb1 ||
                r_va0 !== r_va1 || r_vb0 !== r_vb1 || r_to0 !== r_to1) begin
                errs = errs + 1;
                if (errs <= 10) $display("TB: pair %0d off %0d ps: mode0 dc %0d fa %0d fb %0d to %0d | mode1 dc %0d fa %0d fb %0d to %0d | records %0d %0d",
                                         i, off, r_dc0, r_fa0, r_fb0, r_to0, r_dc1, r_fa1, r_fb1, r_to1, n0 - g0, n1 - g1);
            end else begin
                dsig = (r_dc0 > 8191) ? r_dc0 - 16384 : r_dc0;
                if (dsig < dmin) dmin = dsig;
                if (dsig > dmax) dmax = dsig;
            end
            repeat (5) @(posedge clk);
            clr = 1'b1; repeat (4) @(posedge clk); clr = 1'b0;
            repeat (20) @(posedge clk);
        end
        $display("TB: %0d pairs, d_coarse range %0d .. %0d", NPAIR, dmin, dmax);
        if (errs == 0) $display("TB PASS: coarse_mode d_coarse identical on %0d pairs", NPAIR);
        else           $display("TB FAIL: %0d pairs differ", errs);
        $finish;
    end
endmodule
