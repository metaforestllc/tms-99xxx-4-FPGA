`timescale 1ns / 1ps
`default_nettype none
// tb_top.v - the system top (rtl/tms99k_top.v) on pin-level models: the board
// as the board wrapper sees it, less the clock generator.
//
//   SRAM     sram8 (Icarus: timed, X when out of spec; Verilator: sram8_fast)
//   SD card  SD_MODE 1: sdcard4 on CMD/DAT0-3 (lines resolved here, with
//            pull-ups; host and card driving at once is counted); SD_MODE 0:
//            sdcard in SPI mode. SDHC, loaded from a raw card file (tools/sdimg.py write)
//   console  a bit-level UART on the pins at UART_DIV clocks per bit:
//            received characters go to stdout and +conout; +conin bytes are
//            sent, one every +rxgap clocks after the previous stop bit
//
// The parameters are the board's at 100 MHz (board/cmoda7/cmoda7_top.v),
// except RTC_DIV and SD_PWRUP, which can be set smaller to save time.
//
// Plusargs:
//   +card=FILE     raw card file (required)
//   +maxcycles=N   stop after N clocks (default 20,000,000)
//   +stoppc=ADDR   stop when an instruction at ADDR (hex) starts
//   +stopstr=TEXT  stop when the console output ends with TEXT (<= 16 chars)
//   +conin=FILE    console input bytes; +conin_at=N first at cycle N;
//   +rxgap=N       clocks between characters (default 2000)
//   +conout=FILE   console output bytes
//   +progress=N    a status line every N clocks
// Summary lines start with "tb_top:".

module tb_top #(
    parameter integer SRAM_WAIT = 3,
    parameter integer RTC_DIV   = 833333,
    parameter integer UART_DIV  = 868,
    parameter integer SD_PWRUP  = 100000,
    parameter integer SD_MODE   = 1,
    parameter integer NBLK      = 160000,
    parameter         ROM       = "../boot10a/boot10a.hex",
    parameter         BIOS      = "",       // BIOS overlay image (spec §10.8), with BIOS_EN = 1
    parameter integer BIOS_EN   = 0,
    parameter [7:0]   PERS_OK   = 8'h01,    // personality codes accepted (the board's x12 step: >03)
    parameter integer ISA12     = 0         // 990/12 instruction set (the board's x12 step: 1)
);

    reg clk = 0;
    reg rst = 1;
    always #5 clk = ~clk;

    wire [18:0] sram_a;
    wire [7:0]  sram_d_o, sram_d_i;
    wire        sram_d_oe, sram_ce_n, sram_oe_n, sram_we_n;
    wire        txd;
    reg         rxd = 1'b1;
    wire        sd_clk, sd_cmd_o, sd_cmd_oe, sd_cmd, sd_wide;
    wire [3:0]  sd_dat_o, sd_dat_oe, sd_dat;
    wire [15:0] lights;
    wire        cpu_idle, sd_ready, sd_failed, sd_volume, disk_busy, disk_write, rx_ovf, rx_ferr;
    reg         nmi = 1'b0;

    tms99k_top #(
        .SRAM_WAIT(SRAM_WAIT), .RTC_DIV(RTC_DIV), .UART_DIV(UART_DIV), .TIM_UNIT(6400),
        .SD_SLOW_HALF(125), .SD_FAST_HALF(5), .SD_MODE(SD_MODE), .SD_BUS_HALF(2), .SD_PWRUP(SD_PWRUP),
        .SD_BASE(32'd0), .BOOTROM_FILE(ROM), .BIOS_FILE(BIOS), .BIOS_EN(BIOS_EN),
        .PERS_OK(PERS_OK), .ISA12(ISA12)
    ) u_sys (
        .clk(clk), .rst(rst), .nmi_in(nmi),
        .sram_a(sram_a), .sram_d_o(sram_d_o), .sram_d_i(sram_d_i), .sram_d_oe(sram_d_oe),
        .sram_ce_n(sram_ce_n), .sram_oe_n(sram_oe_n), .sram_we_n(sram_we_n),
        .uart_txd(txd), .uart_rxd(rxd),
        .sd_clk(sd_clk), .sd_cmd_o(sd_cmd_o), .sd_cmd_oe(sd_cmd_oe), .sd_cmd_i(sd_cmd),
        .sd_dat_o(sd_dat_o), .sd_dat_oe(sd_dat_oe), .sd_dat_i(sd_dat), .sd_wide(sd_wide),
        .lights(lights), .cpu_idle(cpu_idle), .sd_ready(sd_ready), .sd_failed(sd_failed),
        .sd_volume(sd_volume), .disk_busy(disk_busy), .disk_write(disk_write),
        .con_rx_ovf(rx_ovf), .con_rx_ferr(rx_ferr),
        .spi_sck(spi_sck), .spi_cs_n(spi_cs_n), .spi_mosi(spi_mosi), .spi_miso(spi_miso),
        .dbg_start(), .dbg_pc(), .dbg_ir(), .dbg_mack(), .dbg_wshit());

    // configuration flash
    wire spi_sck, spi_cs_n, spi_mosi, spi_miso;
    spiflash_mx #(.SIZE(65536)) u_flash (
        .clk(clk), .sck(spi_sck), .cs_n(spi_cs_n), .mosi(spi_mosi), .miso(spi_miso));

