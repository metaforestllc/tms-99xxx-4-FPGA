`timescale 1ns / 1ps
`default_nettype none
// tms99k_top.v - the RTL 1 system (docs/rtl1-core-spec.md §3): the core, the
// 990 segment mapper, memsys with the SRAM wrapper and the boot ROM, crusys,
// intctl, the real-time clock, the console (the TMS9902 or the TTY/EIA
// interface, by personality) with its UART bridge, and
// the disk controller on an SD card, in SD bus mode (sdbus, 4-bit or 1-bit
// data) or in SPI mode (sdspi), chosen by SD_MODE.
//
// Vendor-neutral: the board wrapper (board/cmoda7/) supplies the clock and
// a synchronous reset, resolves the SRAM data pins and the SD card's CMD and
// DAT0-3 (each an _o/_i/_oe set) and synchronises nothing else: uart_rxd is
// synchronised in con_uart, and the SD inputs are sampled by the SD
// controller on its own card clock schedule. In SPI mode CMD is MOSI, DAT0
// MISO and DAT3 the chip select; DAT1 and DAT2 are not driven.
//
// The same parts as tb/tb_core.v, which keeps its own copy of this wiring
// because it needs the byte-level console, the image-file disk and the
// trace. Interrupt levels come from the active personality's device map
// (crusys, spec §10.4): on the 990/10A real-time clock 5, console 8, disk 13.
//
// Parameters (spec §3.1; the board wrapper computes them from its clock):
//   SRAM_WAIT     clocks per SRAM byte cycle
//   RTC_DIV       clocks per real-time-clock tick (120 Hz on hardware)
//   UART_DIV      clocks per console bit (clock / baud rate)
//   TIM_UNIT      clocks per 9902 interval-timer unit (64 us on a 990/10A)
//   RX_HOLD       9902: clocks before an unread character is released
//   SD_MODE       1: SD bus mode (sdbus), 0: SPI mode (sdspi)
//   SD_SLOW_HALF  card clock half period during card start-up (<= 400 kHz)
//   SD_FAST_HALF  SPI half period afterwards (<= 25 MHz in SPI mode)
//   SD_BUS_HALF   SD bus half period afterwards (>= 2 clocks, <= 25 MHz)
//   SD_PWRUP      clocks to wait after reset before talking to the card
//   SD_BASE       card block of the volume header (decisions 52, 53)
//   BOOTROM_FILE  $readmemh image of the 1 KB boot ROM
//   PERS_OK       personality codes the build accepts (bit n = code n;
//                 spec §10.4). Only the 990/10A until the 990/12 and 990/10
//                 instruction sets exist (decision 64 step 3).

