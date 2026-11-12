`timescale 1ns/1ps
// =============================================================================
// tb_snapshot_srl -- snapshot_fold SRL = 1 must behave exactly like SRL = 0.
//   Random din every clock, random rst pulses, random capture_enable (never in
//   the first 3 edges after rst is released -- capture_controller cannot issue
//   one earlier), use_prev = dual & own prev_hit (as in tdc_channel_fold) with
//   dual toggled at random. Compares captured and prev_hit on every clock.
// =============================================================================
module tb_snapshot_srl;
    localparam integer W = 176, DEPTH = 4, HIT = 8, NCYC = 40000;
    reg clk = 1'b0;
    always #2.5 clk = ~clk;

    reg          rst = 1'b1, ce = 1'b0, dual = 1'b1;
    reg  [W-1:0] din = 0;
    wire [W-1:0] cap0, cap1;
    wire         ph0, ph1;

    snapshot_fold #(.WIDTH(W), .DEPTH(DEPTH), .HIT_BIT(HIT), .SRL(0)) u_ff (
        .clk(clk), .rst(rst), .capture_enable(ce), .use_prev(dual & ph0),
        .din(din), .captured(cap0), .prev_hit(ph0));
    snapshot_fold #(.WIDTH(W), .DEPTH(DEPTH), .HIT_BIT(HIT), .SRL(1)) u_srl (
        .clk(clk), .rst(rst), .capture_enable(ce), .use_prev(dual & ph1),
        .din(din), .captured(cap1), .prev_hit(ph1));

    integer cyc, k, since_rst = 0, errors = 0, ncap = 0, nprev = 0, nrst = 0;
    initial begin
        for (cyc = 0; cyc < NCYC; cyc = cyc + 1) begin
            @(negedge clk);
            // compare state produced by the previous edge
            if (cyc > 8 && (cap0 !== cap1 || ph0 !== ph1)) begin
                errors = errors + 1;
                if (errors <= 10) $display("TB: cycle %0d mismatch ph %b/%b cap differs %0d", cyc, ph0, ph1, cap0 !== cap1);
            end
            // drive the next edge
            for (k = 0; k < W; k = k + 32) din[k +: 32] = $random;
            if (cyc < 5)                 rst = 1'b1;
            else if (($random & 1023) == 0) begin rst = 1'b1; nrst = nrst + 1; end
            else                         rst = 1'b0;
            since_rst = rst ? 0 : since_rst + 1;
            ce   = (since_rst >= 4) && (($random & 3) == 0);
            if (($random & 255) == 0) dual = ~dual;
            if (ce) begin ncap = ncap + 1; nprev = nprev + (dual & ph0); end
        end
        if (errors == 0) $display("TB PASS: %0d cycles, %0d captures (%0d from the previous edge), %0d rst pulses, SRL == FF",
                                  NCYC, ncap, nprev, nrst);
        else             $display("TB FAIL: %0d mismatching cycles", errors);
        $finish;
    end
endmodule
