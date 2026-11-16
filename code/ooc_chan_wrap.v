`timescale 1ns/1ps
// =============================================================================
// ooc_chan_wrap -- CHECK ONLY (sizecheck.tcl). Not part of any build.
// One tdc_channel_fold with raw_out left unconnected, so an out-of-context run
// counts the channel as a DUMP = 0 build does (raw hold registers trimmed).
// Defines FOLD_Z / CAP2 select the decoder and the capture, as in the project.
// =============================================================================
module ooc_chan_wrap #(
    parameter integer FINE_BITS = 10,
    parameter integer Z_M       = 4
)(
    input  wire                 clk,
    input  wire                 rst,
    input  wire                 event_in,
    input  wire                 clear_status,
    input  wire [13:0]          coarse_count,
    output wire [13:0]          coarse_out,
    output wire [FINE_BITS-1:0] fine_out,
    output wire                 valid_out,
    output wire                 ready,
    output wire                 done
);
    tdc_channel_fold #(.FINE_BITS(FINE_BITS), .Z_M(Z_M)) chan_a (
        .clk(clk), .rst(rst), .event_in(event_in), .clear_status(clear_status),
        .coarse_count(coarse_count), .coarse_out(coarse_out), .fine_out(fine_out),
        .valid_out(valid_out), .ready(ready), .done(done), .raw_out());
endmodule
