`timescale 1ns/1ps
// =============================================================================
// tb_fold_tdl_pulse -- folding step 3a/3c: checks the fold_tdl LEVEL LOGIC with
// a delayed behavioural netlist (fold_tdl BEHAV=1 -> carry4_dly + behavioural
// LUTs built from the SAME INIT constants as the real u_ret/u_c).
//
// What it proves: presets (DI, S, CYINIT), the u_ret INIT, the static state,
// that every lap re-launches a NEGATIVE pulse (TWO_EDGE) / alternates
// (TWO_EDGE=0), that loop_en=0 stops it, and that hit-fall restores the static
// state. What it does NOT prove: real delays (the BEH_* numbers are guesses
// from the step-2 LUTs) -- the DUMP build measures those.
//
// DUTs (same stimulus):
//   u_w  TWO_EDGE, return slower when D rises  -> pulse should WIDEN per lap
//   u_n  TWO_EDGE, return slower when D falls  -> pulse should NARROW per lap
//   u_s  TWO_EDGE, hit reaches C 0.4 ns late   -> narrower pulse, still valid
//   u_k  TWO_EDGE, hit reaches C 0.8 ns late   -> EXPECTED: no pulse at all
//        (C switches after the front passed it). Documents the skew hazard.
//   u_1  TWO_EDGE = 0 (step-2 netlist)         -> alternating single edge
//   u_t  step 5: SELF-TIMED C at 92 from tap 4, d_C 0.60 ns -> pulse, w0 ~53 taps
//   u_x  step 5: self-timed, d_C 1.60 ns (> 88 taps)        -> EXPECTED: no pulse
//
// Pass line: "TB PASS: fold_tdl level logic". Runs to $finish by itself.
// xsim: set top tb_fold_tdl_pulse, launch_simulation, read the log, close_sim.
// =============================================================================
module tb_fold_tdl_pulse;
    localparam integer NC = 88, NT = 352, TB = 32, K = 64, TD = 96, CT = 36;
    localparam integer CT5 = 92, CS5 = 4;     // step 5 self-timed C

    reg hit = 1'b0, len = 1'b0, rec = 1'b0;
    wire [NT-1:0] t_w, t_n, t_s, t_k, t_1, t_t, t_x;

    fold_tdl #(.NUM_CARRY4(NC), .K(K), .TWO_EDGE(1), .C_TAP(CT), .BEHAV(1),
               .BEH_RET_R(1.05), .BEH_RET_F(0.95)) u_w (.trigger(hit), .loop_en(len), .taps(t_w));
    fold_tdl #(.NUM_CARRY4(NC), .K(K), .TWO_EDGE(1), .C_TAP(CT), .BEHAV(1),
               .BEH_RET_R(0.95), .BEH_RET_F(1.05)) u_n (.trigger(hit), .loop_en(len), .taps(t_n));
    fold_tdl #(.NUM_CARRY4(NC), .K(K), .TWO_EDGE(1), .C_TAP(CT), .BEHAV(1),
               .BEH_HIT_C(0.40))                    u_s (.trigger(hit), .loop_en(len), .taps(t_s));
    fold_tdl #(.NUM_CARRY4(NC), .K(K), .TWO_EDGE(1), .C_TAP(CT), .BEHAV(1),
               .BEH_HIT_C(0.80))                    u_k (.trigger(hit), .loop_en(len), .taps(t_k));
    fold_tdl #(.NUM_CARRY4(NC), .K(K), .TWO_EDGE(0), .C_TAP(CT), .BEHAV(1))
                                                    u_1 (.trigger(hit), .loop_en(len), .taps(t_1));
    fold_tdl #(.NUM_CARRY4(NC), .K(K), .TWO_EDGE(1), .C_TAP(CT5), .C_SRC(CS5), .BEHAV(1),
               .BEH_SRC_C(0.60))                    u_t (.trigger(hit), .loop_en(len), .taps(t_t));
    fold_tdl #(.NUM_CARRY4(NC), .K(K), .TWO_EDGE(1), .C_TAP(CT5), .C_SRC(CS5), .BEHAV(1),
               .BEH_SRC_C(1.60))                    u_x (.trigger(hit), .loop_en(len), .taps(t_x));

    fold_mon #(.TWO_EDGE(1), .TB(TB), .TD(TD), .CT(CT), .NT(NT)) m_w (.taps(t_w), .rec(rec));
    fold_mon #(.TWO_EDGE(1), .TB(TB), .TD(TD), .CT(CT), .NT(NT)) m_n (.taps(t_n), .rec(rec));
    fold_mon #(.TWO_EDGE(1), .TB(TB), .TD(TD), .CT(CT), .NT(NT)) m_s (.taps(t_s), .rec(rec));
    fold_mon #(.TWO_EDGE(1), .TB(TB), .TD(TD), .CT(CT), .NT(NT)) m_k (.taps(t_k), .rec(rec));
    fold_mon #(.TWO_EDGE(0), .TB(TB), .TD(TD), .CT(CT), .NT(NT)) m_1 (.taps(t_1), .rec(rec));
    fold_mon #(.TWO_EDGE(1), .TB(TB), .TD(TD), .CT(CT5), .NT(NT)) m_t (.taps(t_t), .rec(rec));
    fold_mon #(.TWO_EDGE(1), .TB(TB), .TD(TD), .CT(CT5), .NT(NT)) m_x (.taps(t_x), .rec(rec));

    integer errors = 0;
    integer t_hit;

    task clear_all; begin m_w.clear; m_n.clear; m_s.clear; m_k.clear; m_1.clear; m_t.clear; m_x.clear; end endtask

    task static_all(input [8*24-1:0] when); begin
        errors = errors + m_w.static_check("u_w", when) + m_n.static_check("u_n", when)
                        + m_s.static_check("u_s", when) + m_k.static_check("u_k", when)
                        + m_1.static_check("u_1", when)
                        + m_t.static_check("u_t", when) + m_x.static_check("u_x", when);
    end endtask

    // record a quiet window: no transition anywhere at B or D
    task quiet_all(input [8*24-1:0] when); begin
        clear_all; rec = 1'b1; #30; rec = 1'b0;
        errors = errors + m_w.quiet_check("u_w", when) + m_n.quiet_check("u_n", when)
                        + m_s.quiet_check("u_s", when) + m_k.quiet_check("u_k", when)
                        + m_1.quiet_check("u_1", when)
                        + m_t.quiet_check("u_t", when) + m_x.quiet_check("u_x", when);
    end endtask

    initial begin
        $display("TB: fold_tdl level logic, B=%0d C=%0d D=%0d (self-timed: C=%0d from tap %0d)", TB, CT, TD, CT5, CS5);
        #20 len = 1'b1;                       // armed, line low: loop closed
        #50;
        static_all("static, loop closed");
        quiet_all ("static, loop closed");

        // ---- measurement: hit, record 6 ns, then open the loop (= capture)
        clear_all; rec = 1'b1;
        t_hit = $realtime * 1000.0;
        hit = 1'b1;
        #6 rec = 1'b0;
        len = 1'b0;
        $display("---- closed loop, 6 ns after the hit (times in ps from the hit)");
        errors = errors + m_w.lap_check("u_w (widen)",  t_hit, 1, 1);
        errors = errors + m_n.lap_check("u_n (narrow)", t_hit, 1, -1);
        errors = errors + m_s.lap_check("u_s (skew .4)", t_hit, 1, 0);
        errors = errors + m_k.lap_check("u_k (skew .8)", t_hit, 0, 0);   // expect NO pulse
        errors = errors + m_1.lap_check("u_1 (1 edge)", t_hit, 1, 0);
        errors = errors + m_t.lap_check("u_t (self .6)", t_hit, 1, 0);
        errors = errors + m_x.lap_check("u_x (self 1.6)", t_hit, 0, 0); // expect NO pulse

        // ---- hit falls with the loop open: back to static
        #30 hit = 1'b0;
        #40;
        static_all("after hit fall, open");
        quiet_all ("after hit fall, open");

        // ---- loop OPEN at the hit: one pass, no relaunch
        clear_all; rec = 1'b1;
        t_hit = $realtime * 1000.0;
        hit = 1'b1;
        #6 rec = 1'b0;
        $display("---- open loop (loop_en = 0), 6 ns after the hit");
        errors = errors + m_w.open_check("u_w") + m_n.open_check("u_n") + m_s.open_check("u_s")
                        + m_1.open_check("u_1") + m_t.open_check("u_t");
        #30 hit = 1'b0;
        #40 len = 1'b1;
        #30;
        static_all("re-armed after open hit");
        quiet_all ("re-armed after open hit");

        if (errors == 0) $display("TB PASS: fold_tdl level logic");
        else             $display("TB FAIL: %0d errors", errors);
        $finish;
    end
endmodule

// -----------------------------------------------------------------------------
// fold_mon -- records transitions at B and D (ps), launch-section toggles, and
// checks the static pattern.
// -----------------------------------------------------------------------------
module fold_mon #(
    parameter integer TWO_EDGE = 1,
    parameter integer TB = 32, TD = 96, CT = 36, NT = 352
)(
    input wire [NT-1:0] taps,
    input wire          rec
);
    localparam integer MAXE = 64;
    localparam real    TAU  = 17.2;           // ps per tap, for printing only
    integer bt [0:MAXE-1];  reg bv [0:MAXE-1];  integer nb = 0;
    integer dt [0:MAXE-1];  reg dv [0:MAXE-1];  integer nd = 0;
    integer nl = 0;
    reg [TB-1:0] lprev = {TB{1'b0}};
    integer k;

    always @(taps[TB]) if (rec && nb < MAXE) begin bt[nb] = $realtime * 1000.0; bv[nb] = taps[TB]; nb = nb + 1; end
    always @(taps[TD]) if (rec && nd < MAXE) begin dt[nd] = $realtime * 1000.0; dv[nd] = taps[TD]; nd = nd + 1; end
    always @(taps[TB-1:0]) begin
        if (rec) for (k = 0; k < TB; k = k + 1) nl = nl + (taps[k] ^ lprev[k]);
        lprev = taps[TB-1:0];
    end

    task clear; begin nb = 0; nd = 0; nl = 0; end endtask

    // static: TWO_EDGE -> taps[0..CT-1] = 0, taps[CT..] = 1; single edge -> all 0
    function integer static_check(input [8*8-1:0] nm, input [8*24-1:0] when);
        integer i, bad;
        begin
            bad = 0;
            for (i = 0; i < NT; i = i + 1)
                if (taps[i] !== ((TWO_EDGE != 0 && i >= CT) ? 1'b1 : 1'b0)) bad = bad + 1;
            if (bad != 0) $display("  FAIL %0s static (%0s): %0d taps wrong", nm, when, bad);
            static_check = (bad != 0);
        end
    endfunction

    function integer quiet_check(input [8*8-1:0] nm, input [8*24-1:0] when);
        begin
            if (nb != 0 || nd != 0 || nl != 0)
                $display("  FAIL %0s not quiet (%0s): B %0d, D %0d, launch %0d transitions", nm, when, nb, nd, nl);
            quiet_check = (nb != 0 || nd != 0 || nl != 0);
        end
    endfunction

    // closed-loop measurement.
    //   expect_pulse = 0 : only for the skew-kill DUT: D must stay quiet.
    //   trend        : +1 widths must grow, -1 shrink, 0 don't care
    function integer lap_check(input [8*14-1:0] nm, input integer t0, input integer expect_pulse,
                               input integer trend);
        integer i, bad, w, wprev;
        begin
            bad = 0;
            if (nl != TB) begin bad = bad + 1; $display("  FAIL %0s launch: %0d toggles, want %0d (each tap once)", nm, nl, TB); end
            if (expect_pulse == 0) begin
                if (nd != 0) begin bad = bad + 1; $display("  FAIL %0s: expected NO pulse, D toggled %0d times", nm, nd); end
                else $display("  %0s: no pulse at D, as expected (C switched after the front passed)", nm);
            end else if (TWO_EDGE != 0) begin
                // B: rise (front) then fall/rise pairs. D: fall/rise pairs from 1.
                for (i = 0; i < nb; i = i + 1) if (bv[i] !== ((i % 2 == 0) ? 1'b1 : 1'b0)) bad = bad + 1;
                for (i = 0; i < nd; i = i + 1) if (dv[i] !== ((i % 2 == 0) ? 1'b0 : 1'b1)) bad = bad + 1;
                if (bad != 0) $display("  FAIL %0s: edge polarity order wrong at B or D", nm);
                if (nd < 4)   begin bad = bad + 1; $display("  FAIL %0s: only %0d edges at D (want >= 2 pulses)", nm, nd); end
                $write("  %0s pulses at D [fall, rise, width ps/taps]:", nm);
                wprev = -1;
                for (i = 0; i + 1 < nd; i = i + 2) begin
                    w = dt[i+1] - dt[i];
                    $write(" [%0d, %0d, %0d/%0.1f]", dt[i] - t0, dt[i+1] - t0, w, w / TAU);
                    if (w < 3 * TAU) begin bad = bad + 1; $write(" <-TOO NARROW"); end
                    if (wprev >= 0 && trend > 0 && w <= wprev) begin bad = bad + 1; $write(" <-NOT WIDER"); end
                    if (wprev >= 0 && trend < 0 && w >= wprev) begin bad = bad + 1; $write(" <-NOT NARROWER"); end
                    wprev = w;
                end
                $display("");
                if (nd >= 3) $display("      lap (fall->fall at D) %0d ps", dt[2] - dt[0]);
                if (nd >= 4) $display("      lap (rise->rise at D) %0d ps", dt[3] - dt[1]);
            end else begin
                // single edge: B rise, fall, rise ...; D rise, fall, rise ...
                for (i = 0; i < nb; i = i + 1) if (bv[i] !== ((i % 2 == 0) ? 1'b1 : 1'b0)) bad = bad + 1;
                for (i = 0; i < nd; i = i + 1) if (dv[i] !== ((i % 2 == 0) ? 1'b1 : 1'b0)) bad = bad + 1;
                if (bad != 0) $display("  FAIL %0s: single-edge polarity order wrong", nm);
                if (nd < 2)   begin bad = bad + 1; $display("  FAIL %0s: only %0d edges at D", nm, nd); end
                $write("  %0s edges at D (ps):", nm);
                for (i = 0; i < nd; i = i + 1) $write(" %0s%0d", dv[i] ? "+" : "-", dt[i] - t0);
                $display("");
            end
            lap_check = bad;
        end
    endfunction

    // open loop: one pass. TWO_EDGE: B rises once, D one pulse. Single: one rise each.
    function integer open_check(input [8*8-1:0] nm);
        integer bad;
        begin
            bad = 0;
            if (nb != 1 || bv[0] !== 1'b1) bad = bad + 1;
            if (TWO_EDGE != 0) begin
                if (nd != 2 || dv[0] !== 1'b0 || dv[1] !== 1'b1) bad = bad + 1;
            end else begin
                if (nd != 1 || dv[0] !== 1'b1) bad = bad + 1;
            end
            if (bad != 0) $display("  FAIL %0s open loop: B %0d, D %0d transitions", nm, nb, nd);
            else          $display("  %0s open loop: one pass, no relaunch", nm);
            open_check = bad;
        end
    endfunction
endmodule
