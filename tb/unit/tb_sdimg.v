`timescale 1ns / 1ps
// tb_sdimg.v - a card written by tools/sdimg.py, through sdspi.
//
// Run by sim/sdimg_test.py, which writes the card file with the tool and
// checks what this bench saves. Plusargs:
//   +card=FILE  raw card file (sdimg.py write --base BASE)
//   +img=FILE   the sim990 image it was written from
//   +out=FILE   the card after this bench's writes
// Steps: initialise an SDHC card model loaded from +card; check that the
// geometry sdspi takes from the volume header matches the image's header;
// read sectors 0, 1, the last one and NRD random ones through the block port
// and compare each word with the image file; write NWR sectors (0, the last
// one and random ones) with the pattern below, printing "wrote N" for each;
// read them back; save the card to +out. The driver then reads +out with
// sdimg.py and expects the image with exactly those sectors changed.
//
// Written pattern, word i of sector n: (n * 31 + i * 257) ^ >C3A5 (16 bits).
// Prints PASS or FAIL.

module tb_sdimg;
    parameter integer NBLK = 4096;
    parameter integer BASE = 3;
    localparam integer NRD = 40;
    localparam integer NWR = 6;

    reg clk = 0;
    reg rst = 1;
    always #5 clk = ~clk;

    reg         req, we, rready, wvalid;
    reg  [31:0] lba;
    reg  [15:0] wdata;
    wire        rvalid, wready, done, berr, rdy, fail, hc, gok;
    wire [10:0] gcyl;
    wire [4:0]  ghd;
    wire [7:0]  gspt;
    wire [9:0]  govh;
    wire        gblk;
    wire [15:0] rdata;
    wire        sclk, mosi, miso, cs_n;

    sdspi #(.SLOW_HALF(125), .FAST_HALF(2), .PWRUP_CLKS(100), .INIT_TRIES(50),
            .TOKEN_TRIES(2000), .BUSY_TRIES(5000)) u_s (
        .clk(clk), .rst(rst), .base(BASE[31:0]), .ready(rdy), .failed(fail), .card_hc(hc),
        .g_ok(gok), .g_cyls(gcyl), .g_heads(ghd), .g_spt(gspt), .g_ovh(govh), .g_blk(gblk),
        .b_req(req), .b_we(we), .b_lba(lba), .b_rvalid(rvalid), .b_rdata(rdata),
        .b_rready(rready), .b_wvalid(wvalid), .b_wdata(wdata), .b_wready(wready),
        .b_done(done), .b_err(berr),
        .sd_sclk(sclk), .sd_mosi(mosi), .sd_miso(miso), .sd_cs_n(cs_n));
    sdcard #(.NBLK(NBLK), .HC(1)) u_c (.sclk(sclk), .mosi(mosi), .cs_n(cs_n), .miso(miso));

    reg [1023:0] card_f, img_f, out_f;
    integer fd, got, checks, errors, seed, i, j, n, t, wn, nsec;
    integer cyls, heads, spt, ovh, slen;
    reg [7:0]  hb [0:15];
    reg [15:0] exp [0:143];
    reg [15:0] wbuf [0:143];
    integer    wlist [0:NWR-1];

    task fail_msg;
        input [8*64-1:0] what;
        begin
            errors = errors + 1;
            $display("sector %0d: %0s", lba, what);
        end
    endtask

    // expected contents of sector nn, from the image file
    task img_sector;
        input integer nn;
        integer r, hi, lo;
        begin
            r = $fseek(fd, 16 + nn * (288 + ovh), 0);
            for (j = 0; j < 144; j = j + 1) begin
                hi = $fgetc(fd);
                lo = $fgetc(fd);
                exp[j] = {hi[7:0], lo[7:0]};
            end
        end
    endtask

    function [15:0] pat;
        input integer nn, ii;
        pat = (nn * 31 + ii * 257) ^ 16'hC3A5;
    endfunction

    // one request: a read checked against exp[], or a write of wbuf[]
    task block;
        input        write;
        input [31:0] blk;
        integer      cyc;
        begin
            lba <= blk; we <= write; rready <= 1'b0; wvalid <= 1'b0;
            wn = 0;
            @(posedge clk);
            req <= 1'b1;
            cyc = 0;
            while (!done && cyc < 400000) begin
                @(posedge clk);
                cyc = cyc + 1;
                if (!write && rvalid && rready) begin
                    checks = checks + 1;
                    if (rdata !== exp[wn]) begin
                        fail_msg("read data wrong");
                        $display("  word %0d: got %04X, expected %04X", wn, rdata, exp[wn]);
                    end
                    wn = wn + 1;
                end
                if (write && wvalid && wready) begin
                    wn = wn + 1;
                    wvalid <= 1'b0;
                end else if (write && !wvalid && wn < 144 && ($random(seed) & 3) != 0) begin
                    wvalid <= 1'b1;
                    wdata  <= wbuf[wn];
                end
                rready <= ($random(seed) & 3) != 0;
            end
            checks = checks + 1;
            if (!done) fail_msg("no b_done");
            else if (berr) fail_msg("b_err");
            else if (wn != 144) fail_msg("not 144 words moved");
            req <= 1'b0; rready <= 1'b0; wvalid <= 1'b0;
            @(posedge clk);
            while (done) @(posedge clk);
        end
    endtask

    initial begin
        checks = 0; errors = 0; seed = 1234;
        req = 0; we = 0; lba = 0; rready = 0; wvalid = 0; wdata = 0;
        if (!$value$plusargs("card=%s", card_f) || !$value$plusargs("img=%s", img_f)
            || !$value$plusargs("out=%s", out_f)) begin
            $display("tb_sdimg: need +card= +img= +out=");
            $display("FAIL");
            $finish;
        end
        u_c.load(card_f, got);
        $display("tb_sdimg: %0d card bytes loaded", got);
        fd = $fopen(img_f, "rb");
        if (fd == 0) begin
            $display("tb_sdimg: cannot open the image");
            $display("FAIL");
            $finish;
        end
        for (i = 0; i < 16; i = i + 1) begin
            n = $fgetc(fd);
            hb[i] = n[7:0];
        end
        cyls  = {hb[0], hb[1], hb[2], hb[3]};
        heads = {hb[4], hb[5], hb[6], hb[7]};
        spt   = hb[11];
        ovh   = {hb[8], hb[9], hb[10]};
        slen  = {hb[12], hb[13], hb[14], hb[15]};
        nsec  = cyls * heads * spt;
        $display("tb_sdimg: image %0d cylinders, %0d heads, %0d sectors, overhead %0d, length %0d: %0d sectors",
                 cyls, heads, spt, ovh, slen, nsec);
        if ((BASE + 1 + nsec) * 512 > got) begin
            $display("tb_sdimg: the card file is too short for the image (or NBLK too small)");
            $display("FAIL");
            $finish;
        end

        repeat (5) @(posedge clk);
        rst = 0;
        t = 0;
        while (!rdy && !fail && t < 3000000) begin
            @(posedge clk);
            t = t + 1;
        end
        $display("tb_sdimg: ready %b failed %b after %0d clocks; header: g_ok %b, %0d/%0d/%0d, overhead %0d",
                 rdy, fail, t, gok, gcyl, ghd, gspt, govh);
        checks = checks + 2;
        if (!rdy) fail_msg("card not ready");
        if (!gok || gcyl != cyls || ghd != heads || gspt != spt || govh != ovh)
            fail_msg("geometry from the volume header differs from the image");

        // reads against the image
        for (i = 0; i < NRD + 3; i = i + 1) begin
            n = (i == 0) ? 0 : (i == 1) ? 1 : (i == 2) ? nsec - 1
                : $unsigned($random(seed)) % nsec;
            img_sector(n);
            block(1'b0, n);
        end

        // writes, then read back
        for (i = 0; i < NWR; i = i + 1) begin
            wlist[i] = (i == 0) ? 0 : (i == 1) ? nsec - 1 : 2 + $unsigned($random(seed)) % (nsec - 3);
            for (j = 0; j < 144; j = j + 1) wbuf[j] = pat(wlist[i], j);
            block(1'b1, wlist[i]);
            $display("wrote %0d", wlist[i]);
        end
        for (i = 0; i < NWR; i = i + 1) begin
            for (j = 0; j < 144; j = j + 1) exp[j] = pat(wlist[i], j);
            block(1'b0, wlist[i]);
        end
        $fclose(fd);

        u_c.save(out_f, (BASE + 1 + nsec) * 512);
        $display("tb_sdimg: card model: violations %0d, reads %0d, writes %0d",
                 u_c.violations, u_c.reads, u_c.writes);
        errors = errors + u_c.violations;
        $display("tb_sdimg: %0d checks, %0d errors", checks, errors);
        if (errors == 0) $display("PASS"); else $display("FAIL");
        $finish;
    end

endmodule
