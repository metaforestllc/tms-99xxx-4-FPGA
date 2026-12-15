`timescale 1ns / 1ps
`default_nettype none
// tb_board.v - the board wrapper (board/cmoda7/cmoda7_top.v) on its pins,
// for Vivado's functional netlist of the routed design (write_verilog -mode
// funcsim; board/cmoda7/netlist_sim.sh runs it in xsim). Checks the logic
// that synthesis built, including the MMCM, the boot ROM, the block RAM
// FIFO and the DSPs; routing delays are not modelled (functional netlist).
//
//   sysclk   12 MHz
//   SRAM     sram8 on MemAdr/MemDB/Ram*n, T_AA 10 ns (the contention check
//            is off: the netlist's output enable isn't visible here)
//   SD card  sdcard4 (SD bus mode) on the Pmod JA pins with pull-ups, SDHC,
//            NBLK blocks from +card
//   console  a UART receiver on uart_rxd_out at BAUD; characters to stdout
//
// Plusargs: +card=FILE (required), +stopstr=TEXT (default "Mem."),
// +maxus=N (default 250000: 250 ms of board time).
// Prints PASS when the console output ends with the stop text.

module tb_board #(
    parameter integer NBLK = 160000,         // the whole V6 card
    parameter real    BAUD = 115200.0
);

    reg sysclk = 1'b0;
    always #41.6667 sysclk = ~sysclk;

    reg  [1:0]  btn = 2'b00;
    wire [1:0]  led;
    wire        led0_r, led0_g, led0_b;
    reg         uart_txd_in = 1'b1;
    wire        uart_rxd_out;
    wire [18:0] MemAdr;
    wire [7:0]  MemDB;
    wire        RamCEn, RamOEn, RamWEn;
    wire        sd_clk, sd_cmd;
    wire [3:0]  sd_dat;

    cmoda7_top u_dut (
        .sysclk(sysclk), .btn(btn), .led(led), .led0_r(led0_r), .led0_g(led0_g),
        .led0_b(led0_b), .uart_txd_in(uart_txd_in), .uart_rxd_out(uart_rxd_out),
        .MemAdr(MemAdr), .MemDB(MemDB), .RamCEn(RamCEn), .RamOEn(RamOEn), .RamWEn(RamWEn),
        .sd_dat(sd_dat), .sd_cmd(sd_cmd), .sd_clk(sd_clk),
        .QspiCSn(), .QspiDB0(), .QspiDB1(1'b1), .QspiDB2(), .QspiDB3());   // flash not modelled here

    sram8 #(.T_AA(10.0)) u_ram (.a(MemAdr), .dq(MemDB), .ce_n(RamCEn), .oe_n(RamOEn),
                                .we_n(RamWEn), .bus_ext(1'b0));

    wire       c_cmd, c_cmdoe;
    wire [3:0] c_dat, c_datoe;
    pullup (sd_cmd);
    pullup (sd_dat[0]);
    pullup (sd_dat[1]);
    pullup (sd_dat[2]);
    pullup (sd_dat[3]);
    assign sd_cmd    = c_cmdoe    ? c_cmd    : 1'bz;
    assign sd_dat[0] = c_datoe[0] ? c_dat[0] : 1'bz;
    assign sd_dat[1] = c_datoe[1] ? c_dat[1] : 1'bz;
    assign sd_dat[2] = c_datoe[2] ? c_dat[2] : 1'bz;
    assign sd_dat[3] = c_datoe[3] ? c_dat[3] : 1'bz;
    sdcard4 #(.NBLK(NBLK), .HC(1)) u_card (.clk(sd_clk), .cmd(sd_cmd), .dat(sd_dat),
        .cmd_c(c_cmd), .cmd_coe(c_cmdoe), .dat_c(c_dat), .dat_coe(c_datoe));

    // UART receiver
    localparam real BIT = 1.0e9 / BAUD;
    reg [7:0]   ch;
    reg [127:0] tail = 0;
    integer     nout = 0, j;
    always @(negedge uart_rxd_out) begin : rx
        #(BIT * 1.5);
        for (j = 0; j < 8; j = j + 1) begin
            ch[j] = uart_rxd_out;
            #(BIT);
        end
        if (uart_rxd_out !== 1'b1) $display("tb_board: framing error");
        $write("%c", ch);
        tail = {tail[119:0], ch};
        nout = nout + 1;
    end

    reg [1023:0] fname;
    reg [127:0]  stopstr, stopmask;
    integer      got, k, maxus, us;
    reg          done;

    initial begin
        if (!$value$plusargs("card=%s", fname)) begin
            $display("tb_board: need +card=FILE");
            $finish;
        end
        u_card.load(fname, got);
        $display("tb_board: card %0d bytes loaded", got);
        stopstr = "Mem.";
        if ($value$plusargs("stopstr=%s", stopstr)) ;
        stopmask = 0;
        for (k = 0; k < 16; k = k + 1)
            if (stopstr[8 * k +: 8] != 8'h00) stopmask[8 * k +: 8] = 8'hFF;
        if (!$value$plusargs("maxus=%d", maxus)) maxus = 250000;
        done = 0;
        us = 0;
        while (!done && us < maxus) begin
            #1000;
            us = us + 1;
            if ((tail & stopmask) == stopstr) done = 1;
            if (us % 5000 == 0)
                $display("\ntb_board: %0d us, card reads %0d, console %0d, led %b", us,
                         u_card.reads, nout, led);
        end
        $display("");
        $display("tb_board: %0d us of board time; card reads %0d writes %0d violations %0d; sram violations %0d; console %0d characters",
                 us, u_card.reads, u_card.writes, u_card.violations, u_ram.violations, nout);
        if (done && u_card.violations == 0 && u_ram.violations == 0)
            $display("PASS");
        else
            $display("FAIL");
        $finish;
    end

endmodule

`default_nettype wire
