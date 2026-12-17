`timescale 1ns / 1ps
// tb_disk.v - disk.v on sdspi and the SD card model, including card errors.
//
// The bench plays the CPU on disk.v's register port and answers its DMA
// port from a small memory. Geometry from the volume header: 4 cylinders,
// 2 heads, 4 sectors per track; sector (c, h, s) is card block
// BASE + 1 + (c * 2 + h) * 4 + s.
//
// Each command is started by a write to W7 and must end (W7 bit 0 idle set)
// within TMO clocks: a command that never ends is the failure this bench
// was written for (2026-12-14, on the board: a read whose data token never
// came left disk.v waiting for data for ever).
//   1  read a sector: data, W7 without error
//   2  write a sector: card bytes 0-287 the data, 288-511 zero; no error
//   3  read, the card sends an error token: W7 error (ERRB, DEB), ends
//   4  read, the token comes later than TOKEN_TRIES: W7 error, ends
//   5  read, the card answers CMD17 with an R1 error: W7 error, ends
//   6  write, the card answers CMD24 with an R1 error: W7 error, ends, the
//      block is unchanged
//   7  write, the card rejects the data: W7 error, ends
//   8  read after the errors: data, no error; the block port is idle
// Prints PASS or FAIL.

module tb_disk;
    localparam integer NBLK = 64;
    localparam integer BASE = 0;
    localparam integer TMO  = 500000;

    reg clk = 0;
    reg rst = 1;
    always #5 clk = ~clk;

    // CPU register port
    reg         d_req = 0, d_we = 0;
    reg  [8:0]  d_wa = 0;
    reg  [15:0] d_wdata = 0;
    wire [15:0] d_rdata;
    wire        d_ack, d_nodev;
    // DMA port
    wire        x_req, x_we;
    wire [23:0] x_pa;
    wire [15:0] x_wdata;
    reg         x_ack = 0;
    reg  [15:0] mem [0:4095];
    wire [15:0] x_rdata = mem[x_pa[12:1]];
    always @(posedge clk) begin
        x_ack <= x_req && !x_ack;
        if (x_req && !x_ack && x_we) mem[x_pa[12:1]] <= x_wdata;
    end
    // block port and geometry
    wire        b_req, b_we, b_rvalid, b_rready, b_wvalid, b_wready, b_done, b_err;
    wire [31:0] b_lba;
    wire [15:0] b_rdata, b_wdata;
    wire        rdy, fail, hc, gok, irq;
    wire [10:0] gcyl;
    wire [4:0]  ghd;
    wire [7:0]  gspt;
    wire [9:0]  govh;
    wire        gblk;
    wire        sclk, mosi, miso, cs_n;

    disk u_d (
        .clk(clk), .rst(rst || !rdy), .rst_io(1'b0), .a24(1'b0),
        .g_ok(gok), .g_cyls(gcyl), .g_heads(ghd), .g_spt(gspt), .g_ovh(govh), .g_blk(gblk),
        .d_req(d_req), .d_we(d_we), .d_wa(d_wa), .d_wdata(d_wdata), .d_rdata(d_rdata),
        .d_ack(d_ack), .d_nodev(d_nodev),
        .x_req(x_req), .x_we(x_we), .x_pa(x_pa), .x_wdata(x_wdata), .x_rdata(x_rdata),
        .x_ack(x_ack),
        .b_req(b_req), .b_we(b_we), .b_lba(b_lba), .b_rvalid(b_rvalid), .b_rdata(b_rdata),
        .b_rready(b_rready), .b_wvalid(b_wvalid), .b_wdata(b_wdata), .b_wready(b_wready),
        .b_done(b_done), .b_err(b_err), .irq(irq));
    sdspi #(.SLOW_HALF(125), .FAST_HALF(2), .PWRUP_CLKS(100), .INIT_TRIES(50),
            .TOKEN_TRIES(1000), .BUSY_TRIES(5000)) u_s (
        .clk(clk), .rst(rst), .base(BASE[31:0]), .ready(rdy), .failed(fail), .card_hc(hc),
        .g_ok(gok), .g_cyls(gcyl), .g_heads(ghd), .g_spt(gspt), .g_ovh(govh), .g_blk(gblk),
        .b_req(b_req), .b_we(b_we), .b_lba(b_lba), .b_rvalid(b_rvalid), .b_rdata(b_rdata),
        .b_rready(b_rready), .b_wvalid(b_wvalid), .b_wdata(b_wdata), .b_wready(b_wready),
        .b_done(b_done), .b_err(b_err),
        .sd_sclk(sclk), .sd_mosi(mosi), .sd_miso(miso), .sd_cs_n(cs_n));
    sdcard #(.NBLK(NBLK), .HC(1)) u_c (.sclk(sclk), .mosi(mosi), .cs_n(cs_n), .miso(miso));

    integer checks = 0, errors = 0, i, j;
    reg [15:0] w7, v;
    reg [7:0]  hb [0:23];

    task check;
        input ok;
        input [8*48-1:0] what;
        begin
            checks = checks + 1;
            if (!ok) begin
                errors = errors + 1;
                $display("tb_disk: FAIL %0s", what);
            end
        end
    endtask

    task wreg;
        input [2:0]  r;
        input [15:0] val;
        begin
            @(negedge clk); d_req = 1; d_we = 1; d_wa = {6'd0, r}; d_wdata = val;
            @(posedge clk); @(negedge clk); d_req = 0; d_we = 0;
        end
    endtask

    task rreg;
        input  [2:0]  r;
        output [15:0] val;
        begin
            @(negedge clk); d_req = 1; d_we = 0; d_wa = {6'd0, r};
            @(posedge clk); @(negedge clk); val = d_rdata; d_req = 0;
        end
    endtask

    function integer blk;
        input integer c, h, s;
        blk = BASE + 1 + (c * 2 + h) * 4 + s;
    endfunction

    // run command cmd on (c, h, s), count bytes at address a; w7 = final W7
    task run;
        input [2:0]  cmd;
        input integer c, h, s;
        input [15:0] count, a;
        integer t;
        begin
            $display("tb_disk: @%0t cmd %0d (%0d,%0d,%0d)", $time, cmd, c, h, s);
            wreg(3'd1, {5'd0, cmd, 2'b00, h[5:0]});
            wreg(3'd2, s[15:0]);
            wreg(3'd3, c[15:0]);
            wreg(3'd4, count);
            wreg(3'd5, a);
            wreg(3'd6, 16'h0800);
            wreg(3'd7, 16'h0000);
            t = 0;
            w7 = 16'h0000;
            while (!w7[15] && t < TMO) begin
                repeat (100) @(posedge clk);
                t = t + 100;
                rreg(3'd7, w7);
            end
        end
    endtask

    initial begin
        // volume header
        {hb[0], hb[1], hb[2], hb[3], hb[4], hb[5], hb[6], hb[7]} = "TI990DSK";
        {hb[8], hb[9], hb[10], hb[11]}   = 4;
        {hb[12], hb[13], hb[14], hb[15]} = 2;
        {hb[16], hb[17], hb[18], hb[19]} = 4;
        {hb[20], hb[21], hb[22], hb[23]} = 288;
        for (j = 0; j < 512; j = j + 1) u_c.mem[BASE * 512 + j] = j < 24 ? hb[j] : 8'h00;
        for (i = 0; i < 4096; i = i + 1) mem[i] = 16'hDEAD;
        repeat (10) @(posedge clk);
        rst = 0;
        wait (rdy || fail);
        check(gok, "volume header");
        repeat (10) @(posedge clk);

        // 1 read
        run(3'd2, 0, 0, 1, 16'd288, 16'h0200);
        check(w7[15] && !w7[13], "1 read: W7 idle, no error");
        for (i = 0; i < 144; i = i + 1)
            check(mem[(16'h0200 >> 1) + i] == ((blk(0, 0, 1) << 8) | i), "1 read: data");

        // 2 write
        for (i = 0; i < 144; i = i + 1) mem[(16'h0400 >> 1) + i] = (i * 16'h0101) ^ 16'h5A3C;
        run(3'd3, 1, 1, 3, 16'd288, 16'h0400);
        check(w7[15] && !w7[13], "2 write: W7 idle, no error");
        for (j = 0; j < 512; j = j + 1) begin
            v = (j / 2 * 16'h0101) ^ 16'h5A3C;
            check(u_c.mem[blk(1, 1, 3) * 512 + j] == (j >= 288 ? 8'h00 : j % 2 ? v[7:0] : v[15:8]),
                  "2 write: card bytes");
        end

        // 3 read, error token
        u_c.bad_rd = blk(0, 1, 0);
        run(3'd2, 0, 1, 0, 16'd288, 16'h0600);
        check(w7[15], "3 error token: command ends");
        check(w7[13] && w7[6], "3 error token: W7 error, DEB");
        u_c.bad_rd = -1;

        // 4 read, token too late
        u_c.tok_wait = 1200;                // the model queues at most 2048 bytes
        run(3'd2, 0, 0, 2, 16'd288, 16'h0600);
        check(w7[15], "4 token late: command ends");
        check(w7[13] && w7[6], "4 token late: W7 error, DEB");
        u_c.tok_wait = 2;

        // 5 read, R1 error
        u_c.bad_cmd = blk(0, 0, 3);
        run(3'd2, 0, 0, 3, 16'd288, 16'h0600);
        check(w7[15], "5 CMD17 R1 error: command ends");
        check(w7[13] && w7[6], "5 CMD17 R1 error: W7 error, DEB");

        // 6 write, R1 error
        u_c.bad_cmd = blk(2, 0, 0);
        run(3'd3, 2, 0, 0, 16'd288, 16'h0400);
        check(w7[15], "6 CMD24 R1 error: command ends");
        check(w7[13] && w7[6], "6 CMD24 R1 error: W7 error, DEB");
        for (j = 0; j < 288; j = j + 1)
            check(u_c.mem[blk(2, 0, 0) * 512 + j] == (j % 2 ? j / 2 : blk(2, 0, 0)),
                  "6 CMD24 R1 error: block unchanged");
        u_c.bad_cmd = -1;

        // 7 write, data rejected
        u_c.bad_wr = blk(2, 0, 1);
        run(3'd3, 2, 0, 1, 16'd288, 16'h0400);
        check(w7[15], "7 write rejected: command ends");
        check(w7[13] && w7[6], "7 write rejected: W7 error, DEB");
        u_c.bad_wr = -1;

        // 8 read again
        run(3'd2, 3, 1, 3, 16'd288, 16'h0800);
        check(w7[15] && !w7[13], "8 read after errors: W7 idle, no error");
        for (i = 0; i < 144; i = i + 1)
            check(mem[(16'h0800 >> 1) + i] == ((blk(3, 1, 3) << 8) | i), "8 read after errors: data");
        check(!b_req, "8 block port idle");

        check(u_c.violations == 0, "card model violations");
        $display("tb_disk: %0d checks, %0d errors, card reads %0d writes %0d",
                 checks, errors, u_c.reads, u_c.writes);
        if (errors == 0) $display("PASS"); else $display("FAIL");
        $finish;
    end
endmodule
