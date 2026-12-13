`timescale 1ns / 1ps
`default_nettype none
// tb_core.v - core testbench (rtl1-core-spec §14 steps 2 and 3).
//
// The core, the 990 segment mapper and memsys: 512 KB SRAM through sram16 on
// a behavioural 512K x 8 SRAM model (sram8), the boot ROM, an empty TPCS
// device window (reads 0), and TILINE timeout for physical addresses with no
// memory. SRAM_WAIT (parameter, -P on the iverilog line) sets the clocks per
// SRAM byte cycle; the clock is 100 MHz.
// A small CRU model stands in for crusys: error register >1FC0 (with the
// level-2 request), map control >1FA0, front panel >1FE0, the control block
// metaregister >7FE0. Everything else reads 0 and ignores writes.
//
// Plusargs:
//   +rom=FILE      $readmemh image (one word per line) for the boot ROM (>1FFC00)
//   +ram=FILE      optional $readmemh image (words) loaded into SRAM at >000000
//   +trace=FILE    per-instruction trace: PC WP ST IR R0-R15 before each instruction
//   +dump=FILE     memory dump at the end: +dumplo=ADDR +dumpwords=N (logical = physical)
//   +maxcycles=N   stop after N clocks (default 2,000,000)
// The run ends when the core is idle with interrupt mask 0 (as sim990 stops).

