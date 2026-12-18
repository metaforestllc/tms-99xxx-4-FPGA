`timescale 1ns / 1ps
`default_nettype none
// tb_core.v - core testbench (rtl1-core-spec §14 steps 2 and 3).
//
// The core, the 990 segment mapper and memsys: 512 KB SRAM through sram16 on
// a behavioural 512K x 8 SRAM model (sram8), the boot ROM, an empty TPCS
// device window (reads 0), and TILINE timeout for physical addresses with no
// memory. SRAM_WAIT (parameter, -P on the iverilog line) sets the clocks per
// SRAM byte cycle; the clock is 100 MHz.
// CRU: crusys (error register >1FC0, map control >1FA0, front panel >1FE0,
// setup register >7FA0, core ID >7FC0, metaregister >7FE0, external
// instructions; PERS_OK sets the personality codes accepted, 990/10A, /12,
// /10 and 99115A by default). Interrupts: intctl, irqroute with the levels of the
// active personality, rtclock (RTC_DIV clocks per tick), and a test device
// (simulation only) at CRU >0C00: writing bit n (1-15) sets or clears a
// held request on level n; reading returns the requests; LDCR 16 at >0C40
// sets a delay and SBO n at >0C20 raises level n that many clocks later. Console: the
// console module (tms9902 at CRU >1700 with the 10A latch >1740, or the
// TTY/EIA interface at CRU >0000, by personality), with a byte-level stand-in for
// the UART bridge: each transmitted character takes TX_CLKS clocks and is
// written to +conout; characters from +conin are offered whenever the 9902's
// receive buffer is free, RX_GAP clocks apart.
//
// Plusargs:
//   +rom=FILE      $readmemh image (one word per line) for the boot ROM (>1FFC00)
//   +flash=FILE    $readmemh image (bytes) for the flash model at the start;
//   +flashout=FILE ... and its contents written at the end (64 KB; the
//                  model's addresses wrap, so >3FE000 is byte >E000)
//   +bios=FILE     $readmemh image (3584 words) for the BIOS overlay (§10.8);
//                  the overlay is then on at reset, so the run starts in the BIOS
//   +ram=FILE      optional $readmemh image (words) loaded into SRAM at >000000
//   +trace=FILE    per-instruction trace: PC WP ST IR R0-R15 before each instruction
//   +dump=FILE     memory dump at the end: +dumplo=ADDR +dumpwords=N (logical = physical)
//   +maxcycles=N   stop after N clocks (default 2,000,000)
//   +stoppc=ADDR   also stop when an instruction at ADDR (hex) starts
//   +nmi_at=N      pulse the NMI input for one clock at cycle N
//   +conin=FILE    console input bytes; +conin_at=N first offered at cycle N
//   +conout=FILE   console output bytes
//   +txclks=N      clocks per transmitted character (default 200)
//   +rxgap=N       clocks between received characters (default 300); the
//                  next is offered only when the 9902's rx_ready is high
//                  (RBRL clear and the last character read, decision 54),
//                  as the console bridge's receive FIFO does
// The run ends when the core is idle with interrupt mask 0 (as sim990 stops).

