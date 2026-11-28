`timescale 1ns/1ps
// tb_etop -- snapshot_fold ETOP_FIX = 1 against fold_model_z.etop_fix (via a vector file).
// Writes din / stream pairs; check_etop.py compares. Icarus: run_tb_etop.sh
module tb_etop;
    localparam W = 176;
    reg clk = 0; always #2.5 clk = ~clk;
    reg [W-1:0] din = 0;
    wire [W-1:0] stream, captured; wire prev_hit;
    snapshot_fold #(.WIDTH(W), .SHORT(1), .ETOP_FIX(1), .ETOP_BIT(168)) dut (
        .clk(clk), .rst(1'b0), .capture_enable(1'b0), .use_prev(1'b0), .din(din),
        .captured(captured), .prev_hit(prev_hit), .stream(stream));
    integer i, fh, k;
    reg [W-1:0] hist [0:3];
    initial begin
        fh = $fopen("tb_etop_out.txt", "w");
        for (i = 0; i < 4000; i = i + 1) begin
            @(negedge clk);
            for (k = 0; k < W; k = k + 32) din[k +: 32] = $random;
            if (i < 64) din[168:164] = i[4:0];          // every top pattern, twice
            hist[i % 4] = din;
            if (i >= 2) $fdisplay(fh, "%h %h", hist[(i - 2) % 4], stream);
        end
        $fclose(fh); $finish;
    end
endmodule
