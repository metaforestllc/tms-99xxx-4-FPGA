`timescale 1ns / 1ps
`default_nettype none
// cmoda7_top.v - board wrapper for the Digilent Cmod A7-35T (decision 50;
// docs/rtl1-core-spec.md §3, §14 step 8). Not part of the core: this is the
// one file that uses Xilinx primitives (MMCME2_BASE, BUFG).
//
// Clock: the 12 MHz oscillator into an MMCM, VCO 600 MHz (x 50), divided by
// 600 / CORE_MHZ for the core clock. CORE_MHZ must divide 600 into a
// divider from 2 to 128 in steps of 0.125 (50, 60, 75, 80, 100, 120, 150...).
// The system's timing parameters are computed from CORE_MHZ:
//   SRAM_WAIT  ceil(CORE_MHZ x 22 ns / 1000): 10 ns SRAM access (IS61WV5128BLL-10) plus about
//              12 ns for the FPGA's output and input pads and the board
//   RTC_DIV    120 Hz real-time clock (decision 41)
//   UART_DIV   115,200 baud on the USB-UART
//   TIM_UNIT   64 us per 9902 timer unit
//   SD         start-up at <= 400 kHz, then CORE_MHZ / (2 x ceil(CORE_MHZ / 20)),
//              10 MHz or a little less, gentle on Pmod wiring
//
// Reset: held while the MMCM is not locked or btn[0] is pressed, and for
// 2^16 clocks after both are released; synchronous to the core clock.
// btn[1] is LOAD: a debounced press is a rising edge on the NMI input (the
// 990 front-panel LOAD switch).
//
// SD card on Pmod JA, Digilent PmodMicroSD pinout (the user's adapter):
//   JA1 DAT3 (SPI CS), JA2 CMD (MOSI), JA3 DAT0 (MISO), JA4 CLK, JA7 DAT1,
//   JA8 DAT2; CMD and DAT0-3 pulled up in the FPGA. SD_MODE 1 (default):
//   SD bus mode, 4-bit (sdbus); 0: SPI mode (sdspi). JA9 (card detect) and
//   JA10 unused.
//
// Configuration flash (Macronix MX25L3273F, 4 MB; the bitstream is at its
// start): spiflash (CRU >7F80, spec §10.7) in single-bit SPI. The clock pin
// is the FPGA's CCLK, reached through STARTUPE2 (USRCCLKO); DQ0 is MOSI, DQ1
// MISO, and DQ2 (WP#) and DQ3 (HOLD#) are driven high. The flash clock is
// clk / 4: 30 MHz at 120 MHz, inside the READ command's 50 MHz.
//
// Lights:
//   led[0]   heartbeat: the core clock runs and reset is over
//   led[1]   SD card: on = volume header read (on the 4-bit bus; on 1 bit or
//            SPI it goes off briefly every 1.3 s); slow blink = card ready but
//            no valid header; fast blink = card start-up failed; off =
//            starting up
//   RGB      active low; red = disk write, yellow = disk read, green = core
//            in IDLE, in that order of precedence (one colour at a time);
//            blue = console input dropped (FIFO full or framing error).
//            Each event is stretched to about 1/20 s so it can be seen.