`ifdef VERILATOR
    sram8_fast u_ram (.clk(clk), .a(sram_a), .d_i(sram_d_o), .d_o(sram_d_i),
                      .ce_n(sram_ce_n), .oe_n(sram_oe_n), .we_n(sram_we_n));
`else
    wire [7:0] sram_dq = sram_d_oe ? sram_d_o : 8'hzz;
    assign sram_d_i = sram_dq;
    sram8 u_ram (.a(sram_a), .dq(sram_dq), .ce_n(sram_ce_n), .oe_n(sram_oe_n),
                 .we_n(sram_we_n), .bus_ext(sram_d_oe));
`endif

    integer sd_clash = 0;
    generate if (SD_MODE != 0) begin : g_card
        wire       c_cmd, c_cmdoe;
        wire [3:0] c_dat, c_datoe;
        assign sd_cmd = sd_cmd_oe ? sd_cmd_o : c_cmdoe ? c_cmd : 1'b1;
        assign sd_dat[0] = sd_dat_oe[0] ? sd_dat_o[0] : c_datoe[0] ? c_dat[0] : 1'b1;
        assign sd_dat[1] = sd_dat_oe[1] ? sd_dat_o[1] : c_datoe[1] ? c_dat[1] : 1'b1;
        assign sd_dat[2] = sd_dat_oe[2] ? sd_dat_o[2] : c_datoe[2] ? c_dat[2] : 1'b1;
        assign sd_dat[3] = sd_dat_oe[3] ? sd_dat_o[3] : c_datoe[3] ? c_dat[3] : 1'b1;
        always @(posedge clk)
            if ((sd_cmd_oe && c_cmdoe) || (sd_dat_oe & c_datoe) != 4'h0) sd_clash = sd_clash + 1;
        sdcard4 #(.NBLK(NBLK), .HC(1)) u_card (.clk(sd_clk), .cmd(sd_cmd), .dat(sd_dat),
            .cmd_c(c_cmd), .cmd_coe(c_cmdoe), .dat_c(c_dat), .dat_coe(c_datoe));
    end else begin : g_card
        wire miso;
        assign sd_cmd = sd_cmd_o;
        assign sd_dat = {sd_dat_o[3], 2'b11, miso};
        sdcard #(.NBLK(NBLK), .HC(1)) u_card (.sclk(sd_clk), .mosi(sd_cmd_o), .cs_n(sd_dat_o[3]),
                                              .miso(miso));
    end endgenerate

    // ---------------- console receiver (the host's side of txd) ----------------
    reg [63:0]  cycles = 0;
    integer     cof = 0, nout = 0, rbit = 0, rcnt = 0;
    reg [7:0]   rsh;
    reg [127:0] tail = 0;
    reg         ferr_seen = 0;

    always @(posedge clk) begin
        if (rcnt > 0) begin
            rcnt = rcnt - 1;
            if (rcnt == 0) begin
                if (rbit < 8) begin
                    rsh = {txd, rsh[7:1]};
                    rbit = rbit + 1;
                    rcnt = UART_DIV;
                end else begin                  // stop bit
                    if (!txd) ferr_seen = 1;
                    $write("%c", rsh);
                    $fflush;
                    if (cof != 0) begin
                        $fwrite(cof, "%c", rsh);
                        $fflush(cof);
                    end
                    tail = {tail[119:0], rsh};
                    nout = nout + 1;
                    rbit = 0;
                end
            end
        end else if (!rst && !txd) begin        // start bit edge: sample at mid-bit
            rcnt = UART_DIV + UART_DIV / 2;
            rbit = 0;
        end
    end

    // ---------------- console sender (the host's side of rxd) ----------------
    reg [7:0] conin [0:65535];
    integer   nin = 0, iin = 0, conin_at = 0, rxgap = 2000;

    task send_byte;
        input [7:0] b;
        integer j;
        begin
            rxd = 1'b0;
            repeat (UART_DIV) @(posedge clk);
            for (j = 0; j < 8; j = j + 1) begin
                rxd = b[j];
                repeat (UART_DIV) @(posedge clk);
            end
            rxd = 1'b1;
            repeat (UART_DIV) @(posedge clk);
        end
    endtask

    initial begin : sender
        integer fd, c;
        reg [1023:0] fn;
        if ($value$plusargs("conin=%s", fn)) begin
            fd = $fopen(fn, "rb");
            if (fd != 0) begin
                c = $fgetc(fd);
                while (c != -1 && nin < 65536) begin
                    conin[nin] = c[7:0];
                    nin = nin + 1;
                    c = $fgetc(fd);
                end
                $fclose(fd);
            end
        end
        if (!$value$plusargs("conin_at=%d", conin_at)) conin_at = 0;
        if (!$value$plusargs("rxgap=%d", rxgap)) rxgap = 2000;
        wait (cycles >= conin_at);
        while (iin < nin) begin
            send_byte(conin[iin]);
            iin = iin + 1;
            repeat (rxgap) @(posedge clk);
        end
    end

    // ---------------- run ----------------
    reg [1023:0] fname;
    reg [63:0]   maxcycles, progress, insts = 0;
    reg [127:0]  stopstr, stopmask;
    integer      stoppc, got, k, ovf = 0;
    reg [2:0]    stopped;                   // 1 stoppc, 2 stopstr
    reg [15:0]   pcring [0:15];
    reg [3:0]    pcr_i = 0;

    always @(posedge clk) begin
        cycles <= cycles + 64'd1;
        if (rx_ovf) ovf = ovf + 1;
        if (!rst && u_sys.dbg_start) begin
            insts <= insts + 64'd1;
            pcring[pcr_i] <= u_sys.dbg_pc;
            pcr_i <= pcr_i + 4'd1;
        end
    end

    initial begin
        if (!$value$plusargs("card=%s", fname)) begin
            $display("tb_top: need +card=FILE");
            $finish;
        end
        g_card.u_card.load(fname, got);
        $display("tb_top: card %0d bytes loaded", got);
        if (!$value$plusargs("maxcycles=%d", maxcycles)) maxcycles = 20000000;
        if (!$value$plusargs("stoppc=%h", stoppc)) stoppc = -1;
        if (!$value$plusargs("progress=%d", progress)) progress = 0;
        stopstr = 0; stopmask = 0;
        if ($value$plusargs("stopstr=%s", stopstr))
            for (k = 0; k < 16; k = k + 1)
                if (stopstr[8 * k +: 8] != 8'h00) stopmask[8 * k +: 8] = 8'hFF;
        if ($value$plusargs("conout=%s", fname)) cof = $fopen(fname, "wb");
        stopped = 0;
        repeat (10) @(posedge clk);
        rst = 0;
        while (cycles < maxcycles && stopped == 0) begin
            @(posedge clk);
            if (stoppc >= 0 && u_sys.dbg_start && u_sys.dbg_pc == stoppc[15:0]) stopped = 1;
            if (stopmask != 0 && (tail & stopmask) == stopstr) stopped = 2;
            if (progress != 0 && cycles % progress == 0)
                $display("\ntb_top: @%0d cycles %0d insts PC=%04x WP=%04x ST=%04x con=%0d sd=%0d/%0d",
                         cycles, insts, u_sys.dbg_pc, u_sys.dbg_wp, u_sys.dbg_st, nout,
                         g_card.u_card.reads, g_card.u_card.writes);
        end
        $display("");
        $display("tb_top: %0d instructions, %0d cycles, %0s, PC=%04x WP=%04x ST=%04x lights=%04x",
                 insts, cycles, stopped == 1 ? "STOPPC" : stopped == 2 ? "STOPSTR" : "TIMEOUT",
                 u_sys.dbg_pc, u_sys.dbg_wp, u_sys.dbg_st, lights);
        $display("tb_top: sd ready %b failed %b volume %b wide %b; card reads %0d writes %0d violations %0d",
                 sd_ready, sd_failed, sd_volume, sd_wide, g_card.u_card.reads, g_card.u_card.writes,
                 g_card.u_card.violations + sd_clash);
        $display("tb_top: console %0d characters out, %0d of %0d in, overflows %0d, framing %b",
                 nout, iin, nin, ovf, ferr_seen);
`ifndef VERILATOR
        $display("tb_top: sram violations %0d", u_ram.violations);
`endif
        $write("tb_top: last PCs:");
        for (k = 0; k < 16; k = k + 1) $write(" %04x", pcring[(pcr_i + k) % 16]);
        $display("");
        $finish;
    end

endmodule

`default_nettype wire
