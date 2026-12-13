`timescale 1ns / 1ps
`default_nettype none
// tb_muldiv.v - self-checking unit test for muldiv.
//
// Reference: 64-bit integer arithmetic in the testbench, with the overflow
// rules of sim990 3.6.0 (DIV: OV if src <= dhi; DIVS: OV unless src != 0 and
// the truncated quotient and remainder fit in 16 signed bits).
// The operand inputs are scrambled after start to check they are sampled.
// Prints PASS or FAIL as the last line.

module tb_muldiv;

`include "muldiv_ops.vh"

    reg         clk = 0;
    reg         rst = 1;
    reg         start = 0;
    reg  [1:0]  op = 0;
    reg  [15:0] src = 0, dhi = 0, dlo = 0;
    wire        busy, done, wr;
    wire [15:0] hi, lo;
    wire [5:0]  f, fmask;

    muldiv dut (.clk(clk), .rst(rst), .start(start), .op(op), .src(src),
                .dhi(dhi), .dlo(dlo), .busy(busy), .done(done), .hi(hi),
                .lo(lo), .wr(wr), .f(f), .fmask(fmask));

    always #5 clk = ~clk;

    integer errors = 0;
    integer checks = 0;
    integer maxcyc = 0;

    reg [15:0] xhi, xlo;
    reg        xwr;
    reg [5:0]  xf, xm;

    function [2:0] lae32;
        input [31:0] v;
        begin
            lae32 = {v != 0, $signed(v) > 0, v == 0};
        end
    endfunction

    task ref_model;
        input [1:0]  t_op;
        input [15:0] t_src, t_dhi, t_dlo;
        reg [63:0]        u, q, r;
        reg signed [63:0] sn, sd, sq, sr;
        reg [31:0]        p;
        begin
            xhi = 0; xlo = 0; xwr = 0; xf = 0; xm = 0;
            case (t_op)
                MD_MPY: begin
                    u = t_dhi * t_src;
                    {xhi, xlo} = u[31:0];
                    xwr = 1;
                end
                MD_MPYS: begin
                    sn = $signed(t_dhi);
                    sd = $signed(t_src);
                    sq = sn * sd;
                    p = sq[31:0];
                    {xhi, xlo} = p;
                    xwr = 1;
                    xf = {lae32(p), 3'b000};
                    xm = 6'b111000;
                end
                MD_DIV: begin
                    xm = 6'b000010;
                    if (t_src <= t_dhi) begin
                        xf = 6'b000010;
                    end else begin
                        u = {t_dhi, t_dlo};
                        q = u / t_src;
                        r = u % t_src;
                        xhi = q[15:0]; xlo = r[15:0];
                        xwr = 1;
                    end
                end
                MD_DIVS: begin
                    sn = $signed({t_dhi, t_dlo});
                    sd = $signed(t_src);
                    xm = 6'b000010;
                    xf = 6'b000010;
                    if (sd != 0) begin
                        sq = sn / sd;   // truncates toward zero
                        sr = sn % sd;   // sign of the dividend
                        if (sq >= -32768 && sq <= 32767 && sr >= -32768 && sr <= 32767) begin
                            xhi = sq[15:0]; xlo = sr[15:0];
                            xwr = 1;
                            xf = {lae32({{16{xhi[15]}}, xhi}), 3'b000};
                            xm = 6'b111010;
                        end
                    end
                end
            endcase
        end
    endtask

    task run;
        input [1:0]  t_op;
        input [15:0] t_src, t_dhi, t_dlo;
        integer cyc;
        begin
            @(negedge clk);
            op = t_op; src = t_src; dhi = t_dhi; dlo = t_dlo; start = 1;
            @(negedge clk);
            start = 0;
            // Operands must have been captured.
            src = $random; dhi = $random; dlo = $random; op = $random;
            cyc = 1;
            while (!done && cyc < 100) begin
                @(negedge clk);
                cyc = cyc + 1;
            end
            if (cyc > maxcyc) maxcyc = cyc;
            ref_model(t_op, t_src, t_dhi, t_dlo);
            checks = checks + 1;
            if (!done || busy || wr !== xwr || fmask !== xm || (f & xm) !== (xf & xm) ||
                (xwr && (hi !== xhi || lo !== xlo))) begin
                errors = errors + 1;
                if (errors <= 20)
                    $display("MISMATCH op=%0d src=%h dhi=%h dlo=%h: done=%b wr=%b hi=%h lo=%h f=%b m=%b, expected wr=%b hi=%h lo=%h f=%b m=%b",
                             t_op, t_src, t_dhi, t_dlo, done, wr, hi, lo, f & fmask, fmask,
                             xwr, xhi, xlo, xf & xm, xm);
            end
            // done is a single pulse; outputs hold.
            @(negedge clk);
            if (done) begin
                errors = errors + 1;
                $display("done held high for more than one cycle (op=%0d)", t_op);
            end
        end
    endtask

    function [15:0] pick;
        input integer unused;
        reg [31:0] rr;
        begin
            rr = $random;
            case (rr[3:0])
                4'd0: pick = 16'h0000;
                4'd1: pick = 16'h0001;
                4'd2: pick = 16'h7FFF;
                4'd3: pick = 16'h8000;
                4'd4: pick = 16'hFFFF;
                4'd5: pick = 16'hFFFE;
                4'd6: pick = 16'h0002;
                4'd7: pick = {12'h000, rr[7:4]};
                default: pick = $random;
            endcase
        end
    endfunction

    integer i;

    initial begin
        repeat (3) @(negedge clk);
        rst = 0;

        // Directed, hand-checked.
        run(MD_MPY,  16'hFFFF, 16'hFFFF, 16'h0000);   // >FFFE0001
        run(MD_MPY,  16'h0000, 16'h1234, 16'h0000);   // 0
        run(MD_MPYS, 16'h8000, 16'h8000, 16'h0000);   // >40000000, L> A>
        run(MD_MPYS, 16'hFFFF, 16'h0001, 16'h0000);   // -1: >FFFFFFFF, L>
        run(MD_MPYS, 16'h0000, 16'h8000, 16'h0000);   // 0: EQ
        run(MD_DIV,  16'h0002, 16'h0001, 16'h0000);   // >10000/2: q >8000 r 0
        run(MD_DIV,  16'h0005, 16'h0005, 16'h0000);   // src <= dhi: OV
        run(MD_DIV,  16'h0000, 16'h0000, 16'h1234);   // divide by 0: OV
        run(MD_DIV,  16'hFFFF, 16'hFFFE, 16'hFFFF);   // largest: q >FFFF r >FFFE
        run(MD_DIVS, 16'h0002, 16'hFFFF, 16'hFFF9);   // -7/2: q -3 r -1
        run(MD_DIVS, 16'hFFFE, 16'h0000, 16'h0007);   // 7/-2: q -3 r 1
        run(MD_DIVS, 16'h0002, 16'hFFFF, 16'h0000);   // -65536/2 = -32768: fits
        run(MD_DIVS, 16'h0002, 16'h0001, 16'h0000);   // 65536/2 = 32768: OV
        run(MD_DIVS, 16'hFFFF, 16'h8000, 16'h0000);   // -2^31/-1: OV
        run(MD_DIVS, 16'h0000, 16'h0000, 16'h0001);   // /0: OV
        run(MD_DIVS, 16'h0005, 16'hFFFF, 16'hFFFD);   // -3/5: q 0 (EQ) r -3
        run(MD_DIVS, 16'h8000, 16'h4000, 16'h0000);   // 2^30/-2^15 = -32768: fits
        run(MD_DIVS, 16'h8000, 16'hC000, 16'h0000);   // -2^30/-2^15 = 32768: OV

        // Hand-checked values for a few of the above, independent of the model.
        @(negedge clk);
        op = MD_MPY; src = 16'hFFFF; dhi = 16'hFFFF; start = 1;
        @(negedge clk); start = 0;
        @(negedge clk);
        checks = checks + 1;
        if ({hi, lo} !== 32'hFFFE0001) begin
            errors = errors + 1; $display("MPY >FFFF*>FFFF gave %h%h", hi, lo);
        end
        @(negedge clk);
        op = MD_DIVS; src = 16'h0002; dhi = 16'hFFFF; dlo = 16'hFFF9; start = 1;
        @(negedge clk); start = 0;
        while (!done) @(negedge clk);
        checks = checks + 1;
        if (hi !== 16'hFFFD || lo !== 16'hFFFF || !wr || fmask !== 6'b111010 || f !== 6'b100000) begin
            errors = errors + 1; $display("DIVS -7/2 gave hi=%h lo=%h wr=%b f=%b m=%b", hi, lo, wr, f, fmask);
        end

        // Random.
        for (i = 0; i < 40000; i = i + 1)
            run(i[1:0], pick(0), pick(0), pick(0));
        // DIV/DIVS with small divisors and dividends near the overflow edge.
        for (i = 0; i < 20000; i = i + 1)
            run(i[0] ? MD_DIVS : MD_DIV, {$random} % 16'h0010 + (i[1] ? 16'hFFF0 : 16'h0000),
                pick(0), pick(0));

        $display("tb_muldiv: %0d checks, %0d errors, longest operation %0d cycles", checks, errors, maxcyc);
        if (errors == 0) $display("PASS");
        else             $display("FAIL");
        $finish;
    end

endmodule

`default_nettype wire
