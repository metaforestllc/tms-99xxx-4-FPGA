`timescale 1ns / 1ps
// tb_sdbus.v - sdbus against the behavioural SD bus-mode card
// (tb/models/sdcard4.v), at 100 MHz.
//
// Five controllers on five cards:
//   0  SDHC, 4-bit bus, card clock clk/4 (25 MHz)
//   1  SDSC version 2 (byte addresses, CMD16), 4-bit bus, clk/6
//   2  SDSC version 1 (no CMD8 answer), WIDE = 0: the 1-bit bus, clk/4
//   3  SDHC with DAT1 and DAT2 not connected: the volume header read fails on
//      the 4-bit bus, and the controller must start again on the 1-bit bus
//   4  no card: start-up must fail, and a request must end with b_err
// Cards 0-3: addressing mode, bus width, volume header; then random reads and
// writes through the block port with random handshake delays and card timing
// (NCR, NAC including data before the response ends, write busy), each read
// checked against a reference copy; then the error paths: a block past the
// end of the card, a read with a bad CRC16, a rejected write, ADDRESS_ERROR;
// after each the card must have been started again (decision 58), and a
// normal read must follow. The lines are resolved here (host, card, pull-up);
// both driving one line at once counts as an error. The card model reports
// its own protocol checks. Prints PASS or FAIL.

module tb_sdbus;
    localparam integer NBLK = 64;
    localparam integer BASE = 3;
    localparam integer NOPS = 30;
    localparam integer NC   = 5;

    reg clk = 0;
    reg rst = 1;
    always #5 clk = ~clk;

    reg  [NC-1:0] req;
    reg           we;
    reg  [31:0]   lba;
    reg           rready, wvalid;
    reg  [15:0]   wdata;
    wire [NC-1:0] rvalid, wready, done, berr, rdy, fail, hc, wide, gok;
    wire [15:0]   rd [0:NC-1];
    wire [10:0]   gc [0:NC-1];
    wire [4:0]    gh [0:NC-1];
    wire [7:0]    gs [0:NC-1];
    wire [9:0]    go [0:NC-1];
    wire [NC-1:0] gbk;
    integer       clash;

    genvar g;
    generate for (g = 0; g < NC; g = g + 1) begin : p
        localparam integer HCP = (g == 1 || g == 2) ? 0 : 1;
        localparam integer V1P = (g == 2) ? 1 : 0;
        localparam integer PRP = (g == 4) ? 0 : 1;
        localparam integer OPP = (g == 3) ? 1 : 0;
        localparam integer FHP = (g == 1) ? 3 : 2;
        localparam integer WDP = (g == 2) ? 0 : 1;
        wire       sclk, h_cmd, h_cmdoe, c_cmd, c_cmdoe, cmd;
        wire [3:0] h_dat, h_datoe, c_dat, c_datoe, dat;
        assign cmd = h_cmdoe ? h_cmd : c_cmdoe ? c_cmd : 1'b1;
        assign dat[0] = h_datoe[0] ? h_dat[0] : c_datoe[0] ? c_dat[0] : 1'b1;
        assign dat[1] = h_datoe[1] ? h_dat[1] : c_datoe[1] ? c_dat[1] : 1'b1;
        assign dat[2] = h_datoe[2] ? h_dat[2] : c_datoe[2] ? c_dat[2] : 1'b1;
        assign dat[3] = h_datoe[3] ? h_dat[3] : c_datoe[3] ? c_dat[3] : 1'b1;
        always @(posedge clk)
            if ((h_cmdoe && c_cmdoe) || (h_datoe & c_datoe) != 4'h0) begin
                clash = clash + 1;
                if (clash < 5) $display("tb_sdbus: card %0d: host and card drive a line together at %0t", g, $time);
            end

        sdbus #(.SLOW_HALF(125), .FAST_HALF(FHP), .PWRUP_CLKS(100), .WIDE(WDP), .INIT_TRIES(50),
                .NAC_SLOTS(2000), .BUSY_SLOTS(5000)) u_s (
            .clk(clk), .rst(rst), .base(BASE), .ready(rdy[g]), .failed(fail[g]), .card_hc(hc[g]),
            .wide(wide[g]), .g_ok(gok[g]), .g_cyls(gc[g]), .g_heads(gh[g]), .g_spt(gs[g]), .g_ovh(go[g]), .g_blk(gbk[g]),
            .b_req(req[g]), .b_we(we), .b_lba(lba), .b_rvalid(rvalid[g]), .b_rdata(rd[g]),
            .b_rready(rready), .b_wvalid(wvalid), .b_wdata(wdata), .b_wready(wready[g]),
            .b_done(done[g]), .b_err(berr[g]),
            .sd_clk(sclk), .sd_cmd_o(h_cmd), .sd_cmd_oe(h_cmdoe), .sd_cmd_i(cmd),
            .sd_dat_o(h_dat), .sd_dat_oe(h_datoe), .sd_dat_i(dat));
        sdcard4 #(.NBLK(NBLK), .HC(HCP), .V1(V1P), .PRESENT(PRP), .DAT12_OPEN(OPP)) u_c (
            .clk(sclk), .cmd(cmd), .dat(dat), .cmd_c(c_cmd), .cmd_coe(c_cmdoe),
            .dat_c(c_dat), .dat_coe(c_datoe));
    end endgenerate

    reg [15:0] ref [0:4*NBLK*256-1];
    reg [15:0] wbuf [0:255];
    integer checks, errors, k, n, i, op, t, seed, wn, c0;

    task fail_msg;
        input [8*64-1:0] what;
        begin
            errors = errors + 1;
            $display("card %0d lba %0d: %0s", k, lba, what);
        end
    endtask

    // card model access by number
    task knobs;
        input integer kk;
        integer a, b, c;
        begin
            a = 2 + $unsigned($random(seed)) % 63;
            b = 2 + $unsigned($random(seed)) % 300;
            c = $unsigned($random(seed)) % 41;
            case (kk)
                0: begin p[0].u_c.ncr = a; p[0].u_c.nac = b; p[0].u_c.busy_clks = c; end
                1: begin p[1].u_c.ncr = a; p[1].u_c.nac = b; p[1].u_c.busy_clks = c; end
                2: begin p[2].u_c.ncr = a; p[2].u_c.nac = b; p[2].u_c.busy_clks = c; end
                3: begin p[3].u_c.ncr = a; p[3].u_c.nac = b; p[3].u_c.busy_clks = c; end
                default: ;
            endcase
        end
    endtask

    task set_bad;
        input integer kk, brd, bwr, bcmd;
        case (kk)
            0: begin p[0].u_c.bad_rd = brd; p[0].u_c.bad_wr = bwr; p[0].u_c.bad_cmd = bcmd; end
            1: begin p[1].u_c.bad_rd = brd; p[1].u_c.bad_wr = bwr; p[1].u_c.bad_cmd = bcmd; end
            2: begin p[2].u_c.bad_rd = brd; p[2].u_c.bad_wr = bwr; p[2].u_c.bad_cmd = bcmd; end
            3: begin p[3].u_c.bad_rd = brd; p[3].u_c.bad_wr = bwr; p[3].u_c.bad_cmd = bcmd; end
            default: ;
        endcase
    endtask

    function integer cmd0s;
        input integer kk;
        case (kk)
            0: cmd0s = p[0].u_c.cmd0s;
            1: cmd0s = p[1].u_c.cmd0s;
            2: cmd0s = p[2].u_c.cmd0s;
            3: cmd0s = p[3].u_c.cmd0s;
            default: cmd0s = 0;
        endcase
    endfunction

    task setmem;
        input integer kk, a;
        input [7:0]   v;
        case (kk)
            0: p[0].u_c.mem[a] = v;
            1: p[1].u_c.mem[a] = v;
            2: p[2].u_c.mem[a] = v;
            3: p[3].u_c.mem[a] = v;
            default: ;
        endcase
    endtask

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
            for (j = 0; j < 512; j = j + 1) setmem(kk, BASE * 512 + j, j < 24 ? hb[j] : 8'h00);
        end
    endtask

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
            while (!done[kk] && cyc < 4000000) begin
                @(posedge clk);
                cyc = cyc + 1;
                if (!write && rvalid[kk] && rready) begin
                    checks = checks + 1;
                    if (!want_err && rd[kk] !== ref[(kk * NBLK + BASE + 1 + blk) * 256 + wn]) begin
                        fail_msg("read data wrong");
                        $display("  word %0d: got %04X, expected %04X", wn, rd[kk],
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

    // an error request: b_err, and the card started again
    task errblock;
        input integer kk;
        input         write;
        input [31:0]  blk;
        begin
            c0 = cmd0s(kk);
            block(kk, write, blk, 1'b1);
            checks = checks + 1;
            if (cmd0s(kk) != c0 + 1) fail_msg("card not started again after the error");
        end
    endtask

    initial begin
        checks = 0; errors = 0; seed = 7; clash = 0;
        req = 0; we = 0; lba = 0; rready = 0; wvalid = 0; wdata = 0;
        for (k = 0; k < 4; k = k + 1)
            for (n = 0; n < NBLK; n = n + 1)
                for (i = 0; i < 256; i = i + 1)       // the card model's bytes 288-511 are >EE
                    ref[(k * NBLK + n) * 256 + i] = (i < 144) ? {n[7:0], i[7:0]} : 16'hEEEE;
        hdr(0, 815, 5, 38, 0, 1);
        hdr(1, 408, 2, 20, 96, 1);
        p[BLKC].u_c.blkvol = 1;
        hdr(2, 815, 5, 38, 0, 0);
        hdr(3, 815, 5, 38, 0, 1);
        repeat (5) @(posedge clk);
        rst = 0;

        t = 0;
        while (!(&rdy[3:0] && fail[4]) && t < 20000000) begin
            @(posedge clk);
            t = t + 1;
        end
        $display("tb_sdbus: initialised after %0d clocks; ready %b failed %b hc %b wide %b g_ok %b",
                 t, rdy, fail, hc, wide, gok);
        k = 0;
        checks = checks + 6;
        if (rdy[3:0] != 4'b1111 || fail[3:0] != 4'b0000) fail_msg("cards 0-3 not ready");
        if (!fail[4] || rdy[4]) fail_msg("missing card not reported");
        if (hc[3:0] != 4'b1001) fail_msg("wrong addressing mode");
        if (wide[3:0] != 4'b0011) fail_msg("wrong bus width");
        if (gok[3:0] != 4'b1011) fail_msg("g_ok wrong");
        checks = checks + 1;
        if (gbk[1:0] != 2'b10) fail_msg("g_blk wrong");
        if (gc[0] != 815 || gh[0] != 5 || gs[0] != 38 || go[0] != 0 ||
            gc[1] != 408 || gh[1] != 2 || gs[1] != 20 || go[1] != 96) fail_msg("geometry wrong");

        for (k = 0; k < 4; k = k + 1) begin
            for (op = 0; op < NOPS; op = op + 1) begin
                knobs(k);
                n = $unsigned($random(seed)) % (NBLK - BASE - 1);
                if ($random(seed) & 1) begin
                    for (i = 0; i < 256; i = i + 1) wbuf[i] = $random(seed);
                    block(k, 1'b1, n, 1'b0);
                end else
                    block(k, 1'b0, n, 1'b0);
            end
            for (n = 0; n < 6; n = n + 1) block(k, 1'b0, n, 1'b0);
            errblock(k, 1'b0, NBLK - BASE - 1);         // past the end
            errblock(k, 1'b1, NBLK - BASE - 1);
            block(k, 1'b0, 5, 1'b0);
            set_bad(k, BASE + 1 + 7, BASE + 1 + 8, BASE + 1 + 9);
            errblock(k, 1'b0, 7);                       // CRC16 wrong
            for (i = 0; i < 256; i = i + 1) wbuf[i] = 16'hDEAD;
            errblock(k, 1'b1, 8);                       // write rejected
            errblock(k, 1'b0, 9);                       // ADDRESS_ERROR
            set_bad(k, -1, -1, -1);
            block(k, 1'b0, 8, 1'b0);                    // unchanged by the rejected write
            block(k, 1'b0, 7, 1'b0);
            block(k, 1'b0, 9, 1'b0);
            checks = checks + 1;
            if (wide[k] != (k < 2)) fail_msg("bus width changed by the restarts");
        end

        k = 4;
        block(4, 1'b0, 0, 1'b1);

        $display("tb_sdbus: card model: violations %0d %0d %0d %0d %0d; reads %0d %0d %0d %0d; writes %0d %0d %0d %0d; line clashes %0d",
                 p[0].u_c.violations, p[1].u_c.violations, p[2].u_c.violations, p[3].u_c.violations,
                 p[4].u_c.violations, p[0].u_c.reads, p[1].u_c.reads, p[2].u_c.reads, p[3].u_c.reads,
                 p[0].u_c.writes, p[1].u_c.writes, p[2].u_c.writes, p[3].u_c.writes, clash);
        errors = errors + p[0].u_c.violations + p[1].u_c.violations + p[2].u_c.violations +
                 p[3].u_c.violations + p[4].u_c.violations + clash;
        $display("tb_sdbus: %0d checks, %0d errors", checks, errors);
        if (errors == 0) $display("PASS"); else $display("FAIL");
        $finish;
    end

endmodule
