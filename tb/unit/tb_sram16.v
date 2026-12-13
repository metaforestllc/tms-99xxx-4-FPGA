`timescale 1ns / 1ps
`default_nettype none
// tb_sram16.v - self-checking unit test for sram16 on the sram8 model.
//
// Two wrappers, WAIT = 1 and WAIT = 3, each on its own SRAM model, 100 MHz
// clock. Random word reads and writes with random byte enables and random
// gaps between requests, checked against a reference array; the byte order
// is checked directly in the model's memory; the models' timing checks must
// report nothing. Prints PASS or FAIL as the last line.

module tb_sram16;

    reg clk = 0;
    reg rst = 1;
    always #5 clk = ~clk;

    integer errors = 0;
    integer checks = 0;

    // ---------------- two DUTs ----------------
    reg         req [0:1];
    reg         we  [0:1];
    reg  [1:0]  be  [0:1];
    reg  [17:0] wa  [0:1];
    reg  [15:0] wd  [0:1];
    wire [15:0] rd0, rd1;
    wire        ack0, ack1;

    wire [18:0] sa0, sa1;
    wire [7:0]  so0, so1, dq0, dq1;
    wire        oe0, oe1, ce0, ce1, ro0, ro1, we0, we1;

    sram16 #(.WAIT(1)) d0 (.clk(clk), .rst(rst), .req(req[0]), .we(we[0]), .be(be[0]),
        .wa(wa[0]), .wd(wd[0]), .rd(rd0), .ack(ack0), .sa(sa0), .sd_o(so0), .sd_i(dq0),
        .sd_oe(oe0), .ce_n(ce0), .oe_n(ro0), .we_n(we0));
    sram16 #(.WAIT(3)) d1 (.clk(clk), .rst(rst), .req(req[1]), .we(we[1]), .be(be[1]),
        .wa(wa[1]), .wd(wd[1]), .rd(rd1), .ack(ack1), .sa(sa1), .sd_o(so1), .sd_i(dq1),
        .sd_oe(oe1), .ce_n(ce1), .oe_n(ro1), .we_n(we1));

    assign dq0 = oe0 ? so0 : 8'hzz;
    assign dq1 = oe1 ? so1 : 8'hzz;

    sram8 m0 (.a(sa0), .dq(dq0), .ce_n(ce0), .oe_n(ro0), .we_n(we0), .bus_ext(oe0));
    sram8 m1 (.a(sa1), .dq(dq1), .ce_n(ce1), .oe_n(ro1), .we_n(we1), .bus_ext(oe1));

    // Reference: a small address window so reads often hit written words.
    reg [15:0] ref0 [0:255];
    reg [15:0] ref1 [0:255];

    task access;
        input        u;
        input        w;
        input [1:0]  b;
        input [17:0] addr;
        input [15:0] data;
        reg   [15:0] got, want;
        integer      n;
        begin
            @(negedge clk);
            req[u] = 1; we[u] = w; be[u] = b; wa[u] = addr; wd[u] = data;
            n = 0;
            while (!(u ? ack1 : ack0) && n < 100) begin
                @(negedge clk);
                n = n + 1;
            end
            got = u ? rd1 : rd0;
            @(posedge clk);             // the ack edge
            #1;
            req[u] = 0;
            checks = checks + 1;
            if (n >= 100) begin
                errors = errors + 1;
                $display("DUT%0d: no ack", u);
            end else if (addr[17:8] != 0) begin
                // outside the reference window (directed accesses): not tracked
            end else if (w) begin
                want = u ? ref1[addr[7:0]] : ref0[addr[7:0]];
                if (b[1]) want[15:8] = data[15:8];
                if (b[0]) want[7:0]  = data[7:0];
                if (u) ref1[addr[7:0]] = want; else ref0[addr[7:0]] = want;
            end else begin
                want = u ? ref1[addr[7:0]] : ref0[addr[7:0]];
                if (got !== want) begin
                    errors = errors + 1;
                    if (errors <= 20)
                        $display("DUT%0d read >%05X: %h, expected %h", u, addr, got, want);
                end
            end
        end
    endtask

    integer i, j;
    reg [31:0] r;

    initial begin
        req[0] = 0; req[1] = 0; we[0] = 0; we[1] = 0; be[0] = 0; be[1] = 0;
        wa[0] = 0; wa[1] = 0; wd[0] = 0; wd[1] = 0;
        for (i = 0; i < 256; i = i + 1) begin ref0[i] = 0; ref1[i] = 0; end
        repeat (3) @(negedge clk);
        rst = 0;

        // Byte order: word >12345 = >BEEF puts >BE at byte >2468A, >EF at >2468B.
        access(0, 1, 2'b11, 18'h12345, 16'hBEEF);
        checks = checks + 1;
        if (m0.mem[19'h2468A] !== 8'hBE || m0.mem[19'h2468B] !== 8'hEF) begin
            errors = errors + 1;
            $display("byte order: >2468A=%h >2468B=%h, expected BE EF", m0.mem[19'h2468A], m0.mem[19'h2468B]);
        end
        access(0, 0, 2'b11, 18'h12345, 16'h0000);
        // Top and bottom of the SRAM.
        access(1, 1, 2'b11, 18'h3FFFF, 16'hA55A);
        checks = checks + 1;
        if (m1.mem[19'h7FFFF] !== 8'h5A) begin
            errors = errors + 1; $display("top byte %h", m1.mem[19'h7FFFF]);
        end

        for (i = 0; i < 20000; i = i + 1) begin
            for (j = 0; j < 2; j = j + 1) begin
                r = $random;
                if (r[4]) repeat (r[6:5]) @(negedge clk);       // random gap
                access(j, r[0], (r[2:1] == 2'b00) ? 2'b11 : r[2:1],
                       {10'h000, r[15:8]}, $random);
            end
        end

        checks = checks + 1;
        if (m0.violations != 0 || m1.violations != 0) begin
            errors = errors + 1;
            $display("SRAM timing violations: WAIT=1 %0d, WAIT=3 %0d", m0.violations, m1.violations);
        end

        $display("tb_sram16: %0d checks, %0d errors", checks, errors);
        if (errors == 0) $display("PASS");
        else             $display("FAIL");
        $finish;
    end

endmodule

`default_nettype wire
