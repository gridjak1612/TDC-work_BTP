`timescale 1ns/1ps
// =============================================================================
// carry4_dly -- SIMULATION-ONLY behavioural CARRY4 with propagation delay.
//
// Same ports as the unisim CARRY4. Used by fold_tdl only when it is simulated
// with BEHAV=1 (tb_fold_tdl_pulse). Never synthesised: fold_tdl instantiates
// the real CARRY4 outside XILINX_SIMULATOR.
//
// Each MUXCY:  CO[i] = S[i] ? carry_in[i] : DI[i]
//              carry_in[0] = CI | CYINIT   (one of the two is tied 0 in fold_tdl)
//              carry_in[i] = CO[i-1]
// Transport delay (nonblocking intra-assignment), so short pulses propagate
// instead of being swallowed:  TR when the output goes 1, TF when it goes 0.
// O (XOR outputs) is unused by the TDL and driven 0.
// =============================================================================
module carry4_dly #(
    parameter real TR = 0.0174,   // ns per MUXCY, output rising
    parameter real TF = 0.0168    // ns per MUXCY, output falling
)(
    output wire [3:0] CO,
    output wire [3:0] O,
    input  wire       CI,
    input  wire       CYINIT,
    input  wire [3:0] DI,
    input  wire [3:0] S
);
    reg  [3:0] co_r;
    wire [3:0] cin = {co_r[2:0], CI | CYINIT};
    reg  v;
    integer i;

    initial co_r = 4'b0000;

    always @(cin or DI or S) begin
        for (i = 0; i < 4; i = i + 1) begin
            // Always schedule (even an unchanged value): skipping it would let
            // an earlier pending opposite transition win.
            v = S[i] ? cin[i] : DI[i];
            co_r[i] <= #(v ? TR : TF) v;
        end
    end

    assign CO = co_r;
    assign O  = 4'b0000;
endmodule
