`timescale 1ns/1ps
// =============================================================================
// tb_cap2_channel -- A/B check of the CAP2 capture against the current one.
//
// Two complete tdc_channel_fold instances share one clock, one coarse counter
// and one hit line:
//   u_old : CAP_MODE 0  (capture_controller + 6-stage snapshot_fold, DUAL_SNAP)
//   u_new : CAP_MODE 2  (CAP2: decision from the sampled launch taps, 2 stages)
// Both delay lines run the behavioural netlist (fold_tdl BEHAV = 1: carry4_dly
// transport delays, return path, node C), so fronts, laps and the fold are real.
// The decoder is fold_decode_z with +define+FOLD_Z, else fold_decode2.
//
// With a clean front both rules pick the same clock edge ("first edge with the
// hit past tap 8"), so for every hit coarse_out, fine_out, valid_out and the
// decoded snapshot raw_out must be identical, each read at its own `ready`.
// Hits: random phase (1 ps steps over the 5 ns clock), random width 40..400 ns.
// Pass line: "TB PASS: CAP2 == current capture on N hits".
//
// Icarus: iverilog -g2005 -DXILINX_SIMULATOR [-DFOLD_Z] -o tbc tb_cap2_channel.v
//         tdc_channel_fold.v fold_tdl.v carry4_dly.v tdc_frontend.v capture_controller.v
//         capture_fold2.v snapshot_fold.v snapshot.v fold_decode_z.v fold_decode2.v
//         bubble_correction.v fold_decode.v coarse_counter.v ; vvp -n tbc
// xsim:   add the same files to sim_1 (XILINX_SIMULATOR is predefined), top = this.
// =============================================================================
module tb_cap2_channel;
`ifdef FOLD_Z
    localparam integer FB = 11;
`else
    localparam integer FB = 10;
`endif
    parameter integer NHITS = 1500;
    localparam integer SW = 176;

    reg clk = 1'b0;
    always #2.5 clk = ~clk;
    reg rst = 1'b1, hit = 1'b0, clr = 1'b0;

    wire [13:0] cnt;
    coarse_counter #(.WIDTH(14)) u_cnt (.clk(clk), .rst(rst), .count(cnt));

    wire [13:0]   co_o, co_n;
    wire [FB-1:0] fi_o, fi_n;
    wire          va_o, va_n, rd_o, rd_n, dn_o, dn_n;
    wire [SW-1:0] raw_o, raw_n;

    tdc_channel_fold #(.FINE_BITS(FB), .CAP_MODE(0)) u_old (
        .clk(clk), .rst(rst), .event_in(hit), .clear_status(clr), .coarse_count(cnt),
        .coarse_out(co_o), .fine_out(fi_o), .valid_out(va_o), .ready(rd_o), .done(dn_o), .raw_out(raw_o));
    tdc_channel_fold #(.FINE_BITS(FB), .CAP_MODE(2)) u_new (
        .clk(clk), .rst(rst), .event_in(hit), .clear_status(clr), .coarse_count(cnt),
        .coarse_out(co_n), .fine_out(fi_n), .valid_out(va_n), .ready(rd_n), .done(dn_n), .raw_out(raw_n));
    defparam u_old.tdl_inst.BEHAV = 1;
    defparam u_new.tdl_inst.BEHAV = 1;

    // results latched at each channel's own ready, as interval_calculator does
    reg [13:0] r_co_o, r_co_n; reg [FB-1:0] r_fi_o, r_fi_n; reg r_va_o, r_va_n;
    reg [SW-1:0] r_raw_o, r_raw_n;
    integer got_o = 0, got_n = 0;
    integer cyc = 0, t_cap_o = 0, t_rdy_o = 0, t_cap_n = 0, t_rdy_n = 0;
    reg dn_o_d = 1'b0, dn_n_d = 1'b0;
    always @(posedge clk) begin
        cyc <= cyc + 1;
        dn_o_d <= dn_o; dn_n_d <= dn_n;
        if (dn_o && !dn_o_d) t_cap_o <= cyc;
        if (dn_n && !dn_n_d) t_cap_n <= cyc;
        if (rd_o) begin r_co_o <= co_o; r_fi_o <= fi_o; r_va_o <= va_o; r_raw_o <= raw_o; got_o <= got_o + 1; t_rdy_o <= cyc; end
        if (rd_n) begin r_co_n <= co_n; r_fi_n <= fi_n; r_va_n <= va_n; r_raw_n <= raw_n; got_n <= got_n + 1; t_rdy_n <= cyc; end
    end

    integer i, k, seed = 11, errs = 0, nval = 0, w, ph, lat_o_sum = 0, lat_n_sum = 0, lat_o_max = 0, lat_n_max = 0;
    integer go, gn, minfi = 4095, maxfi = 0;
    initial begin
        repeat (20) @(posedge clk);
        rst = 1'b0;
        repeat (40) @(posedge clk);
        for (i = 0; i < NHITS; i = i + 1) begin
            go = got_o; gn = got_n;
            @(posedge clk);
            ph = $urandom(seed) % 5000; seed = seed + 1;       // 0..4999 ps after the edge
            #(ph / 1000.0);
            hit = 1'b1;
            w = 40 + ($urandom(seed) % 361); seed = seed + 1;  // 40..400 ns
            #(w);
            hit = 1'b0;
            // both results in (or give up after 4 us)
            k = 0;
            while ((got_o == go || got_n == gn) && k < 800) begin @(posedge clk); k = k + 1; end
            @(posedge clk);
            if (got_o == go || got_n == gn) begin
                errs = errs + 1;
                if (errs <= 10) $display("TB: hit %0d: no result (old %0d new %0d)", i, got_o - go, got_n - gn);
            end else if (r_co_o !== r_co_n || r_fi_o !== r_fi_n || r_va_o !== r_va_n || r_raw_o !== r_raw_n) begin
                errs = errs + 1;
                if (errs <= 10)
                    $display("TB: hit %0d ph %0d ps: old coarse %0d fine %0d valid %0d | new coarse %0d fine %0d valid %0d | raw %s",
                             i, ph, r_co_o, r_fi_o, r_va_o, r_co_n, r_fi_n, r_va_n, (r_raw_o === r_raw_n) ? "same" : "DIFFERS");
            end else begin
                nval = nval + r_va_n;
                if (r_fi_n < minfi) minfi = r_fi_n;
                if (r_fi_n > maxfi) maxfi = r_fi_n;
                lat_o_sum = lat_o_sum + (t_rdy_o - t_cap_o); lat_n_sum = lat_n_sum + (t_rdy_n - t_cap_n);
                if (t_rdy_o - t_cap_o > lat_o_max) lat_o_max = t_rdy_o - t_cap_o;
                if (t_rdy_n - t_cap_n > lat_n_max) lat_n_max = t_rdy_n - t_cap_n;
            end
            // re-arm both (the board does this after the frame), then idle low
            repeat (5) @(posedge clk);
            clr = 1'b1; repeat (4) @(posedge clk); clr = 1'b0;
            repeat (30) @(posedge clk);
        end
        $display("TB: %0d hits, %0d valid, fine %0d..%0d; done->ready clocks: old max %0d, new max %0d",
                 NHITS, nval, minfi, maxfi, lat_o_max, lat_n_max);
        if (errs == 0) $display("TB PASS: CAP2 == current capture on %0d hits", NHITS);
        else           $display("TB FAIL: %0d hits differ or missing", errs);
        $finish;
    end
endmodule
