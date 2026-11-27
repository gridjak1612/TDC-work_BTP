`timescale 1ns/1ps
// SANDBOX SIMULATION STUB ONLY -- stands in for the clk_wiz_0 IP in Icarus.
// clk_out1 200 MHz, clk_out2 25 MHz, locked after 200 ns, psdone 12 psclk after psen.
module clk_wiz_0 (
    input  wire clk_in1,
    output reg  clk_out1 = 1'b0,
    output reg  clk_out2 = 1'b0,
    input  wire psclk, input wire psen, input wire psincdec,
    output reg  psdone = 1'b0,
    input  wire reset,
    output reg  locked = 1'b0
);
    always #2.5  clk_out1 = ~clk_out1;
    always #20.0 clk_out2 = ~clk_out2;
    initial #200 locked = 1'b1;
    reg [11:0] sh = 12'd0;
    always @(posedge psclk) begin sh <= {sh[10:0], psen}; psdone <= sh[11]; end
endmodule
