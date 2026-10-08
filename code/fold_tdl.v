`timescale 1ns/1ps
// =============================================================================
// fold_tdl -- FOLDING tap delay line.
//   TWO_EDGE = 0 : folding step 2 (single edge, alternating polarity). Exact
//                  step-2 netlist: u_ret INIT 4'b0111, no node C.
//   TWO_EDGE = 1 : folding step 3 (two-edge launch, Zhou et al. Fig. 5).
//
// Nodes (tap index = CO bit of the chain):
//   A  tap 0     CARRY4 #0, CYINIT = hit, S = 1, DI = 0  ->  CO0 = hit
//                (already the paper's node A: I0 = 0, I1 = 1, S = hit)
//   B  tap TB    S0 from u_ret, DI = 0                    (fold start)
//   C  tap C_TAP S from u_c (= hit), DI = 1               (TWO_EDGE only, B < C < D)
//   D  tap TD    return point, TD = TB + K
//
//   u_ret : S_B = loop_en ? (TWO_EDGE ? D : ~D) : 1
//   u_c   : S_C = hit             (C_SRC = -1, step 4)
//           S_C = co[C_SRC]       (C_SRC >= 0, step 5 SELF-TIMED C)
//
// STEP 5, self-timed C: u_c is driven by a launch-section tap (C_SRC < TB),
// so C fires a fixed delay d_C after the front passes C_SRC, independent of
// how the hit net is routed. Lap-0 pulse width w0 = (C_TAP - C_SRC) - d_C/tau.
// w0 must stay >= ~35 taps (fold_model3 --w0 sweep), so d_C <= ~0.9 ns with
// C_SRC 4 / C_TAP 92. d_C is an UNTIMED route: route_c.tcl (post-route hook)
// routes it in delay mode and check_placement_fold.tcl reports it.
// Before C fires, the static 0->1 boundary at C reads as a falling edge at C.
// C_SRC must be in the launch section: a fold tap would carry the pulses.
//
// TWO_EDGE level table (MUXCY: CO = S ? CI : DI):
//   hit = 0 : A..B = 0;  C outputs DI = 1, so C..end = 1;  D = 1 -> S_B = 1 ->
//             B passes A's 0 -> B..C = 0.  The only self-consistent state
//             (assume D = 0: C..end is still 1, so D = 1). No oscillation.
//   hit = 1 : C passes CI = 0          -> FALLING edge launched at C   (edge 1)
//             A's 1 travels A -> B -> C -> RISING edge at C, t_AC later (edge 2)
//             edge 1 at D: S_B = 0 -> B = DI = 0 while CI = 1 -> FALLING relaunch
//             edge 2 at D: S_B = 1 -> B = CI = 1             -> RISING relaunch
//   => one NEGATIVE pulse per lap, fixed polarity. The rising (trailing) edge
//      is the step-2 front: it leaves A at the hit and enters the fold at B.
//   loop_en = 0 : S_B = 1, no relaunch; one pulse passes and the fold fills.
//   hit falls   : C returns to DI = 1, A to 0: circulating pulses die at C
//                 within a lap and the hit = 0 state above is restored.
//
// SIMULATION (XILINX_SIMULATOR):
//   BEHAV = 0 : plain zero-delay step, no loop (as before; xsim's CARRY4 has
//               zero delay and the loop would hang). Control/framing TBs.
//   BEHAV = 1 : the same netlist built from carry4_dly (transport delays) and
//               behavioural LUTs using the SAME INIT constants, plus modelled
//               route delays (BEH_*). Only tb_fold_tdl_pulse sets it.
// Synthesis always builds the real primitives; BEHAV/BEH_* are ignored.
// =============================================================================
(* KEEP_HIERARCHY = "TRUE" *)
module fold_tdl #(
    parameter integer NUM_CARRY4 = 88,
    parameter integer B_C4       = 8,     // B = CO[0] of this CARRY4 = tap 32
    parameter integer K          = 64,    // taps B -> D
    parameter integer TWO_EDGE   = 1,
    parameter integer C_TAP      = 36,    // node C (TWO_EDGE), any CO bit, B < C < D
    parameter integer C_SRC      = -1,    // -1: u_c = hit; else u_c = co[C_SRC], 0 <= C_SRC < TB
    // ---- simulation only (BEHAV = 1) ----
    parameter integer BEHAV      = 0,
    parameter real    BEH_TR     = 0.0174, // ns per MUXCY, rising  (measured 17.4-17.6 ps)
    parameter real    BEH_TF     = 0.0168, // ns per MUXCY, falling (measured 16.8-17.2 ps)
    parameter real    BEH_RET_R  = 0.95,   // D -> S_B route + LUT, D rising
    parameter real    BEH_RET_F  = 0.95,   // D -> S_B route + LUT, D falling
    parameter real    BEH_HIT_A  = 0.0,    // hit -> CYINIT
    parameter real    BEH_HIT_C  = 0.10,   // hit -> u_c -> S_C            (C_SRC = -1)
    parameter real    BEH_SRC_C  = 0.60    // co[C_SRC] -> u_c -> S_C      (C_SRC >= 0)
)(
    input  wire                     trigger,   // async hit
    input  wire                     loop_en,   // 1 = fold closed
    output wire [(4*NUM_CARRY4)-1:0] taps
);
    localparam integer NT = 4 * NUM_CARRY4;
    localparam integer TB = 4 * B_C4;         // tap index of B
    localparam integer TD = TB + K;           // tap index of D
    // LUT2 INIT, address {I1, I0} = {loop_en, D}
    //   step 2 (invert):  00->1 01->1 10->1 11->0 = 4'b0111
    //   step 3 (follow):  00->1 01->1 10->0 11->1 = 4'b1011
    localparam [3:0] RET_INIT = (TWO_EDGE != 0) ? 4'b1011 : 4'b0111;

    (* KEEP = "TRUE" *) wire launch_trigger = trigger;

    (* KEEP = "TRUE", ALLOW_COMBINATORIAL_LOOPS = "TRUE" *) wire [NT-1:0] co;
    (* KEEP = "TRUE", ALLOW_COMBINATORIAL_LOOPS = "TRUE" *) wire          s0;
    (* KEEP = "TRUE" *)                                     wire          s_c;
    wire [NT-1:0] unused_o;
    wire [NT:0]   cc = {co, 1'b0};            // cc[4n] = carry into CARRY4 #n

    // Per-tap S and DI, shared by the real and the behavioural netlist.
    wire [NT-1:0] s_vec, di_vec;
    genvar t;
    generate
        for (t = 0; t < NT; t = t + 1) begin : g_sd
            if (t == TB) begin : g_b
                assign s_vec[t] = s0;   assign di_vec[t] = 1'b0;
            end else if (TWO_EDGE != 0 && t == C_TAP) begin : g_c
                assign s_vec[t] = s_c;  assign di_vec[t] = 1'b1;
            end else begin : g_p
                assign s_vec[t] = 1'b1; assign di_vec[t] = 1'b0;
            end
        end
    endgenerate

    genvar n;
`ifdef XILINX_SIMULATOR
    generate if (BEHAV == 0) begin : g_step
        assign taps = {NT{launch_trigger}};
    end else begin : g_beh
        reg hit_a = 1'b0, hit_c = 1'b0, d_ret = 1'b1;
        always @(launch_trigger) hit_a <= #(BEH_HIT_A) launch_trigger;
        if (C_SRC < 0) begin : g_bc_hit
            always @(launch_trigger) hit_c <= #(BEH_HIT_C) launch_trigger;
        end else begin : g_bc_src
            always @(co[C_SRC]) hit_c <= #(BEH_SRC_C) co[C_SRC];
        end
        always @(co[TD]) d_ret <= #(co[TD] ? BEH_RET_R : BEH_RET_F) co[TD];
        assign s0  = RET_INIT[{loop_en, d_ret}];
        assign s_c = (TWO_EDGE != 0) ? hit_c : 1'b1;
        for (n = 0; n < NUM_CARRY4; n = n + 1) begin : g_c4
            carry4_dly #(.TR(BEH_TR), .TF(BEH_TF)) u_c4 (
                .CO     (co[4*n+3 : 4*n]),
                .O      (unused_o[4*n+3 : 4*n]),
                .CI     ((n == 0) ? 1'b0 : cc[4*n]),
                .CYINIT ((n == 0) ? hit_a : 1'b0),
                .DI     (di_vec[4*n+3 : 4*n]),
                .S      (s_vec[4*n+3 : 4*n])
            );
        end
        assign taps = co;
    end endgenerate
`else
    (* DONT_TOUCH = "TRUE" *)
    LUT2 #(.INIT(RET_INIT)) u_ret (.O(s0), .I0(co[TD]), .I1(loop_en));

    // Node C select = hit (C_SRC = -1) or launch tap C_SRC (self-timed).
    // Top-level instance so its path is tdl_inst/u_c (locked by gen_fold_loc.py).
    // With TWO_EDGE = 0, s_c is not used by s_vec.
    wire c_src_net = (C_SRC < 0) ? launch_trigger : co[(C_SRC < 0) ? 0 : C_SRC];
    (* DONT_TOUCH = "TRUE" *)
    LUT1 #(.INIT(2'b10)) u_c (.O(s_c), .I0(c_src_net));

    generate
        for (n = 0; n < NUM_CARRY4; n = n + 1) begin : g_c4
            (* DONT_TOUCH = "TRUE" *)
            CARRY4 u_c4 (
                .CO     (co[4*n+3 : 4*n]),
                .O      (unused_o[4*n+3 : 4*n]),
                .CI     ((n == 0) ? 1'b0 : cc[4*n]),
                .CYINIT ((n == 0) ? launch_trigger : 1'b0),
                .DI     (di_vec[4*n+3 : 4*n]),
                .S      (s_vec[4*n+3 : 4*n])
            );
        end
    endgenerate
    assign taps = co;
`endif

    generate if ((K % 4) != 0 || B_C4 < 1 || (TD + 4) > NT ||
                 (TWO_EDGE != 0 && (C_TAP <= TB || C_TAP >= TD)) ||
                 (TWO_EDGE != 0 && C_SRC >= TB)) begin : g_bad
        FOLD_TDL_BAD_GEOMETRY u_err ();
    end endgenerate
endmodule
