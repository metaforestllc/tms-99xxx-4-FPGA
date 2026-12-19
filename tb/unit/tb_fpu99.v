`timescale 1ns / 1ps
`default_nettype none
// tb_fpu99.v - rtl/fpu.v's ROM path (rom = 1) against fp99model.py
// (decisions 88, 90).
//
// Reads the vectors sim/fp99vec.py writes: op a b r status, one a line
// (build/fpu99_vec.txt, or +vec=file). Each must give r and L> A> EQ C OV
// exactly.

module tb_fpu99;
    reg         clk = 1'b0;
    reg         rst = 1'b1;
    reg         start = 1'b0;
    reg  [3:0]  op;
    reg  [31:0] a, b;
    wire        done;
    wire [63:0] r64;
    wire [31:0] r = r64[63:32];
    /* verilator lint_off UNUSEDSIGNAL */
    wire        r_unused = &{1'b0, r64[31:0]};
    /* verilator lint_on UNUSEDSIGNAL */
    wire        lgt, agt, eq, c, ov;

    fpu dut (.clk(clk), .rst(rst), .start_i(start), .op_i(op), .rom_i(1'b1), .dbl_i(1'b0),
             .a_i({a, 32'h0}), .b_i({b, 32'h0}),
             .done(done), .r(r64), .lgt(lgt), .agt(agt), .eq(eq), .c(c), .ov(ov));

    always #5 clk = ~clk;

    reg  [1023:0] vec_f;
    integer fd, n, checks, errors, cyc, maxcyc, mop;
    reg  [31:0] v_op, v_st;
    reg  [31:0] v_a, v_b, v_r;

    initial begin
        if (!$value$plusargs("vec=%s", vec_f))
            vec_f = "build/fpu99_vec.txt";
        fd = $fopen(vec_f, "r");
        if (fd == 0) begin
            $display("tb_fpu99: cannot open the vectors");
            $display("FAIL");
            $finish;
        end
        checks = 0; errors = 0; maxcyc = 0; mop = 0;
        repeat (3) @(posedge clk);
        rst <= 1'b0;
        @(negedge clk);
        n = $fscanf(fd, "%h %h %h %h %h\n", v_op, v_a, v_b, v_r, v_st);
        while (n == 5) begin
            op    <= v_op[3:0];
            a     <= v_a;
            b     <= v_b;
            start <= 1'b1;
            @(negedge clk);             // sampled away from the edge
            start <= 1'b0;
            cyc = 1;
            while (!done) begin
                @(negedge clk);
                cyc = cyc + 1;
            end
            if (cyc > maxcyc) begin
                maxcyc = cyc;
                mop    = v_op;
            end
            checks = checks + 1;
            // CR (op 8): the status only
            if ((r !== v_r && v_op != 8) || {lgt, agt, eq, c, ov} !== v_st[4:0]) begin
                errors = errors + 1;
                if (errors <= 20)
                    $display("op %0d a %h b %h: r %h st %b, model %h %b",
                             v_op, v_a, v_b, r, {lgt, agt, eq, c, ov}, v_r, v_st[4:0]);
            end
            n = $fscanf(fd, "%h %h %h %h %h\n", v_op, v_a, v_b, v_r, v_st);
            @(negedge clk);
        end
        $fclose(fd);
        $display("tb_fpu99: %0d checks, %0d errors, longest operation %0d cycles (op %0d)",
                 checks, errors, maxcyc, mop);
        if (errors == 0 && checks > 0) $display("PASS");
        else                           $display("FAIL");
        $finish;
    end
endmodule

`default_nettype wire