module cmoda7_top #(
    parameter integer CORE_MHZ     = 100,
    parameter         BOOTROM_FILE = "boot10a.hex",
    parameter         BIOS_FILE    = "",    // BIOS overlay image (spec §10.8); "" none
    parameter integer BIOS_EN      = 0,     // 1: hard reset starts the BIOS
    parameter [31:0]  SD_BASE      = 32'd0,
    parameter integer PERF         = 0,     // 1: instruction timing registers (build step perf)
    parameter integer MEM_KB       = 0,     // 0: the SRAM; else block RAM main memory (build steps perfbram, bram)
    parameter integer SD_MODE      = 1,     // 1: SD bus mode (4-bit); 0: SPI mode
    parameter integer ISA12        = 0,     // 990/12 instructions in the core (build step x12)
    parameter integer FPU          = 1,     // floating point with ISA12 (0: build step x12nf)
    parameter [7:0]   PERS_OK      = 8'h01  // personality codes accepted (bit n = code n)
) (
    input  wire        sysclk,
    input  wire [1:0]  btn,
    output wire [1:0]  led,
    output wire        led0_r,
    output wire        led0_g,
    output wire        led0_b,
    input  wire        uart_txd_in,     // from the host
    output wire        uart_rxd_out,    // to the host
    output wire [18:0] MemAdr,
    inout  wire [7:0]  MemDB,
    output wire        RamCEn,
    output wire        RamOEn,
    output wire        RamWEn,
    inout  wire [3:0]  sd_dat,          // JA3 DAT0, JA7 DAT1, JA8 DAT2, JA1 DAT3
    inout  wire        sd_cmd,          // JA2
    output wire        sd_clk,          // JA4
    output wire        QspiCSn,
    output wire        QspiDB0,         // MOSI
    input  wire        QspiDB1,         // MISO
    output wire        QspiDB2,         // WP#
    output wire        QspiDB3          // HOLD#
);

    localparam integer SRAM_WAIT = (CORE_MHZ * 22 + 999) / 1000;
    localparam integer RTC_DIV   = (CORE_MHZ * 1000000) / 120;
    localparam integer UART_DIV  = (CORE_MHZ * 1000000 + 57600) / 115200;
    localparam integer TIM_UNIT  = CORE_MHZ * 64;
    localparam integer SD_SLOW   = (CORE_MHZ * 10 + 7) / 8;     // half period, <= 400 kHz
    localparam integer SD_FAST   = (CORE_MHZ + 19) / 20;        // SPI half period, <= 10 MHz
    localparam integer SD_BUS    = (CORE_MHZ + 49) / 50;        // SD bus half period, <= 25 MHz
    localparam integer SD_PWRUP  = CORE_MHZ * 1000;             // 1 ms
    localparam real    MMCM_DIV  = 600.0 / CORE_MHZ;

    // ---------------- clock ----------------
    wire clk_fb, clk_mmcm, clk, locked;

    MMCME2_BASE #(
        .CLKIN1_PERIOD(83.333),
        .DIVCLK_DIVIDE(1),
        .CLKFBOUT_MULT_F(50.0),
        .CLKOUT0_DIVIDE_F(MMCM_DIV)
    ) u_mmcm (
        .CLKIN1(sysclk), .CLKFBIN(clk_fb), .CLKFBOUT(clk_fb), .CLKFBOUTB(),
        .CLKOUT0(clk_mmcm), .CLKOUT0B(), .CLKOUT1(), .CLKOUT1B(), .CLKOUT2(), .CLKOUT2B(),
        .CLKOUT3(), .CLKOUT3B(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6(),
        .LOCKED(locked), .PWRDWN(1'b0), .RST(1'b0));

    BUFG u_bufg (.I(clk_mmcm), .O(clk));

    // ---------------- reset and buttons ----------------
    reg [2:0]  b0_s = 3'b000, b1_s = 3'b000;      // synchronisers
    reg [15:0] rcnt = 16'd0;
    reg        rst  = 1'b1;

    always @(posedge clk) begin
        b0_s <= {b0_s[1:0], btn[0]};
        b1_s <= {b1_s[1:0], btn[1]};
    end

    // locked is asynchronous to clk only while it falls; it is sampled
    // through the same kind of synchroniser
    reg [1:0] lk_s = 2'b00;
    always @(posedge clk) lk_s <= {lk_s[0], locked};

    always @(posedge clk) begin
        if (!lk_s[1] || b0_s[2]) begin
            rcnt <= 16'd0;
            rst  <= 1'b1;
        end else if (rcnt != 16'hFFFF) begin
            rcnt <= rcnt + 16'd1;
        end else begin
            rst  <= 1'b0;
        end
    end

    // LOAD: btn[1] must stay at its new level for about 10 ms
    localparam integer DEB = CORE_MHZ * 10000;
    reg [23:0] dcnt = 24'd0;
    reg        load = 1'b0;
    always @(posedge clk) begin
        if (b1_s[2] == load)
            dcnt <= 24'd0;
        else if (dcnt == DEB - 1) begin
            dcnt <= 24'd0;
            load <= b1_s[2];
        end else
            dcnt <= dcnt + 24'd1;
    end

    // ---------------- system ----------------
    wire [7:0]  sram_d_o;
    wire        sram_d_oe;
    wire [15:0] lights;
    wire        cpu_idle, sd_ready, sd_failed, sd_volume, sd_wide, disk_busy, disk_write, rx_ovf, rx_ferr;
    wire        sd_cmd_o, sd_cmd_oe;
    wire [3:0]  sd_dat_o, sd_dat_oe;
    wire        dbg_start, dbg_mack, dbg_wshit;
    wire [15:0] dbg_pc, dbg_ir;
    wire        spi_sck;

    // the flash clock goes out on CCLK; the first three USRCCLKO clocks
    // after configuration are lost there, which spiflash's start-up clocks
    // cover
    STARTUPE2 #(.PROG_USR("FALSE"), .SIM_CCLK_FREQ(0.0)) u_startup (
        .CFGCLK(), .CFGMCLK(), .EOS(), .PREQ(),
        .CLK(1'b0), .GSR(1'b0), .GTS(1'b0), .KEYCLEARB(1'b1), .PACK(1'b0),
        .USRCCLKO(spi_sck), .USRCCLKTS(1'b0), .USRDONEO(1'b1), .USRDONETS(1'b1));
    assign QspiDB2 = 1'b1;
    assign QspiDB3 = 1'b1;

    tms99k_top #(
        .SRAM_WAIT(SRAM_WAIT), .RTC_DIV(RTC_DIV), .UART_DIV(UART_DIV), .TIM_UNIT(TIM_UNIT),
        .SD_SLOW_HALF(SD_SLOW), .SD_FAST_HALF(SD_FAST), .SD_MODE(SD_MODE), .SD_BUS_HALF(SD_BUS),
        .SD_PWRUP(SD_PWRUP),
        .SD_BASE(SD_BASE), .BOOTROM_FILE(BOOTROM_FILE), .BIOS_FILE(BIOS_FILE), .BIOS_EN(BIOS_EN),
        .MEM_KB(MEM_KB), .SPI_HALF(2), .ISA12(ISA12), .FPU(FPU), .PERS_OK(PERS_OK)
    ) u_sys (
        .clk(clk), .rst(rst), .nmi_in(load),
        .sram_a(MemAdr), .sram_d_o(sram_d_o), .sram_d_i(MemDB), .sram_d_oe(sram_d_oe),
        .sram_ce_n(RamCEn), .sram_oe_n(RamOEn), .sram_we_n(RamWEn),
        .uart_txd(uart_rxd_out), .uart_rxd(uart_txd_in),
        .sd_clk(sd_clk), .sd_cmd_o(sd_cmd_o), .sd_cmd_oe(sd_cmd_oe), .sd_cmd_i(sd_cmd),
        .sd_dat_o(sd_dat_o), .sd_dat_oe(sd_dat_oe), .sd_dat_i(sd_dat), .sd_wide(sd_wide),
        .lights(lights), .cpu_idle(cpu_idle), .sd_ready(sd_ready), .sd_failed(sd_failed),
        .sd_volume(sd_volume), .disk_busy(disk_busy), .disk_write(disk_write),
        .con_rx_ovf(rx_ovf), .con_rx_ferr(rx_ferr),
        .spi_sck(spi_sck), .spi_cs_n(QspiCSn), .spi_mosi(QspiDB0), .spi_miso(QspiDB1),
        .dbg_start(dbg_start), .dbg_pc(dbg_pc), .dbg_ir(dbg_ir), .dbg_mack(dbg_mack),
        .dbg_wshit(dbg_wshit));

    // ---------------- instruction timing (PERF = 1 only) ----------------
    // For the ILA build "perf" (ila.tcl): at each instruction's decode
    // (dbg_start), p_* take the record of the instruction before it: its
    // address and opcode, the clocks from its decode to this one (so its
    // execution plus the next instruction's fetch, and any interrupt
    // context switch between them), the core's memory accesses in that
    // time and how many workspace reads the cache answered, and whether
    // the CPU idled. p_smp is high for one clock with each new record.
    generate if (PERF != 0) begin : g_perf
        (* keep = "true" *) reg [15:0] p_pc = 0, p_ir = 0, p_clk = 0;
        (* keep = "true" *) reg [7:0]  p_acc = 0, p_hit = 0;
        (* keep = "true" *) reg        p_idle = 0, p_smp = 0;
        reg [15:0] c_pc = 0, c_ir = 0, c_clk = 0;
        reg [7:0]  c_acc = 0, c_hit = 0;
        reg        c_idle = 0;
        always @(posedge clk) begin
            p_smp <= dbg_start;
            if (dbg_start) begin
                p_pc  <= c_pc;  p_ir  <= c_ir;  p_clk <= c_clk;
                p_acc <= c_acc; p_hit <= c_hit; p_idle <= c_idle;
                c_pc  <= dbg_pc; c_ir <= dbg_ir; c_clk <= 16'd1;
                c_acc <= {7'd0, dbg_mack}; c_hit <= {7'd0, dbg_wshit}; c_idle <= cpu_idle;
            end else begin
                if (c_clk != 16'hFFFF) c_clk <= c_clk + 16'd1;
                if (dbg_mack  && c_acc != 8'hFF) c_acc <= c_acc + 8'd1;
                if (dbg_wshit && c_hit != 8'hFF) c_hit <= c_hit + 8'd1;
                c_idle <= c_idle | cpu_idle;
            end
        end
    end endgenerate

    // the SRAM data pins and the SD card's CMD and DAT lines: the only tri-states
    assign MemDB = sram_d_oe ? sram_d_o : 8'hzz;
    assign sd_cmd    = sd_cmd_oe    ? sd_cmd_o    : 1'bz;
    assign sd_dat[0] = sd_dat_oe[0] ? sd_dat_o[0] : 1'bz;
    assign sd_dat[1] = sd_dat_oe[1] ? sd_dat_o[1] : 1'bz;
    assign sd_dat[2] = sd_dat_oe[2] ? sd_dat_o[2] : 1'bz;
    assign sd_dat[3] = sd_dat_oe[3] ? sd_dat_o[3] : 1'bz;

    // ---------------- lights ----------------
    reg [26:0] hb = 27'd0;
    always @(posedge clk) hb <= rst ? 27'd0 : hb + 27'd1;

    localparam integer STRETCH = CORE_MHZ * 50000;     // 50 ms
    reg [22:0] s_wr = 0, s_rd = 0, s_idl = 0, s_err = 0;
    always @(posedge clk) begin
        s_wr  <= disk_write         ? STRETCH[22:0] : (s_wr  != 0 ? s_wr  - 23'd1 : 23'd0);
        s_rd  <= (disk_busy & !disk_write) ? STRETCH[22:0] : (s_rd != 0 ? s_rd - 23'd1 : 23'd0);
        s_idl <= cpu_idle           ? STRETCH[22:0] : (s_idl != 0 ? s_idl - 23'd1 : 23'd0);
        s_err <= (rx_ovf | rx_ferr) ? STRETCH[22:0] : (s_err != 0 ? s_err - 23'd1 : 23'd0);
    end

    assign led[0] = !rst && hb[26];
    assign led[1] = sd_volume ? (sd_wide || hb[26:24] != 3'b111) : sd_failed ? hb[23] : sd_ready ? hb[25] : 1'b0;
    // write: red; read: red + green (yellow); idle: green; one at a time
    wire l_wr = s_wr != 0;
    wire l_rd = !l_wr && s_rd != 0;
    wire l_id = !l_wr && !l_rd && s_idl != 0;
    assign led0_r = !(l_wr || l_rd);
    assign led0_g = !(l_rd || l_id);
    assign led0_b = !(s_err != 0);

    // ---------------- debug aid ----------------
    // dbg_rd_long: a disk read has been in progress for over 100 ms (a
    // read takes about 1 ms). Drives nothing; kept for the ILA build
    // (build.sh MHZ ila), which triggers on it.
    localparam integer RD_LONG = CORE_MHZ * 100000;    // 100 ms
    reg [23:0] rd_age = 24'd0;
    (* keep = "true" *) reg dbg_rd_long = 1'b0;
    always @(posedge clk) begin
        rd_age      <= (disk_busy && !disk_write) ? (rd_age == 24'hFFFFFF ? rd_age : rd_age + 24'd1) : 24'd0;
        dbg_rd_long <= rd_age > RD_LONG[23:0];
    end

    wire unused_ok = &{1'b0, lights};

endmodule

`default_nettype wire