module tms99k_top #(
    parameter integer SRAM_WAIT    = 2,
    parameter integer RTC_DIV      = 833333,     // 100 MHz / 120
    parameter integer UART_DIV     = 868,        // 100 MHz / 115200
    parameter integer TIM_UNIT     = 6400,       // 100 MHz x 64 us
    parameter integer RX_HOLD      = 1048576,
    parameter integer SD_SLOW_HALF = 125,        // 100 MHz / 250 = 400 kHz
    parameter integer SD_FAST_HALF = 5,          // 100 MHz / 10 = 10 MHz
    parameter integer SD_MODE      = 1,          // 1: SD bus mode, 0: SPI mode
    parameter integer SD_BUS_HALF  = 2,          // 100 MHz / 4 = 25 MHz
    parameter integer SD_PWRUP     = 100000,     // 1 ms at 100 MHz
    parameter [31:0]  SD_BASE      = 32'd0,
    parameter         BOOTROM_FILE = "boot10a.hex",
    parameter integer MEM_KB       = 0,         // 0: SRAM; else block RAM main memory (memsys, spec §9.2)
    parameter         BIOS_FILE    = "",         // BIOS overlay image (§10.8); "" none
    parameter integer BIOS_EN      = 0,          // 1: the overlay is on at hard reset
    parameter integer SPI_HALF     = 2,          // flash clock: clk / (2 * SPI_HALF)
    parameter [7:0]   PERS_OK      = 8'h01,
    parameter integer ISA12        = 0,          // 990/12 instruction set in the core (decision 66)
    parameter integer FPU          = 1           // floating point with ISA12; 0: none (T20 image, spec §17.35)
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        nmi_in,          // LOAD (front-panel NMI), rising edge
    // SRAM, 512K x 8
    output wire [18:0] sram_a,
    output wire [7:0]  sram_d_o,
    input  wire [7:0]  sram_d_i,
    output wire        sram_d_oe,
    output wire        sram_ce_n,
    output wire        sram_oe_n,
    output wire        sram_we_n,
    // console, 8N1
    output wire        uart_txd,
    input  wire        uart_rxd,
    // SD card: clock, CMD and DAT0-3 (lines with pull-ups on the board)
    output wire        sd_clk,
    output wire        sd_cmd_o,
    output wire        sd_cmd_oe,
    input  wire        sd_cmd_i,
    output wire [3:0]  sd_dat_o,
    output wire [3:0]  sd_dat_oe,
    input  wire [3:0]  sd_dat_i,
    // configuration flash (spiflash, CRU >7F80; spec §10.7)
    output wire        spi_sck,
    output wire        spi_cs_n,
    output wire        spi_mosi,
    input  wire        spi_miso,
    // status for lights
    output wire [15:0] lights,          // front panel >1FE0
    output wire        cpu_idle,
    output wire        sd_ready,
    output wire        sd_failed,
    output wire        sd_volume,       // a valid volume header was read
    output wire        sd_wide,         // SD bus mode with 4 data lines
    output wire        disk_busy,       // a block request is in progress
    output wire        disk_write,      // ... and it is a write
    output wire        con_rx_ovf,      // pulse: console FIFO overflow
    output wire        con_rx_ferr,     // pulse: console framing error
    // debug, for the board's instruction timing build (cmoda7_top PERF)
    output wire        dbg_start,       // one clock per instruction, at its decode
    output wire [15:0] dbg_pc,          // ... its address
    output wire [15:0] dbg_ir,          // ... its opcode word
    output wire        dbg_mack,        // the core's memory access completes
    output wire        dbg_wshit        // a workspace read answered by the cache
);

    // ---------------- reset ----------------
    // Everything but sdspi stays in reset until sdspi has started the card
    // and read the volume header (ready), or has given up (failed). The boot
    // ROM's first disk command (restore, then a wait for attention) would
    // otherwise meet a unit that isn't there yet and wait for ever. Like a
    // drive spinning up before the CPU starts. Claude's proposal.
    wire srst = rst || !(sd_ready || sd_failed);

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
    wire [3:0]  irq_lvl;
    wire        irq_pend, nmi_pend;
    wire        dbg_retire;
    wire [15:0] dbg_wp, dbg_st;
    wire [15:0] errbits;
    wire [15:0] metareg;
    wire [2:0]  pers;               // crusys: active personality code
    wire        err_irq;

    core #(.ISA12(ISA12), .FPU(FPU)) u_core (
        .clk(clk), .rst(srst),
        .m_req(m_req), .m_we(m_we), .m_byte(m_byte), .m_la(m_la), .m_wdata(m_wdata),
        .m_kind(m_kind), .m_map(m_map), .m_ph(m_ph), .m_ldx(m_ldx), .m_rdata(m_rdata), .m_ack(m_ack), .m_err(m_err),
        .m_tlto(m_tlto), .c_req(c_req), .c_we(c_we), .c_addr(c_addr), .c_cnt(c_cnt), .c_wdata(c_wdata),
        .c_priv(c_priv), .c_rdata(c_rdata), .c_ack(c_ack),
        .irq_lvl(irq_lvl), .irq_pend(irq_pend), .nmi_pend(nmi_pend),
        .irq_ack(irq_ack), .irq_ack_lvl(irq_ack_lvl), .nmi_ack(nmi_ack), .restart(restart),
        .err_irq(err_irq),
        .err_privop(err_privop), .err_illop(err_illop), .err_map(err_map), .err_af(err_af), .err_so(err_so),
        .meta_cruin990(metareg[0]), .isa12(pers == 3'd1), .isa10(pers == 3'd2), .isa99(pers == 3'd4), .p610(c4 && s99_map == 2'd1), .rf_on(s99_xm[4]),
        .ms_on(mst_on), .ms_req(mst_req), .ms_we(mst_we), .ms_a(mst_a), .ms_wd(mst_wd),
        .ms_rdata(mst_rdata), .ms_ack(mst_ack),
        .ml_we(ml_we), .ml_idx(ml_idx), .ml_data(ml_data), .ml_commit(ml_commit),
        .ml_dw(ml_dw), .ml_rdata(map_rd),
        .ml_file(ml_file), .ml_hi(ml_hi), .idle(cpu_idle),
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
        .clk(clk), .rst(srst), .la(m_la), .mf(m_map), .ph(m_ph), .pa(pa), .err(perr), .tpcs(tpcs),
        .men_we(men_we), .men_d(men_d), .map_en(map_en), .nomap(s99_map == 2'd2), .nowin(c4), .p610(c4 && s99_map == 2'd1),
        .xm(s99_xm[3:0]), .vec(m_kind == 4'd6), .acc(m_req), .we(m_we), .ifetch(m_kind[3:1] == 3'd0), .ldx(m_ldx),
        .ld_we(ml_we), .ld_idx(ml_idx), .ld_data(ml_data),
        .ld_commit(ml_commit), .ld_file(ml_file), .dw_we(ml_dw),
        .rd_file(ml_file), .rd_idx(ml_idx), .rd_hi(ml_hi), .rd_data(map_rd));

    wire xi_idle, xi_rset, xi_ckon, xi_ckof, xi_lrex;

    // ---------------- memsys ----------------
    wire        tl_timeout;
    wire        d_req, d_we;
    wire [8:0]  d_wa;
    wire [15:0] d_wdata;
    wire [15:0] d_rdata;
    wire        d_ack, d_nodev;
    wire        dma_req, dma_we, dma_ack, dma_tlto;
    wire [23:0] dma_pa;
    wire [15:0] dma_wdata, dma_rdata;

    wire        ovl;                // BIOS overlay on (crusys, §10.8)
    memsys #(.SRAM_WAIT(SRAM_WAIT), .BOOTROM_FILE(BOOTROM_FILE), .BIOS_FILE(BIOS_FILE), .MEM_KB(MEM_KB)) u_ms (
        .clk(clk), .rst(srst), .ovl(ovl), .nodev(c4),
        .m_req(m_req), .m_we(m_we), .m_lock(m_kind == 4'd3), .m_ws(m_kind == 4'd5 || m_kind == 4'd7), .m_wdata(m_wdata),
        .pa(pa), .perr(perr),
        .m_rdata(m_rdata), .m_ack(m_ack), .m_err(m_err), .m_tlto(m_tlto),
        .tl_timeout(tl_timeout),
        .x_req(dma_req), .x_we(dma_we), .x_pa(dma_pa), .x_wdata(dma_wdata),
        .x_rdata(dma_rdata), .x_ack(dma_ack), .x_tlto(dma_tlto),
        .d_req(ms_req), .d_we(ms_we), .d_wa(ms_wa), .d_wdata(ms_wdata),
        .d_rdata(d_rdata), .d_ack(d_ack), .d_nodev(d_nodev),
        .sram_a(sram_a), .sram_d_o(sram_d_o), .sram_d_i(sram_d_i), .sram_d_oe(sram_d_oe),
        .sram_ce_n(sram_ce_n), .sram_oe_n(sram_oe_n), .sram_we_n(sram_we_n),
        .wc_hitp(dbg_wshit));
    assign dbg_mack = m_ack;

    // ---------------- disk controller on the SD card ----------------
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
    wire        card_hc;

    // one requester at a time: memsys never decodes the page under code 4,
    // crusys only requests under code 4
    assign d_req   = ms_req | dq_req;
    assign d_we    = dq_req ? dq_we : ms_we;
    assign d_wa    = dq_req ? {6'd0, dq_wa} : ms_wa;
    assign d_wdata = dq_req ? dq_wdata : ms_wdata;

    disk u_dsk (
        .clk(clk), .rst(srst), .rst_io(xi_rset), .a24(c4),
        .g_ok(g_ok), .g_cyls(g_cyls), .g_heads(g_heads), .g_spt(g_spt), .g_ovh(g_ovh), .g_blk(g_blk),
        .d_req(d_req), .d_we(d_we), .d_wa(d_wa), .d_wdata(d_wdata),
        .d_rdata(d_rdata), .d_ack(d_ack), .d_nodev(d_nodev),
        .x_req(dma_req), .x_we(dma_we), .x_pa(dma_pa), .x_wdata(dma_wdata),
        .x_rdata(dma_rdata), .x_ack(dma_ack),
        .b_req(b_req), .b_we(b_we), .b_lba(b_lba), .b_rvalid(b_rvalid), .b_rdata(b_rdata),
        .b_rready(b_rready), .b_wvalid(b_wvalid), .b_wdata(b_wdata), .b_wready(b_wready),
        .b_done(b_done), .b_err(b_err), .irq(dsk_irq));

    generate if (SD_MODE != 0) begin : g_sdbus
        sdbus #(.SLOW_HALF(SD_SLOW_HALF), .FAST_HALF(SD_BUS_HALF), .PWRUP_CLKS(SD_PWRUP)) u_sd (
            .clk(clk), .rst(rst), .base(SD_BASE), .ready(sd_ready), .failed(sd_failed),
            .card_hc(card_hc), .wide(sd_wide),
            .g_ok(g_ok), .g_cyls(g_cyls), .g_heads(g_heads), .g_spt(g_spt), .g_ovh(g_ovh), .g_blk(g_blk),
            .b_req(b_req), .b_we(b_we), .b_lba(b_lba), .b_rvalid(b_rvalid), .b_rdata(b_rdata),
            .b_rready(b_rready), .b_wvalid(b_wvalid), .b_wdata(b_wdata), .b_wready(b_wready),
            .b_done(b_done), .b_err(b_err),
            .sd_clk(sd_clk), .sd_cmd_o(sd_cmd_o), .sd_cmd_oe(sd_cmd_oe), .sd_cmd_i(sd_cmd_i),
            .sd_dat_o(sd_dat_o), .sd_dat_oe(sd_dat_oe), .sd_dat_i(sd_dat_i));
    end else begin : g_sdspi
        wire cs_n;
        sdspi #(.SLOW_HALF(SD_SLOW_HALF), .FAST_HALF(SD_FAST_HALF), .PWRUP_CLKS(SD_PWRUP)) u_sd (
            .clk(clk), .rst(rst), .base(SD_BASE), .ready(sd_ready), .failed(sd_failed),
            .card_hc(card_hc),
            .g_ok(g_ok), .g_cyls(g_cyls), .g_heads(g_heads), .g_spt(g_spt), .g_ovh(g_ovh), .g_blk(g_blk),
            .b_req(b_req), .b_we(b_we), .b_lba(b_lba), .b_rvalid(b_rvalid), .b_rdata(b_rdata),
            .b_rready(b_rready), .b_wvalid(b_wvalid), .b_wdata(b_wdata), .b_wready(b_wready),
            .b_done(b_done), .b_err(b_err),
            .sd_sclk(sd_clk), .sd_mosi(sd_cmd_o), .sd_miso(sd_dat_i[0]), .sd_cs_n(cs_n));
        assign sd_cmd_oe = 1'b1;
        assign sd_dat_o  = {cs_n, 3'b111};
        assign sd_dat_oe = 4'b1000;
        assign sd_wide   = 1'b0;
        wire unused_spi = &{1'b0, sd_cmd_i, sd_dat_i[3:1]};
    end endgenerate

    assign sd_volume = g_ok;
    assign disk_busy  = b_req;
    assign disk_write = b_req & b_we;

    // ---------------- CRU ----------------
    wire        wb_we, wb_d;
    wire [14:0] wb_addr;
    wire [15:0] x_rdata, x_rdata_c, x_rdata_f;
    wire        cru_rd;
    assign x_rdata = x_rdata_c | x_rdata_f;

    wire        eia_sel;
    wire [3:0]  clk_lvl, con_lvl, dsk_lvl;

    crusys #(.PERS_OK(PERS_OK)) u_cru (
        .clk(clk), .rst(srst),
        .c_req(c_req), .c_we(c_we), .c_addr(c_addr), .c_cnt(c_cnt), .c_wdata(c_wdata),
        .c_priv(c_priv), .c_rdata(c_rdata), .c_ack(c_ack),
        .err_privop(err_privop), .err_illop(err_illop), .err_map(err_map), .err_af(err_af), .err_so(err_so),
        .err_tlto(tl_timeout), .err_irq(err_irq), .errbits(errbits),
        .men_we(men_we), .men_d(men_d), .map_en(map_en),
        .panel_lights(lights), .meta(metareg),
        .restart(restart), .ovl_init(BIOS_EN != 0), .pers_init(3'd0), .ovl(ovl), .pers(pers), .eia_sel(eia_sel), .s99_map(s99_map), .s99_xm(s99_xm),
        .ms_req(mst_req), .ms_we(mst_we), .ms_a(mst_a), .ms_wd(mst_wd), .ms_rdata(mst_rdata),
        .ms_ack(mst_ack), .ms_on(mst_on),
        .dq_req(dq_req), .dq_we(dq_we), .dq_wa(dq_wa), .dq_wdata(dq_wdata),
        .dq_rdata(d_rdata), .dq_ack(d_ack),
        .clk_lvl(clk_lvl), .con_lvl(con_lvl), .dsk_lvl(dsk_lvl),
        .xi_idle(xi_idle), .xi_rset(xi_rset), .xi_ckon(xi_ckon), .xi_ckof(xi_ckof),
        .xi_lrex(xi_lrex),
        .wb_we(wb_we), .wb_addr(wb_addr), .wb_d(wb_d), .x_rdata(x_rdata), .rd_stb(cru_rd));

    // ---------------- real-time clock ----------------
    wire rtc_req, rtc_en;
    rtclock #(.DIV(RTC_DIV)) u_rtc (
        .clk(clk), .rst(srst), .level(clk_lvl), .ckon(xi_ckon), .ckof(xi_ckof), .rset(xi_rset),
        .irq_ack(irq_ack), .irq_ack_lvl(irq_ack_lvl), .req(rtc_req), .enabled(rtc_en));

    // ---------------- console ----------------
    wire       tty_irq, eia_irq, con_tx_valid, con_tx_ready, con_rx_valid, con_rx_ready;
    wire [7:0] con_tx_byte, con_rx_byte;

    console #(.TIM_UNIT(TIM_UNIT), .RX_HOLD(RX_HOLD)) u_con (
        .clk(clk), .rst(srst), .rst_io(xi_rset), .eia_sel(eia_sel),
        .wb_we(wb_we), .wb_addr(wb_addr), .wb_d(wb_d), .c_addr(c_addr), .rd_stb(cru_rd),
        .rd_cnt(c_cnt), .x_rdata(x_rdata_c),
        .tty_irq(tty_irq), .eia_irq(eia_irq),
        .tx_valid(con_tx_valid), .tx_byte(con_tx_byte), .tx_ready(con_tx_ready),
        .rx_valid(con_rx_valid), .rx_byte(con_rx_byte), .rx_ready(con_rx_ready));

    // ---------------- configuration flash ----------------
    spiflash #(.HALF(SPI_HALF)) u_flash (
        .clk(clk), .rst(srst),
        .wb_we(wb_we), .wb_addr(wb_addr), .wb_d(wb_d), .c_addr(c_addr), .x_rdata(x_rdata_f),
        .sck(spi_sck), .cs_n(spi_cs_n), .mosi(spi_mosi), .miso(spi_miso));

    con_uart #(.CLKS_PER_BIT(UART_DIV)) u_uart (
        .clk(clk), .rst(srst),
        .tx_valid(con_tx_valid), .tx_byte(con_tx_byte), .tx_ready(con_tx_ready),
        .rx_valid(con_rx_valid), .rx_byte(con_rx_byte), .rx_ready(con_rx_ready),
        .rx_ferr(con_rx_ferr), .rx_ovf(con_rx_ovf),
        .txd(uart_txd), .rxd(uart_rxd));

    // ---------------- interrupts ----------------
    // intctl: NMI, and the levels of no external requests (none in RTL 1; its encoder folds away); irqroute: the internal
    // devices' levels by personality, merged with intctl's (spec §10.4)
    wire [3:0] ic_lvl;
    wire       ic_pend;
    intctl u_ic (
        .clk(clk), .rst(srst), .req(15'd0), .nmi_in(nmi_in), .nmi_ack(nmi_ack),
        .irq_lvl(ic_lvl), .irq_pend(ic_pend), .nmi_pend(nmi_pend));
    irqroute u_ir (
        .clk(clk), .rst(srst), .eia_sel(eia_sel),
        .clk_req(rtc_req), .clk_lvl(clk_lvl), .tty_req(tty_irq), .eia_req(eia_irq),
        .con_lvl(con_lvl), .dsk_req(dsk_irq), .dsk_lvl(dsk_lvl),
        .ic_lvl(ic_lvl), .ic_pend(ic_pend), .irq_lvl(irq_lvl), .irq_pend(irq_pend));

    // Outputs of the parts that the system doesn't use (debug, trace, and
    // status kept for later); the name keeps Verilator's unused check quiet.
    wire unused_ok = &{1'b0, m_byte, dbg_retire, dbg_wp, dbg_st,
                       errbits, metareg[15:1], pers, tpcs, map_rd, xi_idle, xi_lrex, dma_tlto,
                       card_hc, rtc_en};

endmodule

`default_nettype wire
