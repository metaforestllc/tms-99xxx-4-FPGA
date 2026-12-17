`timescale 1ns / 1ps
`default_nettype none
// tb_memsys.v - self-checking unit test for memsys's workspace cache
// (spec §9.1), on sram16 and the sram8 model.
//
// Two DUTs: the cache with 8 entries (WSC_AW = 3, so that addresses collide
// often) and with the default 256. Random accesses, one at a time, from both
// masters: core workspace reads and writes (m_ws), other core reads and
// writes, DMA reads and writes. The addresses come from 32 words at three
// places in the SRAM, so the same cache entry is wanted by several of them.
// Every read is checked against a reference array. The cache must answer
// some workspace reads and miss others. Prints PASS or FAIL as the last line.

module tb_memsys;

    reg clk = 0;
    reg rst = 1;
    always #5 clk = ~clk;

    integer errors = 0;
    integer checks = 0;

    reg         m_req [0:1];
    reg         m_we  [0:1];
    reg         m_ws  [0:1];
    reg  [15:0] m_wd  [0:1];
    reg  [20:0] pa    [0:1];
    reg         x_req [0:1];
    reg         x_we  [0:1];
    reg  [23:0] x_pa  [0:1];
    reg  [15:0] x_wd  [0:1];
    wire [15:0] m_rd0, m_rd1, x_rd0, x_rd1;
    wire        m_ack0, m_ack1, x_ack0, x_ack1;

    wire [18:0] sa0, sa1;
    wire [7:0]  so0, so1, dq0, dq1;
    wire        oe0, oe1, ce0, ce1, ro0, ro1, we0, we1;
    /* verilator lint_off UNUSEDSIGNAL */
    wire        u_err0, u_err1, u_to0, u_to1, u_tl0, u_tl1, u_xt0, u_xt1;
    wire        u_dr0, u_dr1, u_dw0, u_dw1;
    wire [8:0]  u_da0, u_da1;
    wire [15:0] u_dd0, u_dd1;
    /* verilator lint_on UNUSEDSIGNAL */

    memsys #(.SRAM_WAIT(1), .WSC_AW(3)) d0 (
        .clk(clk), .rst(rst), .ovl(1'b0), .nodev(1'b0),
        .m_req(m_req[0]), .m_we(m_we[0]), .m_lock(1'b0), .m_ws(m_ws[0]), .m_wdata(m_wd[0]),
        .pa(pa[0]), .perr(1'b0), .m_rdata(m_rd0), .m_ack(m_ack0), .m_err(u_err0),
        .m_tlto(u_to0), .tl_timeout(u_tl0),
        .x_req(x_req[0]), .x_we(x_we[0]), .x_pa(x_pa[0]), .x_wdata(x_wd[0]),
        .x_rdata(x_rd0), .x_ack(x_ack0), .x_tlto(u_xt0),
        .d_req(u_dr0), .d_we(u_dw0), .d_wa(u_da0), .d_wdata(u_dd0),
        .d_rdata(16'h0000), .d_ack(1'b0), .d_nodev(1'b0),
        .sram_a(sa0), .sram_d_o(so0), .sram_d_i(dq0), .sram_d_oe(oe0),
        .sram_ce_n(ce0), .sram_oe_n(ro0), .sram_we_n(we0), .wc_hitp());
    memsys #(.SRAM_WAIT(1)) d1 (
        .clk(clk), .rst(rst), .ovl(1'b0), .nodev(1'b0),
        .m_req(m_req[1]), .m_we(m_we[1]), .m_lock(1'b0), .m_ws(m_ws[1]), .m_wdata(m_wd[1]),
        .pa(pa[1]), .perr(1'b0), .m_rdata(m_rd1), .m_ack(m_ack1), .m_err(u_err1),
        .m_tlto(u_to1), .tl_timeout(u_tl1),
        .x_req(x_req[1]), .x_we(x_we[1]), .x_pa(x_pa[1]), .x_wdata(x_wd[1]),
        .x_rdata(x_rd1), .x_ack(x_ack1), .x_tlto(u_xt1),
        .d_req(u_dr1), .d_we(u_dw1), .d_wa(u_da1), .d_wdata(u_dd1),
        .d_rdata(16'h0000), .d_ack(1'b0), .d_nodev(1'b0),
        .sram_a(sa1), .sram_d_o(so1), .sram_d_i(dq1), .sram_d_oe(oe1),
        .sram_ce_n(ce1), .sram_oe_n(ro1), .sram_we_n(we1), .wc_hitp());

    assign dq0 = oe0 ? so0 : 8'hzz;
    assign dq1 = oe1 ? so1 : 8'hzz;
    sram8 m0 (.a(sa0), .dq(dq0), .ce_n(ce0), .oe_n(ro0), .we_n(we0), .bus_ext(oe0));
    sram8 m1 (.a(sa1), .dq(dq1), .ce_n(ce1), .oe_n(ro1), .we_n(we1), .bus_ext(oe1));

    // 96 words: 32 at each of three places 512 bytes and 256 KB apart
    reg [15:0] ref0 [0:95];
    reg [15:0] ref1 [0:95];
    function [20:0] addr_of;
        input integer k;
        begin
            addr_of = (k / 32 == 0) ? 21'h000100 : (k / 32 == 1) ? 21'h000300 : 21'h040100;
            addr_of = addr_of + 2 * (k % 32);
        end
    endfunction

    // kind: 0 core WS, 1 core other, 2 DMA
    task access;
        input         u;
        input integer kind;
        input         w;
        input integer k;
        input [15:0]  data;
        reg   [15:0]  got, want;
        integer       n;
        begin
            @(negedge clk);
            if (kind == 2) begin
                x_req[u] = 1; x_we[u] = w; x_pa[u] = addr_of(k); x_wd[u] = data;
            end else begin
                m_req[u] = 1; m_we[u] = w; m_ws[u] = (kind == 0); pa[u] = addr_of(k); m_wd[u] = data;
            end
            n = 0;
            while (!(kind == 2 ? (u ? x_ack1 : x_ack0) : (u ? m_ack1 : m_ack0)) && n < 100) begin
                @(negedge clk);
                n = n + 1;
            end
            got = kind == 2 ? (u ? x_rd1 : x_rd0) : (u ? m_rd1 : m_rd0);
            @(posedge clk);
            #1;
            m_req[u] = 0; x_req[u] = 0;
            checks = checks + 1;
            if (n >= 100) begin
                errors = errors + 1;
                $display("FAIL dut %0d: no acknowledge (kind %0d, word %0d)", u, kind, k);
            end else if (w) begin
                if (u) ref1[k] = data; else ref0[k] = data;
            end else begin
                want = u ? ref1[k] : ref0[k];
                if (got !== want) begin
                    errors = errors + 1;
                    if (errors < 20)
                        $display("FAIL dut %0d: kind %0d read of word %0d (pa %06x): %04x, want %04x",
                                 u, kind, k, addr_of(k), got, want);
                end
            end
        end
    endtask

    integer i, u, k, kind, r;
    integer hits [0:1];
    integer looks [0:1];
    always @(posedge clk) begin
        if (d0.a_look) begin looks[0] = looks[0] + 1; if (d0.a_hit) hits[0] = hits[0] + 1; end
        if (d1.a_look) begin looks[1] = looks[1] + 1; if (d1.a_hit) hits[1] = hits[1] + 1; end
    end

    initial begin
        hits[0] = 0; hits[1] = 0; looks[0] = 0; looks[1] = 0;
        for (u = 0; u < 2; u = u + 1) begin
            m_req[u] = 0; m_we[u] = 0; m_ws[u] = 0; m_wd[u] = 0; pa[u] = 0;
            x_req[u] = 0; x_we[u] = 0; x_pa[u] = 0; x_wd[u] = 0;
        end
        repeat (5) @(posedge clk);
        rst = 0;
        // fill the words (ordinary core writes) so reads are defined
        for (u = 0; u < 2; u = u + 1)
            for (k = 0; k < 96; k = k + 1)
                access(u[0], 1, 1, k, $random);
        for (i = 0; i < 20000; i = i + 1) begin
            r = $random & 15;
            kind = (r < 9) ? 0 : (r < 12) ? 1 : 2;      // mostly WS, as the core
            k = $unsigned($random) % 96;
            r = $random & 3;
            for (u = 0; u < 2; u = u + 1)
                access(u[0], kind, r == 0, k, i[15:0] ^ 16'h5A00);
        end
        for (u = 0; u < 2; u = u + 1) begin
            $display("dut %0d: %0d workspace reads looked up, %0d from the cache", u, looks[u], hits[u]);
            if (hits[u] == 0 || hits[u] == looks[u]) begin
                errors = errors + 1;
                $display("FAIL dut %0d: the cache should answer some workspace reads and miss others", u);
            end
        end
        $display("tb_memsys: %0d checks, %0d errors", checks, errors);
        if (errors == 0) $display("PASS"); else $display("FAIL");
        $finish;
    end

endmodule