module tb_core #(
    parameter integer SRAM_WAIT = 1
);

    reg clk = 0;
    reg rst = 1;
    always #5 clk = ~clk;

    // ---------------- core ----------------
    wire        m_req, m_we, m_byte;
    wire [15:0] m_la, m_wdata;
    wire [3:0]  m_kind;
    wire [1:0]  m_map;
    wire [15:0] m_rdata;
    wire        m_ack, m_err, m_tlto;
    wire        c_req, c_we, c_priv;
    wire [14:0] c_addr;
    wire [4:0]  c_cnt;
    wire [15:0] c_wdata;
    reg  [15:0] c_rdata;
    reg         c_ack;
    wire        irq_ack, nmi_ack;
    wire [3:0]  irq_ack_lvl;
    wire        err_privop, err_illop, err_map, err_af;
    wire        ml_we, ml_commit;
    wire [2:0]  ml_idx;
    wire [15:0] ml_data;
    wire [1:0]  ml_file;
    wire        idle;
    wire        dbg_start, dbg_retire;
    wire [15:0] dbg_pc, dbg_ir, dbg_wp, dbg_st;

    reg  [15:0] errbits;                // error register, value bit n = CRU bit >1FC0 + 2n
    reg  [15:0] metareg;
    wire        err_irq = |errbits[15:4];

    core u_core (
        .clk(clk), .rst(rst),
        .m_req(m_req), .m_we(m_we), .m_byte(m_byte), .m_la(m_la), .m_wdata(m_wdata),
        .m_kind(m_kind), .m_map(m_map), .m_rdata(m_rdata), .m_ack(m_ack), .m_err(m_err),
        .m_tlto(m_tlto), .c_req(c_req), .c_we(c_we), .c_addr(c_addr), .c_cnt(c_cnt), .c_wdata(c_wdata),
        .c_priv(c_priv), .c_rdata(c_rdata), .c_ack(c_ack),
        .irq_lvl(4'd0), .irq_pend(1'b0), .nmi_pend(1'b0),
        .irq_ack(irq_ack), .irq_ack_lvl(irq_ack_lvl), .nmi_ack(nmi_ack), .err_irq(err_irq),
        .err_privop(err_privop), .err_illop(err_illop), .err_map(err_map), .err_af(err_af),
        .meta_cruin990(metareg[0]),
        .ml_we(ml_we), .ml_idx(ml_idx), .ml_data(ml_data), .ml_commit(ml_commit),
        .ml_file(ml_file), .idle(idle),
        .dbg_start(dbg_start), .dbg_retire(dbg_retire), .dbg_pc(dbg_pc), .dbg_ir(dbg_ir),
        .dbg_wp(dbg_wp), .dbg_st(dbg_st));

    // ---------------- mapper ----------------
    wire [20:0] pa;
    wire        perr, tpcs;
    reg         men_we, men_d;
    wire        map_en;
    wire [15:0] map_rd;

    mapper u_map (
        .clk(clk), .rst(rst), .la(m_la), .mf(m_map), .pa(pa), .err(perr), .tpcs(tpcs),
        .men_we(men_we), .men_d(men_d), .map_en(map_en),
        .ld_we(ml_we), .ld_idx(ml_idx), .ld_data(ml_data),
        .ld_commit(ml_commit), .ld_file(ml_file),
        .rd_file(2'd0), .rd_idx(3'd0), .rd_data(map_rd));

    // Shadow mapper for the trace: same loads, translates workspace addresses.
    reg  [15:0] sh_la;
    wire [20:0] sh_pa;
    wire        sh_err, sh_tpcs;
    wire [15:0] sh_rd;
    mapper u_shadow (
        .clk(clk), .rst(rst), .la(sh_la), .mf({1'b0, dbg_st[7]}), .pa(sh_pa), .err(sh_err),
        .tpcs(sh_tpcs), .men_we(men_we), .men_d(men_d), .map_en(),
        .ld_we(ml_we), .ld_idx(ml_idx), .ld_data(ml_data),
        .ld_commit(ml_commit), .ld_file(ml_file),
        .rd_file(2'd0), .rd_idx(3'd0), .rd_data(sh_rd));

    // ---------------- memsys, SRAM ----------------
    wire        tl_timeout;
    wire        d_req, d_we;
    wire [8:0]  d_wa;
    wire [15:0] d_wdata;
    reg         d_ack;
    wire [18:0] sram_a;
    wire [7:0]  sram_d_o, sram_dq;
    wire        sram_d_oe, sram_ce_n, sram_oe_n, sram_we_n;

    memsys #(.SRAM_WAIT(SRAM_WAIT)) u_ms (
        .clk(clk), .rst(rst),
        .m_req(m_req), .m_we(m_we), .m_wdata(m_wdata), .pa(pa), .perr(perr),
        .m_rdata(m_rdata), .m_ack(m_ack), .m_err(m_err), .m_tlto(m_tlto),
        .tl_timeout(tl_timeout),
        .d_req(d_req), .d_we(d_we), .d_wa(d_wa), .d_wdata(d_wdata),
        .d_rdata(16'h0000), .d_ack(d_ack),
        .sram_a(sram_a), .sram_d_o(sram_d_o), .sram_d_i(sram_dq), .sram_d_oe(sram_d_oe),
        .sram_ce_n(sram_ce_n), .sram_oe_n(sram_oe_n), .sram_we_n(sram_we_n));

    assign sram_dq = sram_d_oe ? sram_d_o : 8'hzz;
    sram8 u_ram (.a(sram_a), .dq(sram_dq), .ce_n(sram_ce_n), .oe_n(sram_oe_n),
                 .we_n(sram_we_n), .bus_ext(sram_d_oe));

    always @(posedge clk) d_ack <= d_req && !d_ack;     // empty device window

    // Physical word read for the trace and the dump (no side effects).
    function [15:0] pread;
        input [20:0] p;
        begin
            if (p[20:19] == 2'b00)
                pread = {u_ram.mem[{p[18:1], 1'b0}], u_ram.mem[{p[18:1], 1'b1}]};
            else if (p[20:10] == 11'h7FF)
                pread = u_ms.rom[p[9:1]];
            else
                pread = 16'h0000;
        end
    endfunction

    // ---------------- CRU model ----------------
    reg [15:0] lights;
    integer    k;
    reg [14:0] ba;

    function cru_rd_bit;
        input [14:0] a;
        begin
            cru_rd_bit = 1'b0;
            if (a >= 15'h0FE0 && a <= 15'h0FEF)          // error register >1FC0
                cru_rd_bit = errbits[a - 15'h0FE0];
            else if (a == 15'h0FD3)                      // map enable >1FA0 bit 3
                cru_rd_bit = map_en;
            else if (a >= 15'h3FF0 && a <= 15'h3FFF)     // metaregister >7FE0
                cru_rd_bit = metareg[a - 15'h3FF0];
        end
    endfunction

    always @(posedge clk) begin
        c_ack  <= 1'b0;
        men_we <= 1'b0;
        if (rst) begin
            errbits <= 16'h0002;                         // 10A CPU ID
            metareg <= 16'h0000;
            lights  <= 16'h0000;
        end else begin
            if (err_privop) errbits[14] <= 1'b1;
            if (err_illop)  errbits[13] <= 1'b1;
            if (err_map)    errbits[11] <= 1'b1;
            if (err_af)     errbits[4]  <= 1'b1;
            if (tl_timeout) errbits[15] <= 1'b1;
            if (c_req && !c_ack) begin
                c_ack <= 1'b1;
                c_rdata = 16'h0000;
                for (k = 0; k < 16; k = k + 1) begin
                    if (k < c_cnt) begin
                        ba = c_addr + k;
                        if (c_we) begin
                            if (ba >= 15'h0FE4 && ba <= 15'h0FEF && !c_wdata[k])
                                errbits[ba - 15'h0FE0] <= 1'b0;          // SBZ clears an error bit
                            else if (ba == 15'h0FD3) begin
                                men_we <= 1'b1; men_d <= c_wdata[k];     // map enable
                            end else if (ba == 15'h0FD4 && c_wdata[k])
                                errbits[11] <= 1'b0;                     // clear mapping error
                            else if (ba >= 15'h0FF0 && ba <= 15'h0FFF)
                                lights[ba - 15'h0FF0] <= c_wdata[k];     // panel
                            else if (ba >= 15'h3FF0 && ba <= 15'h3FFF)
                                metareg[ba - 15'h3FF0] <= c_wdata[k];
                        end else
                            c_rdata[k] = cru_rd_bit(ba);
                    end
                end
            end
        end
    end

    // ---------------- trace ----------------
    integer tf, i;
    reg     trace_on;
    reg [15:0] rv;

    always @(negedge clk) begin
        if (!rst && dbg_start && trace_on) begin
            $fwrite(tf, "%04X %04X %04X %04X", dbg_pc, dbg_wp, dbg_st, dbg_ir);
            for (i = 0; i < 16; i = i + 1) begin
                sh_la = dbg_wp + 2 * i;
                #0.1;
                rv = sh_err ? 16'hXXXX : pread(sh_pa);
                $fwrite(tf, " %04X", rv);
            end
            $fwrite(tf, "\n");
        end
    end

    // ---------------- run ----------------
    reg [1023:0] fname;
    integer cycles, maxcycles, insts, dumplo, dumpwords, df;
    reg [15:0] ramimg [0:262143];

    initial begin
        #1;                                     // after the models' own initial blocks
        if ($value$plusargs("rom=%s", fname))
            $readmemh(fname, u_ms.rom);
        if ($value$plusargs("ram=%s", fname)) begin
            for (i = 0; i < 262144; i = i + 1) ramimg[i] = 16'hxxxx;
            $readmemh(fname, ramimg);
            for (i = 0; i < 262144; i = i + 1)
                if (^ramimg[i] !== 1'bx) begin
                    u_ram.mem[2 * i]     = ramimg[i][15:8];
                    u_ram.mem[2 * i + 1] = ramimg[i][7:0];
                end
        end
        trace_on = 0;
        if ($value$plusargs("trace=%s", fname)) begin
            tf = $fopen(fname, "w");
            trace_on = 1;
        end
        if (!$value$plusargs("maxcycles=%d", maxcycles)) maxcycles = 2000000;
        if (!$value$plusargs("dumplo=%h", dumplo)) dumplo = 0;
        if (!$value$plusargs("dumpwords=%d", dumpwords)) dumpwords = 0;
        men_d = 0;
        sh_la = 0;
        c_rdata = 0;
        c_ack = 0;
        cycles = 0;
        insts = 0;
        repeat (5) @(posedge clk);
        rst = 0;
        while (cycles < maxcycles && !(idle && u_core.st[3:0] == 4'd0)) begin
            @(posedge clk);
            cycles = cycles + 1;
            if (dbg_retire) insts = insts + 1;
        end
        if (trace_on) $fclose(tf);
        if (dumpwords > 0 && $value$plusargs("dump=%s", fname)) begin
            df = $fopen(fname, "w");
            for (i = 0; i < dumpwords; i = i + 1)
                $fwrite(df, "%04X %04X\n", dumplo + 2 * i, pread(dumplo + 2 * i));
            $fclose(df);
        end
        $display("tb_core: %0d instructions, %0d cycles, %s, PC=%04X WP=%04X ST=%04X lights=%04X err=%04X",
                 insts, cycles, (cycles >= maxcycles) ? "TIMEOUT" : "IDLE",
                 u_core.pc, u_core.wp, u_core.st, lights, errbits);
        if (u_ram.violations != 0)
            $display("tb_core: %0d SRAM timing violations", u_ram.violations);
        $finish;
    end

endmodule

`default_nettype wire