module tb_core #(
    parameter integer SRAM_WAIT = 1,
    parameter integer RTC_DIV   = 2000,
    parameter integer RX_HOLD   = 100000,   // 9902: unread character released after this
    parameter integer MEM_KB    = 0,        // memsys: 0 SRAM, else block RAM main memory
    parameter [7:0]   PERS_OK   = 8'h17,    // crusys: personality codes accepted (0-2, 4)
    parameter integer ISA12     = 1,        // core: 990/12 instruction set (decision 66)
    parameter integer FPU       = 1         // core: floating point (0: the T20 image, spec §17.35)
);

    reg clk = 0;
    reg rst = 1;
    always #5 clk = ~clk;

    reg  ovl_init = 1'b0;                // set by +bios
    reg  [2:0] pers_init = 3'd0;         // +pers=N: personality code at hard reset
    wire [2:0] pers;                     // crusys: active personality code
    wire ovl;

    // ---------------- core ----------------
    wire        m_req, m_we, m_byte;
    wire [15:0] m_la, m_wdata;
    wire [3:0]  m_kind;
    wire [1:0]  m_map;
    wire [4:0]  m_ph;
    wire [15:0] m_rdata;
    wire        m_ack, m_err, m_tlto;
    wire        c_req, c_we, c_priv;
    wire [14:0] c_addr;
    wire [4:0]  c_cnt;
    wire [15:0] c_wdata;
    wire [15:0] c_rdata;
    wire        c_ack;
    wire        irq_ack, nmi_ack, restart;
    wire [3:0]  irq_ack_lvl;
    wire        err_privop, err_illop, err_map, err_af, err_so;
    wire        ml_we, ml_commit, ml_dw;
    wire [15:0] map_rd;                 // mapper readback (99115A parallel STCR)
    wire [2:0]  ml_idx;
    wire [15:0] ml_data;
    wire [1:0]  ml_file;
    wire        idle;
    wire [3:0]  irq_lvl;
    wire        irq_pend, nmi_pend;
    wire        dbg_start, dbg_retire;
    wire [15:0] dbg_pc, dbg_ir, dbg_wp, dbg_st;

    wire [15:0] errbits;                // error register, value bit n = CRU bit >1FC0 + 2n
    wire [15:0] metareg, lights;
    wire        err_irq;

    core #(.ISA12(ISA12), .FPU(FPU)) u_core (
        .clk(clk), .rst(rst),
        .m_req(m_req), .m_we(m_we), .m_byte(m_byte), .m_la(m_la), .m_wdata(m_wdata),
        .m_kind(m_kind), .m_map(m_map), .m_ph(m_ph), .m_ldx(m_ldx), .m_rdata(m_rdata), .m_ack(m_ack), .m_err(m_err),
        .m_tlto(m_tlto), .c_req(c_req), .c_we(c_we), .c_addr(c_addr), .c_cnt(c_cnt), .c_wdata(c_wdata),
        .c_priv(c_priv), .c_rdata(c_rdata), .c_ack(c_ack),
        .irq_lvl(irq_lvl), .irq_pend(irq_pend), .nmi_pend(nmi_pend),
        .irq_ack(irq_ack), .irq_ack_lvl(irq_ack_lvl), .nmi_ack(nmi_ack), .restart(restart), .err_irq(err_irq),
        .err_privop(err_privop), .err_illop(err_illop), .err_map(err_map), .err_af(err_af), .err_so(err_so),
        .meta_cruin990(metareg[0]), .isa12(pers == 3'd1), .isa10(pers == 3'd2), .isa99(pers == 3'd4), .p610(c4 && s99_map == 2'd1), .rf_on(s99_xm[4]),
        .ms_on(mst_on), .ms_req(mst_req), .ms_we(mst_we), .ms_a(mst_a), .ms_wd(mst_wd),
        .ms_rdata(mst_rdata), .ms_ack(mst_ack),
        .ml_we(ml_we), .ml_idx(ml_idx), .ml_data(ml_data), .ml_commit(ml_commit),
        .ml_dw(ml_dw), .ml_rdata(map_rd),
        .ml_file(ml_file), .ml_hi(ml_hi), .idle(idle),
        .dbg_start(dbg_start), .dbg_retire(dbg_retire), .dbg_pc(dbg_pc), .dbg_ir(dbg_ir),
        .dbg_wp(dbg_wp), .dbg_st(dbg_st));

    // ---------------- mapper ----------------
    wire [20:0] pa;
    wire        perr, tpcs;
    wire        men_we, men_d;
    wire        map_en;
    wire [1:0]  s99_map;                // crusys: 99115A mapper setting (decision 73)
    wire [4:0]  s99_xm;                 // crusys: its options {RST, MSV, LDI, IDS, PROT} (decisions 83, 85)
                                        // ifetch: kinds IAQ (0) and IOP (1); vec: INTA (6), rtl/core_kinds.vh
    wire        m_ldx, ml_hi;           // core: an LDS/LDD operand access; the 610 fault registers
    // Macrostore (decision 77): the core's port to the RAM in crusys
    wire        mst_on, mst_req, mst_we, mst_ack;
    wire [15:0] mst_a, mst_wd, mst_rdata;
    wire        c4 = (ISA12 != 0) && (pers == 3'd4);   // the 99115A (decisions 74, 75)
    wire        dq_req, dq_we;          // crusys: the disk's registers under code 4
    wire [2:0]  dq_wa;
    wire [15:0] dq_wdata;
    wire        ms_req, ms_we;          // memsys: the >F800 device page
    wire [8:0]  ms_wa;
    wire [15:0] ms_wdata;

    mapper #(.PHYS(ISA12)) u_map (
        .clk(clk), .rst(rst), .la(m_la), .mf(m_map), .ph(m_ph), .pa(pa), .err(perr), .tpcs(tpcs),
        .men_we(men_we), .men_d(men_d), .map_en(map_en), .nomap(s99_map == 2'd2), .nowin(c4), .p610(c4 && s99_map == 2'd1),
        .xm(s99_xm[3:0]), .vec(m_kind == 4'd6), .acc(m_req), .we(m_we), .ifetch(m_kind[3:1] == 3'd0), .ldx(m_ldx),
        .ld_we(ml_we), .ld_idx(ml_idx), .ld_data(ml_data),
        .ld_commit(ml_commit), .ld_file(ml_file), .dw_we(ml_dw),
        .rd_file(ml_file), .rd_idx(ml_idx), .rd_hi(ml_hi), .rd_data(map_rd));

    // Shadow mapper for the trace: same loads, translates workspace addresses.
    reg  [15:0] sh_la;
    wire [20:0] sh_pa;
    wire        sh_err, sh_tpcs;
    wire [15:0] sh_rd;
    mapper #(.PHYS(ISA12)) u_shadow (
        .clk(clk), .rst(rst), .la(sh_la), .mf({1'b0, dbg_st[7]}), .ph(5'd0), .pa(sh_pa), .err(sh_err),
        .tpcs(sh_tpcs), .men_we(men_we), .men_d(men_d), .map_en(), .nomap(s99_map == 2'd2), .nowin(c4), .p610(c4 && s99_map == 2'd1),
        .xm(s99_xm[3:0]), .vec(1'b0), .acc(1'b0), .we(1'b0), .ifetch(1'b0), .ldx(1'b0),
        .ld_we(ml_we), .ld_idx(ml_idx), .ld_data(ml_data),
        .ld_commit(ml_commit), .ld_file(ml_file), .dw_we(ml_dw),
        .rd_file(2'd0), .rd_idx(3'd0), .rd_hi(1'b0), .rd_data(sh_rd));

    wire xi_idle, xi_rset, xi_ckon, xi_ckof, xi_lrex;   // crusys external instructions

    // ---------------- memsys, SRAM ----------------
    wire        tl_timeout;
    wire        d_req, d_we;
    wire [8:0]  d_wa;
    wire [15:0] d_wdata;
    wire [15:0] d_rdata;
    wire        d_ack, d_nodev;
    wire        dma_req, dma_we, dma_ack, dma_tlto;
    wire [23:0] dma_pa;
    wire [15:0] dma_wdata, dma_rdata;
    wire [18:0] sram_a;
    wire [7:0]  sram_d_o, sram_dq;
    wire        sram_d_oe, sram_ce_n, sram_oe_n, sram_we_n;

    memsys #(.SRAM_WAIT(SRAM_WAIT), .MEM_KB(MEM_KB)) u_ms (
        .clk(clk), .rst(rst), .ovl(ovl), .nodev(c4),
        .m_req(m_req), .m_we(m_we), .m_lock(m_kind == 4'd3), .m_ws(m_kind == 4'd5 || m_kind == 4'd7), .m_wdata(m_wdata),
        .pa(pa), .perr(perr),
        .m_rdata(m_rdata), .m_ack(m_ack), .m_err(m_err), .m_tlto(m_tlto),
        .tl_timeout(tl_timeout),
        .x_req(dma_req), .x_we(dma_we), .x_pa(dma_pa), .x_wdata(dma_wdata),
        .x_rdata(dma_rdata), .x_ack(dma_ack), .x_tlto(dma_tlto),
        .d_req(ms_req), .d_we(ms_we), .d_wa(ms_wa), .d_wdata(ms_wdata),
        .d_rdata(d_rdata), .d_ack(d_ack), .d_nodev(d_nodev),
        .sram_a(sram_a), .sram_d_o(sram_d_o), .sram_d_i(sram_dq), .sram_d_oe(sram_d_oe),
        .sram_ce_n(sram_ce_n), .sram_oe_n(sram_oe_n), .sram_we_n(sram_we_n), .wc_hitp());

`ifdef VERILATOR
    // the build for Verilator (sim/Makefile, vl targets): untimed two-state SRAM
    sram8_fast u_ram (.clk(clk), .a(sram_a), .d_i(sram_d_o), .d_o(sram_dq),
                      .ce_n(sram_ce_n), .oe_n(sram_oe_n), .we_n(sram_we_n));
`else
    assign sram_dq = sram_d_oe ? sram_d_o : 8'hzz;
    sram8 u_ram (.a(sram_a), .dq(sram_dq), .ce_n(sram_ce_n), .oe_n(sram_oe_n),
                 .we_n(sram_we_n), .bus_ext(sram_d_oe));
`endif

    // ---------------- disk controller and image ----------------
    wire        g_ok;
    wire [10:0] g_cyls;
    wire [4:0]  g_heads;
    wire [7:0]  g_spt;
    wire [9:0]  g_ovh;
    wire        g_blk;               // a block volume: 512-byte blocks (decision 80)
    wire        b_req, b_we, b_rvalid, b_rready, b_wvalid, b_wready, b_done, b_err;
    wire [31:0] b_lba;
    wire [15:0] b_rdata, b_wdata;
    wire        dsk_irq;
    // one requester at a time: memsys never decodes the page under code 4,
    // crusys only requests under code 4
    assign d_req   = ms_req | dq_req;
    assign d_we    = dq_req ? dq_we : ms_we;
    assign d_wa    = dq_req ? {6'd0, dq_wa} : ms_wa;
    assign d_wdata = dq_req ? dq_wdata : ms_wdata;

    disk u_dsk (
        .clk(clk), .rst(rst), .rst_io(xi_rset), .a24(c4),
        .g_ok(g_ok), .g_cyls(g_cyls), .g_heads(g_heads), .g_spt(g_spt), .g_ovh(g_ovh), .g_blk(g_blk),
        .d_req(d_req), .d_we(d_we), .d_wa(d_wa), .d_wdata(d_wdata),
        .d_rdata(d_rdata), .d_ack(d_ack), .d_nodev(d_nodev),
        .x_req(dma_req), .x_we(dma_we), .x_pa(dma_pa), .x_wdata(dma_wdata),
        .x_rdata(dma_rdata), .x_ack(dma_ack),
        .b_req(b_req), .b_we(b_we), .b_lba(b_lba), .b_rvalid(b_rvalid), .b_rdata(b_rdata),
        .b_rready(b_rready), .b_wvalid(b_wvalid), .b_wdata(b_wdata), .b_wready(b_wready),
        .b_done(b_done), .b_err(b_err), .irq(dsk_irq));
    blkimg u_img (
        .clk(clk), .g_ok(g_ok), .g_cyls(g_cyls), .g_heads(g_heads), .g_spt(g_spt), .g_ovh(g_ovh), .g_blk(g_blk),
        .b_req(b_req), .b_we(b_we), .b_lba(b_lba), .b_rvalid(b_rvalid), .b_rdata(b_rdata),
        .b_rready(b_rready), .b_wvalid(b_wvalid), .b_wdata(b_wdata), .b_wready(b_wready),
        .b_done(b_done), .b_err(b_err));

    // Main memory backdoor: the SRAM model, or memsys's block RAM (MEM_KB).
    generate if (MEM_KB != 0) begin : g_mem
        function [15:0] rd;
            input [17:0] w;
            rd = (w < MEM_KB * 512) ? u_ms.g_bram.bram[w] : 16'h0000;
        endfunction
        task wr;
            input [17:0] w;
            input [15:0] d;
            if (w < MEM_KB * 512) u_ms.g_bram.bram[w] = d;
        endtask
    end else begin : g_mem
        function [15:0] rd;
            input [17:0] w;
            rd = {u_ram.mem[{w, 1'b0}], u_ram.mem[{w, 1'b1}]};
        endfunction
        task wr;
            input [17:0] w;
            input [15:0] d;
            begin
                u_ram.mem[{w, 1'b0}] = d[15:8];
                u_ram.mem[{w, 1'b1}] = d[7:0];
            end
        endtask
    end endgenerate

    // Physical word read for the trace and the dump (no side effects).
    function [15:0] pread;
        input [20:0] p;
        begin
            if (ovl && p[20:13] == 8'h07 && p[12:11] != 2'b11)
                pread = u_ms.bios[p[12:1]];
            else if (p[20:19] == 2'b00)
                pread = g_mem.rd(p[18:1]);
            else if (p[20:10] == 11'h7FF)
                pread = ovl ? u_ms.bios[{3'b110, p[9:1]}] : u_ms.rom[p[9:1]];
            else
                pread = 16'h0000;
        end
    endfunction

    // ---------------- CRU ----------------
    wire wb_we, wb_d;
    wire [14:0] wb_addr;

    wire        cru_rd;                     // crusys: a CRU read samples now
    wire        eia_sel;
    wire [3:0]  clk_lvl, con_lvl, dsk_lvl;
    crusys #(.PERS_OK(PERS_OK)) u_cru (
        .clk(clk), .rst(rst),
        .c_req(c_req), .c_we(c_we), .c_addr(c_addr), .c_cnt(c_cnt), .c_wdata(c_wdata),
        .c_priv(c_priv), .c_rdata(c_rdata), .c_ack(c_ack),
        .err_privop(err_privop), .err_illop(err_illop), .err_map(err_map), .err_af(err_af), .err_so(err_so),
        .err_tlto(tl_timeout), .err_irq(err_irq), .errbits(errbits),
        .men_we(men_we), .men_d(men_d), .map_en(map_en),
        .panel_lights(lights), .meta(metareg),
        .restart(restart), .ovl_init(ovl_init), .pers_init(pers_init), .ovl(ovl), .pers(pers), .eia_sel(eia_sel), .s99_map(s99_map), .s99_xm(s99_xm),
        .ms_req(mst_req), .ms_we(mst_we), .ms_a(mst_a), .ms_wd(mst_wd), .ms_rdata(mst_rdata),
        .ms_ack(mst_ack), .ms_on(mst_on),
        .dq_req(dq_req), .dq_we(dq_we), .dq_wa(dq_wa), .dq_wdata(dq_wdata),
        .dq_rdata(d_rdata), .dq_ack(d_ack),
        .clk_lvl(clk_lvl), .con_lvl(con_lvl), .dsk_lvl(dsk_lvl),
        .xi_idle(xi_idle), .xi_rset(xi_rset), .xi_ckon(xi_ckon), .xi_ckof(xi_ckof),
        .xi_lrex(xi_lrex),
        .wb_we(wb_we), .wb_addr(wb_addr), .wb_d(wb_d), .x_rdata(x_rdata), .rd_stb(cru_rd));

    // ---------------- interrupts ----------------
    reg  [15:1] testreq;                // test device, CRU >0C00 (bits >0600->060F)
    wire        rtc_req, rtc_en;
    reg         nmi_in;
    wire [15:0] x_rdata, x_rdata_t, x_rdata_c, x_rdata_f;
    assign x_rdata = x_rdata_t | x_rdata_c | x_rdata_f;

    // read: the field from c_addr, bit k = CRU bit c_addr + k
    genvar g;
    generate
        for (g = 0; g < 16; g = g + 1) begin : xr
            wire [14:0] ba = c_addr + g;
            assign x_rdata_t[g] = (ba[14:4] == 11'h060 && ba[3:0] != 4'd0) ? testreq[ba[3:0]] : 1'b0;
        end
    endgenerate

    // Delayed requests (990/12 string interrupts): LDCR 16 at >0C40 sets
    // the delay in clocks; SBO n at >0C20 raises level n that many clocks
    // later (as a held request at >0C00).
    reg  [15:1] testarm;
    reg  [15:0] testdly, testcnt;
    always @(posedge clk)
        if (rst) begin
            testreq <= 15'd0;
            testarm <= 15'd0;
            testdly <= 16'd0;
            testcnt <= 16'd0;
        end else begin
            if (testcnt != 16'd0) begin
                testcnt <= testcnt - 16'd1;
                if (testcnt == 16'd1) begin
                    testreq <= testreq | testarm;
                    testarm <= 15'd0;
                end
            end
            if (wb_we && wb_addr[14:4] == 11'h060 && wb_addr[3:0] != 4'd0)
                testreq[wb_addr[3:0]] <= wb_d;
            if (wb_we && wb_addr[14:4] == 11'h062)
                testdly[wb_addr[3:0]] <= wb_d;
            if (wb_we && wb_addr[14:4] == 11'h061 && wb_addr[3:0] != 4'd0 && wb_d) begin
                testarm[wb_addr[3:0]] <= 1'b1;
                testcnt <= testdly;
            end
        end

    // ---------------- configuration flash (CRU >7F80) and the flash model ----------------
    wire spi_sck, spi_cs_n, spi_mosi, spi_miso;
    spiflash #(.HALF(2)) u_flash (
        .clk(clk), .rst(rst),
        .wb_we(wb_we), .wb_addr(wb_addr), .wb_d(wb_d), .c_addr(c_addr), .x_rdata(x_rdata_f),
        .sck(spi_sck), .cs_n(spi_cs_n), .mosi(spi_mosi), .miso(spi_miso));
    spiflash_mx #(.SIZE(65536), .BUSY_CLKS(30000)) u_flashmem (
        .clk(clk), .sck(spi_sck), .cs_n(spi_cs_n), .mosi(spi_mosi), .miso(spi_miso));

    rtclock #(.DIV(RTC_DIV)) u_rtc (
        .clk(clk), .rst(rst), .level(clk_lvl), .ckon(xi_ckon), .ckof(xi_ckof), .rset(xi_rset),
        .irq_ack(irq_ack), .irq_ack_lvl(irq_ack_lvl), .req(rtc_req), .enabled(rtc_en));

    // ---------------- console: tms9902 or EIA, and a byte-level bridge ----------------
    wire       tty_irq, eia_irq, con_tx_valid, con_rx_ready;
    wire [7:0] con_tx_byte;
    reg        con_tx_ready, con_rx_valid;
    reg  [7:0] con_rx_byte;

    console #(.TIM_UNIT(64), .RX_HOLD(RX_HOLD)) u_con (
        .clk(clk), .rst(rst), .rst_io(xi_rset), .eia_sel(eia_sel),
        .wb_we(wb_we), .wb_addr(wb_addr), .wb_d(wb_d), .c_addr(c_addr), .rd_stb(cru_rd), .rd_cnt(c_cnt), .x_rdata(x_rdata_c),
        .tty_irq(tty_irq), .eia_irq(eia_irq),
        .tx_valid(con_tx_valid), .tx_byte(con_tx_byte), .tx_ready(con_tx_ready),
        .rx_valid(con_rx_valid), .rx_byte(con_rx_byte), .rx_ready(con_rx_ready));

    integer    txbusy, rxwait, txclks, rxgap, conin_at, conin_n, conin_i, cof, cif, ch, ncon_out;
    reg [127:0] con_tail = 0;                 // last 16 characters transmitted
    reg [127:0] stopstr, stopmask;          // +stopstr=: stop when the output ends with it
    reg [63:0]  progress;                   // +progress=N: a status line every N cycles
    integer     k;
    reg [15:0]  pcring [0:15];              // last 16 instruction addresses
    reg [3:0]   pcr_i;
    reg [7:0]  conin [0:65535];
    reg [63:0] con_cnt = 0;                 // characters out, in step with con_tail

    // +script=FILE: console dialogue (sim/m4_rtl.py writes it). Hex, one byte
    // per line, as records:
    //   01 L b1..bL   wait until the output since this step began is at least
    //                 L characters and ends with b1..bL (L <= 16)
    //   02 L b1..bL   send b1..bL (queued behind any earlier input)
    //   03            stop the run (reported as SCRIPT)
    //   00            end of the script; the run goes on
    // +scrstall=N: stop (SCRSTALL) if one wait lasts more than N clocks.
    reg [7:0]   scr [0:65535];
    integer     scr_n, sp, scr_step, scr_len, sk;
    reg         scr_wait;
    reg [63:0]  scr_from, scr_wcyc, scrstall;
    reg [127:0] scr_pat, scr_mask;

    always @(posedge clk) begin
        con_rx_valid <= 1'b0;
        if (rst) begin
            con_tx_ready <= 1'b1;
            txbusy = 0;
            rxwait = 0;
        end else begin
            if (con_tx_valid && con_tx_ready) begin
                if (cof != 0) begin
                    $fwrite(cof, "%c", con_tx_byte);
                    $fflush(cof);
                end
                ncon_out = ncon_out + 1;
                con_tail <= {con_tail[119:0], con_tx_byte};   // non-blocking: no race with the run loop
                con_cnt  <= con_cnt + 64'd1;
                con_tx_ready <= 1'b0;
                txbusy = txclks;
            end else if (txbusy > 0) begin
                txbusy = txbusy - 1;
                if (txbusy == 0) con_tx_ready <= 1'b1;
            end
            if (rxwait > 0)
                rxwait = rxwait - 1;
            else if (conin_i < conin_n && cycles >= conin_at && con_rx_ready && !con_rx_valid) begin
                con_rx_valid <= 1'b1;
                con_rx_byte  <= conin[conin_i];
                conin_i = conin_i + 1;
                rxwait = rxgap;
            end
        end
    end

    // intctl: NMI, and the levels of the test device; irqroute: the internal
    // devices' levels by personality, merged with intctl's (spec §10.4)
    wire [3:0] ic_lvl;
    wire       ic_pend;
    intctl u_ic (
        .clk(clk), .rst(rst), .req(testreq), .nmi_in(nmi_in), .nmi_ack(nmi_ack),
        .irq_lvl(ic_lvl), .irq_pend(ic_pend), .nmi_pend(nmi_pend));
    irqroute u_ir (
        .clk(clk), .rst(rst), .eia_sel(eia_sel),
        .clk_req(rtc_req), .clk_lvl(clk_lvl), .tty_req(tty_irq), .eia_req(eia_irq),
        .con_lvl(con_lvl), .dsk_req(dsk_irq), .dsk_lvl(dsk_lvl),
        .ic_lvl(ic_lvl), .ic_pend(ic_pend), .irq_lvl(irq_lvl), .irq_pend(irq_pend));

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
    reg [63:0] cycles, maxcycles, insts;    // 64 bits: V6 runs pass 2^31 clocks
    reg [63:0] idlecyc, reqcyc, nacc;       // clocks in IDLE, clocks with m_req high, memory accesses
    reg [63:0] nwsr, nwsh;                  // workspace reads, and those the cache answered
    integer dumplo, dumpwords, df, stoppc, nmi_at;
    reg [2:0] stopped;                      // 1 stoppc, 2 stopstr, 3 script, 4 script stall
    reg [15:0] ramimg [0:262143];

    initial begin
        #1;                                     // after the models' own initial blocks
        if ($value$plusargs("rom=%s", fname))
            $readmemh(fname, u_ms.rom);
        if ($value$plusargs("flash=%s", fname))
            $readmemh(fname, u_flashmem.mem);
        if ($value$plusargs("pers=%d", i))
            pers_init = i[2:0];
        if ($value$plusargs("bios=%s", fname)) begin
            $readmemh(fname, u_ms.bios);
            ovl_init = 1'b1;
        end
        if ($value$plusargs("ram=%s", fname)) begin
            for (i = 0; i < 262144; i = i + 1) ramimg[i] = 16'hxxxx;
            $readmemh(fname, ramimg);
            for (i = 0; i < 262144; i = i + 1)
                if (^ramimg[i] !== 1'bx)
                    g_mem.wr(i[17:0], ramimg[i]);
        end
        trace_on = 0;
        if ($value$plusargs("trace=%s", fname)) begin
            tf = $fopen(fname, "w");
            trace_on = 1;
        end
        if (!$value$plusargs("maxcycles=%d", maxcycles)) maxcycles = 2000000;
        if (!$value$plusargs("dumplo=%h", dumplo)) dumplo = 0;
        if (!$value$plusargs("stoppc=%h", stoppc)) stoppc = -1;
        if (!$value$plusargs("nmi_at=%d", nmi_at)) nmi_at = -1;
        if (!$value$plusargs("txclks=%d", txclks)) txclks = 200;
        if (!$value$plusargs("rxgap=%d", rxgap)) rxgap = 300;
        if (!$value$plusargs("conin_at=%d", conin_at)) conin_at = 0;
        if ($value$plusargs("disk=%s", fname)) u_img.open(fname);
        cof = 0;
        if ($value$plusargs("conout=%s", fname)) cof = $fopen(fname, "wb");
        conin_n = 0; conin_i = 0; ncon_out = 0;
        if ($value$plusargs("conin=%s", fname)) begin
            cif = $fopen(fname, "rb");
            ch = $fgetc(cif);
            while (ch >= 0 && conin_n < 65536) begin
                conin[conin_n] = ch;
                conin_n = conin_n + 1;
                ch = $fgetc(cif);
            end
            $fclose(cif);
        end
        scr_n = 0; sp = 0; scr_step = 0; scr_wait = 0; scr_len = 0; scr_from = 0;
        scr_pat = 0; scr_mask = 0; scr_wcyc = 0;
        if (!$value$plusargs("scrstall=%d", scrstall)) scrstall = 0;
        if ($value$plusargs("script=%s", fname)) begin
            for (sk = 0; sk < 65536; sk = sk + 1) scr[sk] = 8'h00;
            $readmemh(fname, scr);
            scr_n = 65536;
        end
        nmi_in = 0;
        stopped = 0;
        stopstr = 0;
        stopmask = 0;
        if ($value$plusargs("stopstr=%s", stopstr))
            for (k = 0; k < 16; k = k + 1)
                if (stopstr[8 * k +: 8] != 8'h00) stopmask[8 * k +: 8] = 8'hFF;
        if (!$value$plusargs("progress=%d", progress)) progress = 0;
        pcr_i = 0;
        for (k = 0; k < 16; k = k + 1) pcring[k] = 16'h0000;
        if (!$value$plusargs("dumpwords=%d", dumpwords)) dumpwords = 0;
        sh_la = 0;
        cycles = 0;
        insts = 0;
        idlecyc = 0; reqcyc = 0; nacc = 0; nwsr = 0; nwsh = 0;
        repeat (5) @(posedge clk);
        rst = 0;
        while (cycles < maxcycles && !stopped && !(idle && u_core.st[3:0] == 4'd0)) begin
            @(posedge clk);
            cycles = cycles + 1;
            if (dbg_retire) insts = insts + 1;
            if (idle) idlecyc = idlecyc + 1;
            if (m_req) reqcyc = reqcyc + 1;
            if (m_ack) nacc = nacc + 1;
            if (m_ack && !m_we && m_kind == 4'd5) nwsr = nwsr + 1;
            if (u_ms.state == 3'd6 && u_ms.wc_hit) nwsh = nwsh + 1;
            nmi_in = (nmi_at >= 0 && cycles == nmi_at);
            if (dbg_start && dbg_pc == stoppc[15:0]) stopped = 1;
            if (dbg_start) begin
                pcring[pcr_i] = dbg_pc;
                pcr_i = pcr_i + 4'd1;
            end
            if (stopmask != 0 && (con_tail & stopmask) == stopstr) stopped = 2;
            // console script: run records until one waits
            if (scr_wait && con_cnt - scr_from >= scr_len && (con_tail & scr_mask) == scr_pat)
                scr_wait = 0;
            if (scr_wait && scrstall > 0 && cycles - scr_wcyc > scrstall) stopped = 4;
            while (!scr_wait && sp < scr_n && scr[sp] != 8'h00 && !stopped) begin
                scr_step = scr_step + 1;
                case (scr[sp])
                    8'h01: begin
                        scr_len = scr[sp + 1];
                        scr_pat = 0; scr_mask = 0;
                        for (sk = 0; sk < scr_len; sk = sk + 1) begin
                            scr_pat[8 * (scr_len - 1 - sk) +: 8]  = scr[sp + 2 + sk];
                            scr_mask[8 * (scr_len - 1 - sk) +: 8] = 8'hFF;
                        end
                        scr_from = con_cnt;
                        scr_wcyc = cycles;
                        scr_wait = 1;
                        sp = sp + 2 + scr_len;
                    end
                    8'h02: begin
                        for (sk = 0; sk < scr[sp + 1]; sk = sk + 1) begin
                            conin[conin_n] = scr[sp + 2 + sk];
                            conin_n = conin_n + 1;
                        end
                        sp = sp + 2 + scr[sp + 1];
                    end
                    8'h03: begin
                        stopped = 3;
                        sp = sp + 1;
                    end
                    default: begin
                        $display("tb_core: bad script record %02X at %0d", scr[sp], sp);
                        sp = scr_n;
                    end
                endcase
            end
            if (progress > 0 && cycles % progress == 0)
                $display("tb_core: @%0d cycles %0d insts PC=%04X WP=%04X ST=%04X err=%04X con=%0d dsk=%0d/%0d step=%0d",
                         cycles, insts, u_core.pc, u_core.wp, u_core.st, errbits, ncon_out,
                         u_img.reads, u_img.writes, scr_step);
            if (progress > 0 && cycles % progress == 0) $fflush();
        end
        if (trace_on) $fclose(tf);
        if (cof != 0) $fclose(cof);
        if (dumpwords > 0 && $value$plusargs("dump=%s", fname)) begin
            df = $fopen(fname, "w");
            for (i = 0; i < dumpwords; i = i + 1)
                $fwrite(df, "%04X %04X\n", dumplo + 2 * i, pread(dumplo + 2 * i));
            $fclose(df);
        end
        $display("tb_core: %0d instructions, %0d cycles, %s, PC=%04X WP=%04X ST=%04X lights=%04X err=%04X",
                 insts, cycles, stopped == 4 ? "SCRSTALL" : stopped == 3 ? "SCRIPT" : stopped == 2 ? "STOPSTR" : stopped ? "STOPPC" : (cycles >= maxcycles) ? "TIMEOUT" : "IDLE",
                 u_core.pc, u_core.wp, u_core.st, lights, errbits);
        $display("tb_core: personality %0d, 99115A setup %0d, options %0d", pers, u_cru.a_s2, u_cru.xm);
        $display("tb_core: speed: %0d cycles in IDLE, %0d with a memory request open, %0d memory accesses, %0d workspace reads, %0d from the cache",
                 idlecyc, reqcyc, nacc, nwsr, nwsh);
        if (conin_n > 0 || ncon_out > 0)
            $display("tb_core: console: %0d characters out, %0d of %0d in", ncon_out, conin_i, conin_n);
        if (scr_n > 0)
            $display("tb_core: script: step %0d%s", scr_step, scr_wait ? ", waiting for output" : "");
        if (u_img.g_ok)
            $display("tb_core: disk: %0d sectors read, %0d written", u_img.reads, u_img.writes);
        if (u_ram.violations != 0)
            $display("tb_core: %0d SRAM timing violations", u_ram.violations);
        if (u_flashmem.violations != 0)
            $display("tb_core: %0d flash protocol violations", u_flashmem.violations);
        if ($value$plusargs("flashout=%s", fname))
            $writememh(fname, u_flashmem.mem);
        if (progress > 0) begin
            $write("tb_core: last PCs:");
            for (k = 0; k < 16; k = k + 1) $write(" %04X", pcring[pcr_i + k[3:0]]);
            $write("\n");
        end
        $finish;
    end

endmodule

`default_nettype wire
