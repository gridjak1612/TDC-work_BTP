`timescale 1ns/1ps
// =============================================================================
// tb_dt_board -- board-level check of the Step 4 dead-time build (DT_MODE 1),
// decoding the REAL serial stream on uart_txd.
//
//   Board: EVENT_SRC 4, FOLD + FOLD_Z + CAP2, LOOP_MODE 2, COARSE_MODE 1,
//          DT_MODE 1, DT_NPULSE 4. Both chains run the behavioural delay line
//          (fold_tdl BEHAV 1). dt_pulse_gen's sim ring: T = 6 + sel ns, so the
//          16 period settings cover 6 .. 21 ns (high = low = T/2).
//   Part 1, sw_src = 00 (DT generator): every DT frame must have header 0xA8 and
//          a good CRC; tied chains with identical behavioural lines must give
//          fine_a == fine_b for every hit; for T >= 11 ns (high and low >= 5.5 ns)
//          every burst must give 4 captures per channel; captures inside a burst
//          must be T apart (coarse x 5 ns - fine x LSB, checked by dt_analyse.py
//          on the bytes this TB writes to dt_sim_bytes.bin).
//   Part 2, sw_src = 01 (RO7): normal v4 frames (0xA7, good CRC, cfg 41) still
//          come out of the same bitstream, i.e. DT_MODE leaves the precision path
//          working.
//   Part 3, RO7 -> DT WITHOUT btn_clear: auto re-arm off, one more RO7 capture leaves
//          both channels disarmed (as after a normal RO7/DPS run), then sw_src = 00.
//          DT frames from BOTH chains must come out within the window (c6745ae:
//          none until btn_clear; the self re-arm must set `armed`). If none come,
//          btn_clear is pressed once to show the old workaround.
// Pass line: "TB PASS: dt_board". The byte file is the input of the host check:
//   python dt_read.py --from-bytes dt_sim_bytes.bin --out dt_sim.csv
//   python dt_analyse.py dt_sim.csv --tclk 5.0 --expect-period-sim 6,1
// Icarus: see run_tb_dt_board.sh (uses sim_clk_wiz_0_icarus.v, Icarus only).
// =============================================================================
module tb_dt_board;
    localparam integer CPB = 4;                  // sim baud divider (hardware: 100)
    localparam real    BIT = CPB * 5.0;
    parameter integer  NB  = 3;                  // bursts per period setting

    reg clk100 = 1'b0;
    always #5 clk100 = ~clk100;
    reg rst = 1'b1, btn_a = 1'b0, btn_b = 1'b0, btn_clear = 1'b0, ev_a = 1'b0, ev_b = 1'b0, sw_ar = 1'b1;
    reg [1:0] sw_src = 2'b00;
    wire [15:0] led;
    wire txd;

    tdc_dual_board #(
        .CLKS_PER_BIT(CPB), .EVENT_SRC(4), .SYNC_TAP(30), .DUAL_SNAP(1), .DUMP(0),
        .SAMPLES_PER_STEP(4), .SETTLE_CYCLES(20),
        .LOOP_MODE(2), .COARSE_MODE(1), .DT_MODE(1), .DT_NPULSE(4),
        .DT_BURSTS_PER_SET(NB), .DT_GAP(300), .DT_CAPWAIT(100)
    ) uut (
        .clk100(clk100), .rst(rst), .btn_a(btn_a), .btn_b(btn_b), .btn_clear(btn_clear),
        .ev_a_ext(ev_a), .ev_b_ext(ev_b), .sw_autorearm(sw_ar), .sw_src(sw_src),
        .led(led), .uart_txd(txd));
    defparam uut.core.chan_a.tdl_inst.BEHAV = 1;
    defparam uut.core.chan_b.tdl_inst.BEHAV = 1;
    defparam uut.g_dtgen.dt_gen.SIM_T0 = 6.0;
    defparam uut.g_dtgen.dt_gen.SIM_DT = 1.0;

    // ---------------------------------------------------------------- UART RX
    integer fbin;
    reg [7:0] rxb;
    integer nbytes = 0, i;
    reg [7:0] fr [0:15];
    integer flen = 0;
    always begin
        @(negedge txd);
        #(BIT * 1.5);
        for (i = 0; i < 8; i = i + 1) begin rxb[i] = txd; #(BIT); end
        // stop bit
        $fwrite(fbin, "%c", rxb);
        nbytes = nbytes + 1;
        -> got_byte;
    end
    event got_byte;

    function [7:0] crc8;
        input integer n;
        integer k, b;
        reg [7:0] c;
        begin
            c = 8'h00;
            for (k = 0; k < n; k = k + 1)
                for (b = 7; b >= 0; b = b - 1)
                    c = {c[6:0], 1'b0} ^ ((c[7] ^ fr[k][b]) ? 8'h07 : 8'h00);
            crc8 = c;
        end
    endfunction

    // frame assembler (both formats): 0xA8 -> 8 bytes, 0xA7 -> 10 bytes
    integer want = 0, nfr_dt = 0, nfr_v4 = 0, bad_crc = 0, bad_hdr = 0, cfg41 = 0, other_cfg = 0;
    reg [47:0] p;
    // per-burst bookkeeping (DT)
    integer cur_burst = -1, cur_sel = 0, na = 0, nb_ = 0, mism = 0, full_bad = 0, short_ok = 0;
    integer fa [0:7]; integer fbv [0:7];
    integer bursts_seen = 0, sel_seen = 0;
    reg cnt3 = 1'b0;                                      // Part 3 window: count A/B DT frames
    integer a3 = 0, b3 = 0;
    reg [15:0] sel_mask = 16'h0000;

    task close_burst;
        integer k;
        begin
            if (cur_burst >= 0) begin
                bursts_seen = bursts_seen + 1;
                for (k = 0; k < 8; k = k + 1) if (k < na && k < nb_ && fa[k] != fbv[k]) mism = mism + 1;
                if (na != nb_) mism = mism + 1;
                // T = 6 + sel ns: sel >= 5 -> T >= 11 ns (high, low >= 5.5 ns): all 4 must be captured
                if (cur_sel >= 5 && (na != 4 || nb_ != 4)) begin
                    full_bad = full_bad + 1;
                    if (full_bad <= 5) $display("TB: burst %0d sel %0d (T %0d ns): %0d A / %0d B captures, want 4", cur_burst, cur_sel, 6 + cur_sel, na, nb_);
                end
                if (cur_sel < 4 && na < 4) short_ok = short_ok + 1;
            end
        end
    endtask

    always @(got_byte) begin
        if (flen == 0) begin
            if (rxb == 8'hA8) begin want = 8; fr[0] = rxb; flen = 1; end
            else if (rxb == 8'hA7) begin want = 10; fr[0] = rxb; flen = 1; end
            else bad_hdr = bad_hdr + 1;
        end else begin
            fr[flen] = rxb; flen = flen + 1;
            if (flen == want) begin
                flen = 0;
                if (crc8(want - 1) != fr[want - 1]) bad_crc = bad_crc + 1;
                else if (want == 8) begin
                    nfr_dt = nfr_dt + 1;
                    p = {fr[1], fr[2], fr[3], fr[4], fr[5], fr[6]};
                    if (p[20:13] != cur_burst) begin
                        close_burst;
                        cur_burst = p[20:13]; cur_sel = p[9:6]; na = 0; nb_ = 0;
                        sel_mask[p[9:6]] = 1'b1;
                    end
                    if (p[47] == 1'b0) begin if (na < 8) fa[na] = p[45:35]; na = na + 1; if (cnt3) a3 = a3 + 1; end
                    else               begin if (nb_ < 8) fbv[nb_] = p[45:35]; nb_ = nb_ + 1; if (cnt3) b3 = b3 + 1; end
                end else begin
                    nfr_v4 = nfr_v4 + 1;
                    if ((fr[8] & 8'h3F) == 8'd41) cfg41 = cfg41 + 1; else other_cfg = other_cfg + 1;
                end
            end
        end
    end

    integer k2, k3, t3, dis_a, dis_b, nfr3 = 0, nfr3_clr = 0, mism3, full3;

    initial begin
        fbin = $fopen("dt_sim_bytes.bin", "wb");
        #500 rst = 1'b0;
        // Part 1: DT generator; run until every one of the 16 settings has been seen
        wait (sel_mask == 16'hFFFF);
        wait (uut.g_dtm.dt_meas.sel == 4'd1);       // one full lap completed
        // switch only while the DT path is idle (between bursts), as a user would
        wait (uut.g_dtm.dt_meas.st == 2'd0 && !uut.g_dtm.dt_meas.sending && flen == 0);
        close_burst; cur_burst = -1;
        $display("TB: DT part: %0d bytes, %0d DT frames, %0d bursts, bad CRC %0d, bad header %0d",
                 nbytes, nfr_dt, bursts_seen, bad_crc, bad_hdr);
        $display("TB: DT part: A/B fine or count mismatches %0d; bursts with T >= 11 ns not fully captured %0d; bursts with T <= 9 ns missing hits %0d",
                 mism, full_bad, short_ok);
        // Part 2: RO7 through the same bitstream (normal frames)
        $fflush(fbin);
        sw_src = 2'b01;
        k2 = nfr_v4;
        wait (nfr_v4 >= k2 + 3);
        $display("TB: RO7 part: %0d normal v4 frames, cfg 41: %0d, other cfg %0d, bad CRC %0d", nfr_v4, cfg41, other_cfg, bad_crc);
        // Part 3: back to DT without btn_clear, from the disarmed state an RO7 run leaves
        sw_ar = 1'b0;
        k2 = nfr_v4;
        wait (nfr_v4 >= k2 + 1);                          // the capture taken after auto re-arm went off
        t3 = $time;
        while (!(uut.uart_busy == 1'b0 && uut.nleft == 4'd0 && flen == 0) && ($time - t3) < 100000) @(posedge clk100);
        repeat (2000) @(posedge clk100);                  // 20 us: nothing re-arms the channels any more
        dis_a = (uut.core.chan_a.g_cap2.cap_ctrl_inst.armed == 1'b0);
        dis_b = (uut.core.chan_b.g_cap2.cap_ctrl_inst.armed == 1'b0);
        $display("TB: part 3 start: chan_a armed %0d, chan_b armed %0d (want 0 0: the disarmed state)",
                 !dis_a, !dis_b);
        cur_burst = -1;
        k3 = nfr_dt; mism3 = mism; full3 = full_bad; a3 = 0; b3 = 0;
        cnt3 = 1'b1;
        sw_src = 2'b00;
        #300000;                                          // 300 us window
        // end the window between bursts (DT path idle), as in Part 1, so no burst is cut
        wait (uut.g_dtm.dt_meas.st == 2'd0 && !uut.g_dtm.dt_meas.sending && flen == 0);
        cnt3 = 1'b0;
        close_burst; cur_burst = -1;
        nfr3 = nfr_dt - k3;
        $display("TB: part 3 (no btn_clear): %0d DT frames (A %0d, B %0d) in 300 us, mismatches %0d, bursts with T >= 11 ns not fully captured %0d",
                 nfr3, a3, b3, mism - mism3, full_bad - full3);
        if (nfr3 == 0) begin
            btn_clear = 1'b1; #200; btn_clear = 1'b0;
            k3 = nfr_dt;
            #300000;
            nfr3_clr = nfr_dt - k3;
            $display("TB: part 3 after one btn_clear press: %0d DT frames in 300 us (the old workaround)", nfr3_clr);
        end
        cnt3 = 1'b0;
        $fclose(fbin);
        if (bad_crc == 0 && bad_hdr == 0 && mism == 0 && full_bad == 0 && nfr_dt > 0 && bursts_seen >= 16 * NB - 1
            && cfg41 >= 3 && other_cfg == 0 && dis_a && dis_b && a3 >= 8 && b3 >= 8 && a3 == b3)
            $display("TB PASS: dt_board");
        else
            $display("TB FAIL: dt_board");
        $finish;
    end

    initial begin
        #40000000;
        $display("TB FAIL: dt_board timeout (bytes %0d, DT frames %0d, sel_mask %h)", nbytes, nfr_dt, sel_mask);
        $finish;
    end
endmodule
