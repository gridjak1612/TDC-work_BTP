`timescale 1ns/1ps
// =============================================================================
// te_tdl -- step 6b: NON-FOLDED two-edge tap delay line (control for folding).
//   Plain CARRY4 chain, no return path. Node C exactly as in fold_tdl
//   (TWO_EDGE, C_SRC = -1): S from u_c (= hit), DI = 1.
//
//   tap 0      CARRY4 #0, CYINIT = hit, S = 1, DI = 0
//   tap C_TAP  S = u_c (hit), DI = 1
//   others     S = 1, DI = 0
//
//   hit = 0 : taps 0..C-1 = 0, taps C.. = 1 (C outputs DI = 1)
//   hit = 1 : C passes CI = 0 -> FALLING edge launched at C (leading edge)
//             front from tap 0  -> RISING edge (trailing edge), reaches C
//             t_AC later: one negative pulse, width = t_AC - (hit->C skew)
//   hit falls: C returns to DI = 1, tap 0 to 0 -> static state restored.
//
// SIMULATION (XILINX_SIMULATOR): zero-delay step (taps = hit), as fold_tdl
// with BEHAV = 0. The level logic is the fold_tdl TWO_EDGE logic with the
// loop open, which tb_fold_tdl_pulse checks.
// =============================================================================
(* KEEP_HIERARCHY = "TRUE" *)
module te_tdl #(
    parameter integer NUM_CARRY4 = 104,
    parameter integer C_TAP      = 36
)(
    input  wire                      trigger,
    output wire [(4*NUM_CARRY4)-1:0] taps
);
    localparam integer NT = 4 * NUM_CARRY4;
    (* KEEP = "TRUE" *) wire launch_trigger = trigger;
    (* KEEP = "TRUE" *) wire s_c;
    wire [NT-1:0] co;
    wire [NT-1:0] unused_o;
    wire [NT:0]   cc = {co, 1'b0};

    wire [NT-1:0] s_vec, di_vec;
    genvar t;
    generate
        for (t = 0; t < NT; t = t + 1) begin : g_sd
            if (t == C_TAP) begin : g_c
                assign s_vec[t] = s_c;  assign di_vec[t] = 1'b1;
            end else begin : g_p
                assign s_vec[t] = 1'b1; assign di_vec[t] = 1'b0;
            end
        end
    endgenerate

`ifdef XILINX_SIMULATOR
    assign s_c  = launch_trigger;
    assign taps = {NT{launch_trigger}};
`else
    (* DONT_TOUCH = "TRUE" *)
    LUT1 #(.INIT(2'b10)) u_c (.O(s_c), .I0(launch_trigger));

    genvar n;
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

    generate if (C_TAP < 4 || C_TAP >= NT - 8) begin : g_bad
        TE_TDL_BAD_GEOMETRY u_err ();
    end endgenerate
endmodule
