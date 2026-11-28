`timescale 1ns/1ps
// =============================================================================
// capture_fold2.v -- CAP2: capture decided from the sampled taps themselves.
//
// The old path (capture_controller + 6-stage snapshot_fold, DUAL_SNAP) watched
// tap SYNC_TAP through its own 2-FF synchroniser. That second route differs from
// the sampling flops', so it could miss an edge the taps had seen (the dead
// zone), which the dual snapshot then repaired with a 4-deep history of all
// 176 bits. Here the decision comes from the SAME sampled bits, after the
// metastability stage:
//
//   edge e   : tap_reg  <= taps(e)                          (snapshot_fold)
//   edge e+1 : pipe0    <= tap_reg     -> decoder input      (snapshot_fold)
//   edge e+2 : stop_sync <= majority(pipe0[HIT_TAP-1 .. HIT_TAP+1])
//   cycle e+2: cap = armed & seen_low & stop_sync   (one-clock pulse)
//   edge e+3 : done <= 1, coarse/raw hold registers load sample e
//   ready    : cap delayed so that it is high while the decoder shows sample e
//
// Edge rule: the FIRST clock edge whose sampled launch taps show the hit past
// tap HIT_TAP (2 of 3 taps around it, so one bubble cannot move the decision),
// after the line was seen low while armed. With a clean front this is exactly
// the old rule ("first edge with tap HIT_TAP set", which DUAL_SNAP produced).
//
// Register names stop_sync / clr_sync are kept so constraint.xdc's ASYNC_REG
// lines (*cap_ctrl_inst/stop_sync_reg*, *cap_ctrl_inst/clr_sync_reg*) still
// match; stop_sync is the third flop of the hit path.
// =============================================================================
//
// SELF RE-ARM (Step 4, dead time). With self_rearm = 1 a capture only clears
// seen_low and pulses done for one clock; `armed` stays 1, so the channel takes
// the next hit as soon as the line has been sampled LOW again (one sampled low,
// then the first sampled high). No clear_status round trip. The rule "first
// high sample after a low sample" is unchanged, so a long hit is still captured
// once. With self_rearm = 0 the behaviour is bit-identical to before.
// self_rearm = 1 also SETS armed (Step 4 clean-up): a channel left disarmed by a
// capture taken with self_rearm = 0 (an RO7/DPS run waiting for its re-arm) is
// armed again as soon as self re-arm is switched on, so selecting the DT source
// needs no btn_clear. It then needs one sampled low before its first capture, as
// after any re-arm (seen_low is set from the registered armed, one clock later).
module cap_fold2 (
    input  wire clk,
    input  wire rst,
    input  wire hit_in,        // combinational from pipe0 (already 2 flops deep)
    input  wire clear_status,  // re-arm, asynchronous
    input  wire self_rearm,    // 1 = re-arm on the next sampled low (static during a run)
    output wire capture,       // one-clock pulse
    output reg  done
);
    reg       stop_sync;
    reg [1:0] clr_sync;
    reg       armed, seen_low;
    wire      clear_synced = clr_sync[1];

    assign capture = armed & seen_low & stop_sync & ~clear_synced;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            stop_sync <= 1'b0;
            clr_sync  <= 2'b00;
            armed     <= 1'b1;
            seen_low  <= 1'b0;
            done      <= 1'b0;
        end else begin
            stop_sync <= hit_in;
            clr_sync  <= {clr_sync[0], clear_status};
            if (clear_synced) begin
                armed <= 1'b1; seen_low <= 1'b0; done <= 1'b0;
            end else if (capture) begin
                if (!self_rearm) armed <= 1'b0;
                seen_low <= 1'b0; done <= 1'b1;
            end else begin
                if (self_rearm) begin
                    done  <= 1'b0;                                 // one-clock pulse
                    armed <= 1'b1;                                 // re-arm a disarmed channel
                end
                if (armed && !stop_sync)   seen_low <= 1'b1;
            end
        end
    end
endmodule

// -----------------------------------------------------------------------------
// coarse_cap2 -- coarse count of the same clock edge as the sampled taps:
// s1 <= coarse_count at edge e (as tap_reg), s3 holds it during cycle e+2,
// when `capture` can be high; `held` keeps it until the next capture.
// -----------------------------------------------------------------------------
module coarse_cap2 #(
    parameter integer WIDTH = 14
)(
    input  wire             clk,
    input  wire             rst,
    input  wire             capture,
    input  wire [WIDTH-1:0] din,
    output reg  [WIDTH-1:0] held
);
    (* SHREG_EXTRACT = "NO" *) reg [WIDTH-1:0] s1, s2, s3;
    always @(posedge clk) begin
        s1 <= din;
        s2 <= s1;
        s3 <= s2;
    end
    always @(posedge clk) begin
        if (rst)          held <= {WIDTH{1'b0}};
        else if (capture) held <= s3;
    end
endmodule
