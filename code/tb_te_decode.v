`timescale 1ns/1ps
// =============================================================================
// tb_te_decode -- step 6b: bit-exact check of te_decode against te_model.py.
//   Reads te_vectors.txt (hex snapshot, model fine, model valid), drives one
//   vector per clock, compares LATENCY cycles later, writes te_tb_out.txt.
//   Add te_vectors.txt to sim_1 so Vivado copies it next to xsim.
// =============================================================================
module tb_te_decode;
    localparam integer FINE_BITS = 10;
    localparam integer SW = 416;
    localparam integer LATENCY = 5;     // te_decode
    localparam integer MAXV = 8192;

    reg clk = 1'b0;
    always #2.5 clk = ~clk;
    reg rst = 1'b1;

    reg  [SW-1:0]        sampled = 0;
    wire [FINE_BITS-1:0] fine;
    wire                 valid;

    te_decode #(.W(SW), .FINE_BITS(FINE_BITS)) dut (
        .clk(clk), .rst(rst), .sampled(sampled), .fine(fine), .valid(valid));

    reg [SW-1:0] vec  [0:MAXV-1];
    integer      efin [0:MAXV-1];
    integer      eval [0:MAXV-1];
    integer nvec = 0, fh, fo, r, i, errors = 0;
    reg [SW-1:0] hx; integer f, v;

    initial begin
        fh = $fopen("te_vectors.txt", "r");
        if (fh == 0) begin $display("TB FAIL: cannot open te_vectors.txt"); $finish; end
        while (!$feof(fh) && nvec < MAXV) begin
            r = $fscanf(fh, "%h %d %d\n", hx, f, v);
            if (r == 3) begin vec[nvec] = hx; efin[nvec] = f; eval[nvec] = v; nvec = nvec + 1; end
        end
        $fclose(fh);
        $display("TB: %0d vectors", nvec);
        fo = $fopen("te_tb_out.txt", "w");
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
        if (errors == 0) $display("TB PASS: %0d vectors bit-exact, te_tb_out.txt written", nvec);
        else             $display("TB FAIL: %0d mismatches", errors);
        $finish;
    end
endmodule
