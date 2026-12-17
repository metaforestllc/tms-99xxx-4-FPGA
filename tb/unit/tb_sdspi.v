`timescale 1ns / 1ps
// tb_sdspi.v - sdspi against the behavioural SD card (tb/models/sdcard.v).
//
// Four controllers on four cards, all reset together at 100 MHz:
//   0  SDHC (block addresses), fast clock = clk/4 (25 MHz, the SPI limit)
//   1  SDSC version 2 (byte addresses, CMD16), fast clock = clk/6
//   2  SDSC version 1 (CMD8 illegal), fast clock = clk/4
//   3  no card: initialisation must fail, and a request must end with b_err
// For cards 0-2: the addressing mode seen (card_hc), then random reads and
// writes through the block port with random handshake delays and random card
// timing (NCR, read token wait, write busy), each read checked against a
// reference copy; then the error paths: a block past the end of the card,
// a read error token, a rejected write; a normal read after each.
// The volume starts at card block BASE. The card model reports its own
// protocol checks (init clock speed, CRC7, zero fill, busy) as violations.
// Prints PASS or FAIL.

module tb_sdspi;
    localparam integer NBLK = 64;
    localparam integer BASE = 3;
    localparam integer NOPS = 40;

    reg clk = 0;
    reg rst = 1;
    always #5 clk = ~clk;

    reg  [3:0]  req;
    reg         we;
    reg  [31:0] lba;
    reg         rready, wvalid;
    reg  [15:0] wdata;
    wire [3:0]  rvalid, wready, done, berr, rdy, fail, hc, gok;
    wire [10:0] gc0, gc1, gc2, gc3;
    wire [4:0]  gh0, gh1, gh2, gh3;
    wire [7:0]  gs0, gs1, gs2, gs3;
    wire [9:0]  go0, go1, go2, go3;
    wire [3:0]  gbk;
    wire [15:0] rd0, rd1, rd2, rd3;
    wire [3:0]  sclk, mosi, miso, cs_n;

    sdspi #(.SLOW_HALF(125), .FAST_HALF(2), .PWRUP_CLKS(100), .INIT_TRIES(50),
            .TOKEN_TRIES(2000), .BUSY_TRIES(5000)) u_s0 (
        .clk(clk), .rst(rst), .base(BASE), .ready(rdy[0]), .failed(fail[0]), .card_hc(hc[0]),
        .g_ok(gok[0]), .g_cyls(gc0), .g_heads(gh0), .g_spt(gs0), .g_ovh(go0), .g_blk(gbk[0]),
        .b_req(req[0]), .b_we(we), .b_lba(lba), .b_rvalid(rvalid[0]), .b_rdata(rd0),
        .b_rready(rready), .b_wvalid(wvalid), .b_wdata(wdata), .b_wready(wready[0]),
        .b_done(done[0]), .b_err(berr[0]),
        .sd_sclk(sclk[0]), .sd_mosi(mosi[0]), .sd_miso(miso[0]), .sd_cs_n(cs_n[0]));
    sdcard #(.NBLK(NBLK), .HC(1)) u_c0 (.sclk(sclk[0]), .mosi(mosi[0]), .cs_n(cs_n[0]), .miso(miso[0]));

    sdspi #(.SLOW_HALF(125), .FAST_HALF(3), .PWRUP_CLKS(100), .INIT_TRIES(50),
            .TOKEN_TRIES(2000), .BUSY_TRIES(5000)) u_s1 (
        .clk(clk), .rst(rst), .base(BASE), .ready(rdy[1]), .failed(fail[1]), .card_hc(hc[1]),
        .g_ok(gok[1]), .g_cyls(gc1), .g_heads(gh1), .g_spt(gs1), .g_ovh(go1), .g_blk(gbk[1]),
        .b_req(req[1]), .b_we(we), .b_lba(lba), .b_rvalid(rvalid[1]), .b_rdata(rd1),
        .b_rready(rready), .b_wvalid(wvalid), .b_wdata(wdata), .b_wready(wready[1]),
        .b_done(done[1]), .b_err(berr[1]),
        .sd_sclk(sclk[1]), .sd_mosi(mosi[1]), .sd_miso(miso[1]), .sd_cs_n(cs_n[1]));
    sdcard #(.NBLK(NBLK), .HC(0)) u_c1 (.sclk(sclk[1]), .mosi(mosi[1]), .cs_n(cs_n[1]), .miso(miso[1]));

    sdspi #(.SLOW_HALF(125), .FAST_HALF(2), .PWRUP_CLKS(100), .INIT_TRIES(50),
            .TOKEN_TRIES(2000), .BUSY_TRIES(5000)) u_s2 (
        .clk(clk), .rst(rst), .base(BASE), .ready(rdy[2]), .failed(fail[2]), .card_hc(hc[2]),
        .g_ok(gok[2]), .g_cyls(gc2), .g_heads(gh2), .g_spt(gs2), .g_ovh(go2), .g_blk(gbk[2]),
        .b_req(req[2]), .b_we(we), .b_lba(lba), .b_rvalid(rvalid[2]), .b_rdata(rd2),
        .b_rready(rready), .b_wvalid(wvalid), .b_wdata(wdata), .b_wready(wready[2]),
        .b_done(done[2]), .b_err(berr[2]),
        .sd_sclk(sclk[2]), .sd_mosi(mosi[2]), .sd_miso(miso[2]), .sd_cs_n(cs_n[2]));
    sdcard #(.NBLK(NBLK), .HC(0), .V1(1)) u_c2 (.sclk(sclk[2]), .mosi(mosi[2]), .cs_n(cs_n[2]), .miso(miso[2]));

    sdspi #(.SLOW_HALF(125), .FAST_HALF(1), .PWRUP_CLKS(100), .INIT_TRIES(50),
            .TOKEN_TRIES(2000), .BUSY_TRIES(5000)) u_s3 (
        .clk(clk), .rst(rst), .base(BASE), .ready(rdy[3]), .failed(fail[3]), .card_hc(hc[3]),
        .g_ok(gok[3]), .g_cyls(gc3), .g_heads(gh3), .g_spt(gs3), .g_ovh(go3), .g_blk(gbk[3]),
        .b_req(req[3]), .b_we(we), .b_lba(lba), .b_rvalid(rvalid[3]), .b_rdata(rd3),
        .b_rready(rready), .b_wvalid(wvalid), .b_wdata(wdata), .b_wready(wready[3]),
        .b_done(done[3]), .b_err(berr[3]),
        .sd_sclk(sclk[3]), .sd_mosi(mosi[3]), .sd_miso(miso[3]), .sd_cs_n(cs_n[3]));
    sdcard #(.NBLK(NBLK), .PRESENT(0)) u_c3 (.sclk(sclk[3]), .mosi(mosi[3]), .cs_n(cs_n[3]), .miso(miso[3]));

    // reference contents: card k, card block n, word i
    reg [15:0] ref [0:3*NBLK*256-1];
    reg [15:0] wbuf [0:255];
    integer checks, errors, k, n, i, op, t, seed, wn;

    function [15:0] rdk;
        input integer kk;
        case (kk)
            0: rdk = rd0;
            1: rdk = rd1;
            2: rdk = rd2;
            default: rdk = rd3;
        endcase
    endfunction

    task fail_msg;
        input [8*64-1:0] what;
        begin
            errors = errors + 1;
            $display("card %0d lba %0d: %0s", k, lba, what);
        end
    endtask

    task knobs;                         // random card timing for card k
        input integer kk;
        integer a, b, c;
        begin
            a = $unsigned($random(seed)) % 9;
            b = $unsigned($random(seed)) % 31;
            c = $unsigned($random(seed)) % 41;
            case (kk)
                0: begin u_c0.ncr = a; u_c0.tok_wait = b; u_c0.busy_bytes = c; end
                1: begin u_c1.ncr = a; u_c1.tok_wait = b; u_c1.busy_bytes = c; end
                2: begin u_c2.ncr = a; u_c2.tok_wait = b; u_c2.busy_bytes = c; end
                default: ;
            endcase
        end
    endtask

    task set_bad;                       // read error and rejected write blocks
        input integer kk, brd, bwr;
        case (kk)
            0: begin u_c0.bad_rd = brd; u_c0.bad_wr = bwr; end
            1: begin u_c1.bad_rd = brd; u_c1.bad_wr = bwr; end
            2: begin u_c2.bad_rd = brd; u_c2.bad_wr = bwr; end
            default: ;
        endcase
    endtask

    // volume header in card kk's block BASE (decision 53); good = 0 spoils the marker
    // card BLKC holds a block volume: every request moves the whole block
    localparam integer BLKC = 1;
    function integer nwf;
        input integer kk;
        nwf = (kk == BLKC) ? 256 : 144;
    endfunction

    reg [7:0] hb [0:23];
    task hdr;
        input integer kk, cyls, heads, spt, ovh, good;
        integer j;
        begin
            {hb[0], hb[1], hb[2], hb[3], hb[4], hb[5], hb[6], hb[7]} = good ? "TI990DSK" : "TI990DSX";
            {hb[8], hb[9], hb[10], hb[11]}   = cyls;
            {hb[12], hb[13], hb[14], hb[15]} = heads;
            {hb[16], hb[17], hb[18], hb[19]} = (ovh << 8) | spt;
            {hb[20], hb[21], hb[22], hb[23]} = (kk == BLKC) ? 512 : 288;   // card BLKC: a block volume (decision 80)
            for (j = 0; j < 512; j = j + 1)
                case (kk)
                    0: u_c0.mem[BASE * 512 + j] = j < 24 ? hb[j] : 8'h00;
                    1: u_c1.mem[BASE * 512 + j] = j < 24 ? hb[j] : 8'h00;
                    2: u_c2.mem[BASE * 512 + j] = j < 24 ? hb[j] : 8'h00;
                    default: ;
                endcase
        end
    endtask

    // one block request on controller kk; returns with req dropped
    task block;
        input integer kk;
        input         write;
        input [31:0]  blk;
        input         want_err;
        integer       cyc;
        reg           e;
        begin
            lba    <= blk;
            we     <= write;
            rready <= 1'b0;
            wvalid <= 1'b0;
            wn = 0;
            @(posedge clk);
            req[kk] <= 1'b1;
            cyc = 0;
            while (!done[kk] && cyc < 2000000) begin
                @(posedge clk);
                cyc = cyc + 1;
                if (!write && rvalid[kk] && rready) begin
                    checks = checks + 1;
                    if (!want_err && rdk(kk) !== ref[(kk * NBLK + BASE + 1 + blk) * 256 + wn]) begin
                        fail_msg("read data wrong");
                        $display("  word %0d: got %04X, expected %04X", wn, rdk(kk),
                                 ref[(kk * NBLK + BASE + 1 + blk) * 256 + wn]);
                    end
                    wn = wn + 1;
                end
                if (write && wvalid && wready[kk]) begin
                    wn = wn + 1;
                    wvalid <= 1'b0;
                end else if (write && !wvalid && wn < nwf(kk) && ($random(seed) & 3) != 0) begin
                    wvalid <= 1'b1;
                    wdata  <= wbuf[wn];
                end
                rready <= ($random(seed) & 3) != 0;
            end
            e = berr[kk];
            checks = checks + 1;
            if (!done[kk]) fail_msg("no b_done");
            else if (e != want_err) fail_msg(want_err ? "expected b_err" : "unexpected b_err");
            else if (!want_err && wn != nwf(kk)) fail_msg("not all the words moved");
            if (write && !e)
                for (i = 0; i < nwf(kk); i = i + 1) ref[(kk * NBLK + BASE + 1 + blk) * 256 + i] = wbuf[i];
            req[kk] <= 1'b0;
            rready  <= 1'b0;
            wvalid  <= 1'b0;
            @(posedge clk);
            cyc = 0;
            while (done[kk] && cyc < 100) begin
                @(posedge clk);
                cyc = cyc + 1;
            end
            checks = checks + 1;
            if (done[kk]) fail_msg("b_done stays high after b_req drops");
        end
    endtask

    initial begin
        checks = 0; errors = 0; seed = 99;
        req = 0; we = 0; lba = 0; rready = 0; wvalid = 0; wdata = 0;
        for (k = 0; k < 3; k = k + 1)
            for (n = 0; n < NBLK; n = n + 1)
                for (i = 0; i < 256; i = i + 1)       // the card model's bytes 288-511 are >EE
                    ref[(k * NBLK + n) * 256 + i] = (i < 144) ? {n[7:0], i[7:0]} : 16'hEEEE;
        hdr(0, 815, 5, 38, 0, 1);
        hdr(1, 408, 2, 20, 96, 1);
        u_c1.blkvol = 1;
        hdr(2, 815, 5, 38, 0, 0);
        repeat (5) @(posedge clk);
        rst = 0;

        // initialisation
        t = 0;
        while (!(rdy[0] && rdy[1] && rdy[2] && fail[3]) && t < 3000000) begin
            @(posedge clk);
            t = t + 1;
        end
        $display("tb_sdspi: initialised after %0d clocks; ready %b failed %b hc %b",
                 t, rdy, fail, hc);
        checks = checks + 4;
        k = 0;
        if (rdy[2:0] != 3'b111 || fail[2:0] != 3'b000) fail_msg("cards 0-2 not ready");
        if (!fail[3] || rdy[3]) fail_msg("missing card not reported");
        if (hc[2:0] != 3'b001) fail_msg("wrong addressing mode");
        // volume headers: card 0 DS50, card 1 DS10 (overhead 96), card 2 bad marker
        checks = checks + 3;
        if (gok[2:0] != 3'b011) fail_msg("g_ok wrong");
        checks = checks + 1;
        if (gbk[1:0] != 2'b10) fail_msg("g_blk wrong");
        if (gc0 != 815 || gh0 != 5 || gs0 != 38 || go0 != 0) fail_msg("card 0 geometry wrong");
        if (gc1 != 408 || gh1 != 2 || gs1 != 20 || go1 != 96) fail_msg("card 1 geometry wrong");

        for (k = 0; k < 3; k = k + 1) begin
            for (op = 0; op < NOPS; op = op + 1) begin
                knobs(k);
                n = $unsigned($random(seed)) % (NBLK - BASE - 1);
                if ($random(seed) & 1) begin
                    for (i = 0; i < 256; i = i + 1) wbuf[i] = $random(seed);
                    block(k, 1'b1, n, 1'b0);
                end else
                    block(k, 1'b0, n, 1'b0);
            end
            // every block written so far reads back
            for (n = 0; n < 6; n = n + 1) block(k, 1'b0, n, 1'b0);
            // past the end of the card
            block(k, 1'b0, NBLK - BASE - 1, 1'b1);
            block(k, 1'b1, NBLK - BASE - 1, 1'b1);
            block(k, 1'b0, 5, 1'b0);
            // read error token, rejected write
            set_bad(k, BASE + 1 + 7, BASE + 1 + 8);
            block(k, 1'b0, 7, 1'b1);
            for (i = 0; i < 256; i = i + 1) wbuf[i] = 16'hDEAD;
            block(k, 1'b1, 8, 1'b1);
            set_bad(k, -1, -1);
            block(k, 1'b0, 8, 1'b0);            // unchanged by the rejected write
            block(k, 1'b0, 7, 1'b0);
        end

        // no card: a request ends with b_err
        k = 3;
        block(3, 1'b0, 0, 1'b1);

        $display("tb_sdspi: card model: violations %0d %0d %0d %0d; reads %0d %0d %0d; writes %0d %0d %0d",
                 u_c0.violations, u_c1.violations, u_c2.violations, u_c3.violations,
                 u_c0.reads, u_c1.reads, u_c2.reads, u_c0.writes, u_c1.writes, u_c2.writes);
        errors = errors + u_c0.violations + u_c1.violations + u_c2.violations + u_c3.violations;
        $display("tb_sdspi: %0d checks, %0d errors", checks, errors);
        if (errors == 0) $display("PASS"); else $display("FAIL");
        $finish;
    end

endmodule
