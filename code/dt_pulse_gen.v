`timescale 1ns/1ps
// =============================================================================
// dt_pulse_gen -- Step 4 dead-time source: bursts of N full ring-oscillator
// pulses with a programmable period, asynchronous to clk200 (random phase).
//
//   RO:  n[0] = NAND(fb, enable), n[k] = ~n[k-1] (LUT1, DONT_TOUCH)
//        fb   = n[K(sel)], K = 2*(sel + 3) = 6, 8, .. 36  (even -> odd loop)
//        -> 7 .. 37 inverting stages + the mux: period ~ 2 x (K+1) x t_stage,
//           roughly 7 .. 35 ns. The TDC measures the real period itself
//           (interval between consecutive captured hits), so the LUT/route
//           delays do not need to be known.
//   Burst (RO clock domain, so pulses are never cut):
//        burst_tgl (clk200 toggle) -> 3-FF synchroniser on the RO clock ->
//        `active` for exactly NPULSE rising edges; `gate` follows `active` on
//        the FALLING edge (RO low), so hit = ro & gate only ever emits whole
//        high halves: exactly NPULSE pulses, period T, high ~T/2.
//   sel and enable are static while a burst runs (dt_measure changes sel only
//   between bursts, after the line is idle).
//
// SIMULATION (XILINX_SIMULATOR): the ring is a behavioural oscillator with
// period SIM_T0 + sel * SIM_DT (a zero-delay LUT loop would hang the sim).
// Synthesis builds the real ring. Needs dt_ro.xdc.
// =============================================================================
module dt_pulse_gen #(
    parameter integer NPULSE = 4,          // pulses per burst, 1..15
    parameter real    SIM_T0 = 7.0,        // sim only: period at sel 0 (ns)
    parameter real    SIM_DT = 1.0         // sim only: period step per sel (ns)
)(
    input  wire       enable,     // ring runs (static)
    input  wire [3:0] sel,        // period select (static during a burst)
    input  wire       burst_tgl,  // clk200 domain: each toggle = one burst
    output wire       hit
);
    wire ro;

`ifdef XILINX_SIMULATOR
    reg ro_sim = 1'b0;
    real half;
    always begin
        half = (SIM_T0 + sel * SIM_DT) / 2.0;
        #(half) ro_sim = enable ? ~ro_sim : 1'b0;
    end
    assign ro = ro_sim;
`else
    localparam integer NMAX = 36;
    (* ALLOW_COMBINATORIAL_LOOPS = "TRUE", DONT_TOUCH = "TRUE" *) wire [NMAX:0] n;
    (* ALLOW_COMBINATORIAL_LOOPS = "TRUE", DONT_TOUCH = "TRUE" *) wire fb;

    (* DONT_TOUCH = "TRUE" *)
    LUT2 #(.INIT(4'b0111)) u_nand (.O(n[0]), .I0(fb), .I1(enable));
    genvar s;
    generate for (s = 1; s <= NMAX; s = s + 1) begin : g_inv
        (* DONT_TOUCH = "TRUE" *)
        LUT1 #(.INIT(2'b01)) u_inv (.O(n[s]), .I0(n[s-1]));
    end endgenerate

    // 16:1 feedback select over the even taps 6..36
    wire [15:0] taps_even;
    generate for (s = 0; s < 16; s = s + 1) begin : g_tap
        assign taps_even[s] = n[2*(s+3)];
    end endgenerate
    assign fb = taps_even[sel];

    (* DONT_TOUCH = "TRUE" *)
    LUT1 #(.INIT(2'b10)) u_tap (.O(ro), .I0(n[0]));
`endif

    // ---------------------------------------------------------------- burst
    (* ASYNC_REG = "TRUE" *) reg [2:0] rq = 3'b000;
    reg [3:0] cnt    = 4'd0;
    reg       active = 1'b0;
    reg       gate   = 1'b0;
    always @(posedge ro) begin
        rq <= {rq[1:0], burst_tgl};
        if (rq[2] ^ rq[1]) begin
            active <= 1'b1;
            cnt    <= NPULSE[3:0];
        end else if (active) begin
            cnt <= cnt - 1'b1;
            if (cnt == 4'd1) active <= 1'b0;
        end
    end
    always @(negedge ro) gate <= active;
    assign hit = ro & gate;

    generate if (NPULSE < 1 || NPULSE > 15) begin : g_bad
        DT_PULSE_GEN_BAD_NPULSE u_err ();
    end endgenerate
endmodule
