`timescale 1ns/1ps
// =============================================================================
// tb_fold_decode_z -- bit-exact check of fold_decode_z (Option 3) against fold_model_z.py.
//   Reads fold_z_vectors.txt (real ea73937 snapshots + synthetic + fuzz, labels from fold_model_z) (hex snapshot, model fine, model valid), drives one
//   vector per clock, compares LATENCY cycles later, writes fold_z_tb_out.txt.
//   Add fold_z_vectors.txt to sim_1 so Vivado copies it next to xsim.
// =============================================================================
module tb_fold_decode_z #(
    parameter integer ARCH = 3,            // fold_decode_z structure (3 = v5, 2 = v4, 1 = v3); same function
    parameter integer M = 8             // must match the M the vectors were labelled with (fold_model_z.M)
);
    localparam integer LAUNCH_W = 32, FOLD_W = 136, NCNT = 8, FINE_BITS = 11;
    localparam integer SW = LAUNCH_W + FOLD_W + NCNT;
    localparam integer LATENCY = (ARCH == 3) ? 5 : 4;   // fold_decode_z
    localparam integer MAXV = 8192;

    reg clk = 1'b0;
    always #2.5 clk = ~clk;
    reg rst = 1'b1;

    reg  [SW-1:0]        sampled = 0;
    wire [FINE_BITS-1:0] fine;
    wire                 valid;

    fold_decode_z #(.LAUNCH_W(LAUNCH_W), .FOLD_W(FOLD_W), .NCNT(NCNT), .M(M), .FINE_BITS(FINE_BITS), .ARCH(ARCH)) dut (
        .clk(clk), .rst(rst), .sampled(sampled), .fine(fine), .valid(valid));

    reg [SW-1:0] vec  [0:MAXV-1];
    integer      efin [0:MAXV-1];
    integer      eval [0:MAXV-1];
    integer nvec = 0, fh, fo, r, i, errors = 0;
    reg [SW-1:0] hx; integer f, v;

    initial begin
        fh = $fopen("fold_z_vectors.txt", "r");
        if (fh == 0) begin $display("TB FAIL: cannot open fold_z_vectors.txt"); $finish; end
        while (!$feof(fh) && nvec < MAXV) begin
            r = $fscanf(fh, "%h %d %d\n", hx, f, v);
            if (r == 3) begin vec[nvec] = hx; efin[nvec] = f; eval[nvec] = v; nvec = nvec + 1; end
        end
        $fclose(fh);
        $display("TB: %0d vectors", nvec);
        fo = $fopen("fold_z_tb_out.txt", "w");
        repeat (3) @(posedge clk);
        rst = 1'b0;
        for (i = 0; i < nvec + LATENCY; i = i + 1) begin
            @(negedge clk);
            sampled = (i < nvec) ? vec[i] : {SW{1'b0}};
            if (i >= LATENCY) begin
                $fdisplay(fo, "%0d %0d", fine, valid);
                if (fine !== efin[i-LATENCY] || valid !== eval[i-LATENCY]) begin
                    errors = errors + 1;
                    if (errors <= 10)
                        $display("TB: vec %0d model fine=%0d valid=%0d  rtl fine=%0d valid=%0d",
                                 i-LATENCY, efin[i-LATENCY], eval[i-LATENCY], fine, valid);
                end
            end
        end
        $fclose(fo);
        if (errors == 0) $display("TB PASS: %0d vectors bit-exact, fold_z_tb_out.txt written", nvec);
        else             $display("TB FAIL: %0d mismatches", errors);
        $finish;
    end
endmodule
