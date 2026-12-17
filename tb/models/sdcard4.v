`timescale 1ns / 1ps
// sdcard4.v - behavioural SD card in SD bus mode (1-bit and 4-bit data) for
// the sdbus tests and the system testbenches.
//
// Lines: the testbench resolves CMD and DAT0-3 (host drive, else card drive,
// else the pull-up) and passes the line values in; the card's drive comes
// out on cmd_c/cmd_coe and dat_c/dat_coe. The card samples at the rising
// clock edge and changes its outputs at the falling edge; an output is X
// from the falling edge until T_ODLY after it, so a host that samples too
// soon reads X.
//
// Commands: CMD0, CMD2, CMD3, CMD7, CMD8, CMD16, CMD17, CMD24, CMD55 with
// ACMD6 and ACMD41. Others, and commands in the wrong state, get no
// response (and ILLEGAL_COMMAND in the next status). Card kinds: HC = 1
// block addressing (SDHC), HC = 0 byte addressing (SDSC); V1 = 1 a version
// 1 card (no answer to CMD8); PRESENT = 0 never answers; DAT12_OPEN = 1
// DAT1 and DAT2 not connected (the lines stay at their pull-ups).
//
// Memory and load/save as sdcard.v: NBLK blocks of 512 bytes, word i of
// block n = n << 8 | i for i < 144, bytes >EE after that.
//
// Knobs (any time): ncr (2-64 clocks before a response), nac (clocks from
// the end of CMD17 to its data; may be less than ncr, so data can start
// before the response ends), busy_clks (write busy), sel_busy (CMD7 busy),
// init_loops (ACMD41 answers of "busy"), bad_rd (a block read with a wrong
// CRC16), bad_wr (a block whose write gets CRC status "rejected"), bad_cmd
// (a block whose CMD17/CMD24 gets ADDRESS_ERROR, no data); -1 for none.
//
// Checks, counted in `violations`: clock above 400 kHz before the card has
// its RCA or above 25 MHz after; command CRC7 or end bit wrong; a written
// block whose bytes 288-511 are not zero (decision 52; not on a block
// volume, blkvol set by the test, decision 80); a command started
// while the card sends a response or data, or is busy; DAT0 driven by the
// host during busy; X on a line the card samples. Counters: reads, writes,
// cmd0s (starts of the card).

module sdcard4 #(
    parameter integer NBLK       = 256,
    parameter integer HC         = 1,
    parameter integer V1         = 0,
    parameter integer PRESENT    = 1,
    parameter integer DAT12_OPEN = 0,
    parameter integer T_ODLY     = 14
) (
    input  wire       clk,
    input  wire       cmd,                  // the line
    input  wire [3:0] dat,
    output reg        cmd_c,
    output reg        cmd_coe,
    output reg  [3:0] dat_c,
    output reg  [3:0] dat_coe
);

    reg [7:0] mem [0:NBLK*512-1];
    integer ncr, nac, busy_clks, sel_busy, init_loops, bad_rd, bad_wr, bad_cmd;
    reg     blkvol;                     // a block volume (decision 80): bytes 288-511 are data, set by the test
    integer violations, reads, writes, cmd0s;

    // card state
    localparam C_IDLE = 0, C_READY = 1, C_IDENT = 2, C_STBY = 3, C_TRAN = 4;
    integer   cst, acmd_left, i, n;
    reg       app, ill, w4;
    reg [15:0] rca;
    realtime  last_rise;

    // command input
    reg [47:0] csh;
    integer    cbits;                       // bits of a command collected (0: waiting for a start bit)

    // CMD output: bits with a lead-in delay
    reg        cq [0:255];
    integer    cqn, cqi, cdly;
    // DAT output: units {oe, value}
    reg [7:0]  dq [0:8191];
    integer    dqn, dqi, ddly;
    reg        cvalid, dvalid;              // outputs settled after the falling edge
    reg        c_val;
    reg [3:0]  d_val, d_oe;

    // write reception
    localparam W_OFF = 0, W_START = 1, W_DATA = 2, W_CRC = 3, W_END = 4;
    integer    wst, wn, wlba, busy_left;
    reg [15:0] wcrc [0:3];
    reg [7:0]  wbuf [0:511];
    reg [3:0]  wnib;

    initial begin
        for (n = 0; n < NBLK; n = n + 1)
            for (i = 0; i < 512; i = i + 1)
                mem[n * 512 + i] = (i >= 288) ? 8'hEE : (i % 2 == 0) ? n[7:0] : (i / 2);
        ncr = 2; nac = 4; busy_clks = 6; sel_busy = 3; init_loops = 3;
        bad_rd = -1; bad_wr = -1; bad_cmd = -1;
        violations = 0; reads = 0; writes = 0; blkvol = 0; cmd0s = 0;
        cst = C_IDLE; acmd_left = 0; app = 0; ill = 0; w4 = 0; rca = 16'h0000;
        last_rise = 0; csh = 0; cbits = 0;
        cqn = 0; cqi = 0; cdly = 0; dqn = 0; dqi = 0; ddly = 0;
        cvalid = 1; dvalid = 1; c_val = 1; d_val = 4'hF; d_oe = 0;
        wst = W_OFF; wn = 0; wlba = 0; busy_left = 0;
        cmd_c = 1'b1; cmd_coe = 1'b0; dat_c = 4'hF; dat_coe = 4'h0;
    end

    always @(*) begin
        cmd_c = cvalid ? c_val : 1'bx;
        dat_c = dvalid ? d_val : 4'bxxxx;
    end

    task load;
        input  [1023:0] name;
        output integer  got;
        integer fd, c;
        begin
            got = 0;
            fd = $fopen(name, "rb");
            if (fd == 0)
                $display("sdcard4: cannot open %0s", name);
            else begin
                c = $fgetc(fd);
                while (c != -1 && got < NBLK * 512) begin
                    mem[got] = c[7:0];
                    got = got + 1;
                    c = $fgetc(fd);
                end
                $fclose(fd);
            end
        end
    endtask

    task save;
        input [1023:0] name;
        input integer  nbytes;
        integer fd, k;
        begin
            fd = $fopen(name, "wb");
            if (fd == 0)
                $display("sdcard4: cannot write %0s", name);
            else begin
                for (k = 0; k < nbytes && k < NBLK * 512; k = k + 1)
                    $fwrite(fd, "%c", mem[k]);
                $fclose(fd);
            end
        end
    endtask

    task bad;
        input [8*48-1:0] what;
        begin
            violations = violations + 1;
            $display("sdcard4 %m: %0t: %0s", $time, what);
        end
    endtask

    function [6:0] crc7;
        input [39:0] d;
        integer k;
        reg [6:0] c;
        reg       fb;
        begin
            c = 0;
            for (k = 39; k >= 0; k = k - 1) begin
                fb = d[k] ^ c[6];
                c  = {c[5:0], 1'b0};
                if (fb) c = c ^ 7'h09;
            end
            crc7 = c;
        end
    endfunction

    function [15:0] crc16;
        input [15:0] c;
        input        b;
        crc16 = {c[14:0], 1'b0} ^ ((b ^ c[15]) ? 16'h1021 : 16'h0000);
    endfunction

    // ---------------- responses ----------------
    task cpush;
        input b;
        begin
            cq[cqn] = b;
            cqn = cqn + 1;
        end
    endtask

    task resp48;                            // start, dir, 6 bits, 32 bits, CRC7 (or ones), end
        input [5:0]  idx;
        input [31:0] arg;
        input        withcrc;
        reg   [47:0] r;
        integer      k;
        begin
            r = {2'b00, idx, arg, withcrc ? crc7({2'b00, idx, arg}) : 7'h7F, 1'b1};
            cqn = 0; cqi = 0; cdly = ncr;
            for (k = 47; k >= 0; k = k - 1) cpush(r[k]);
        end
    endtask

    task resp136;                           // R2: CID
        reg [135:0] r;
        integer     k;
        begin
            r = {2'b00, 6'b111111, 120'h0353445353443136473830BEEF1234, 7'h55, 1'b1};
            cqn = 0; cqi = 0; cdly = ncr;
            for (k = 135; k >= 0; k = k - 1) cpush(r[k]);
        end
    endtask

    function [31:0] status;                 // R1 card status
        input [31:0] errs;
        status = errs | (ill ? 32'h00400000 : 32'd0) | (cst << 9) | 32'h00000100 | (app ? 32'h20 : 32'd0);
    endfunction

    // ---------------- data out ----------------
    task dpush;
        input [3:0] oe;
        input [3:0] v;
        begin
            dq[dqn] = {oe, v};
            dqn = dqn + 1;
        end
    endtask

    task send_block;                        // start bit, data, CRC16s, end bit
        input integer lba;
        input         spoil;
        reg   [15:0]  c [0:3];
        reg   [3:0]   u, oe;
        integer       k, b, l;
        begin
            dqn = 0; dqi = 0; ddly = nac;
            oe = w4 ? 4'hF : 4'h1;
            for (l = 0; l < 4; l = l + 1) c[l] = 16'd0;
            dpush(oe, 4'h0);
            for (k = 0; k < 512; k = k + 1)
                if (w4) begin
                    for (b = 1; b >= 0; b = b - 1) begin
                        u = b ? mem[lba * 512 + k][7:4] : mem[lba * 512 + k][3:0];
                        for (l = 0; l < 4; l = l + 1) c[l] = crc16(c[l], u[l]);
                        dpush(oe, u);
                    end
                end else
                    for (b = 7; b >= 0; b = b - 1) begin
                        c[0] = crc16(c[0], mem[lba * 512 + k][b]);
                        dpush(oe, {3'b111, mem[lba * 512 + k][b]});
                    end
            if (spoil) c[0] = c[0] ^ 16'h0100;
            for (b = 15; b >= 0; b = b - 1)
                dpush(oe, {c[3][b], c[2][b], c[1][b], c[0][b]} | (w4 ? 4'h0 : 4'hE));
            dpush(oe, 4'hF);
            reads = reads + 1;
        end
    endtask

    // ---------------- commands ----------------
    task docmd;
        input [47:0] f;
        reg   [5:0]  idx;
        reg   [31:0] arg;
        reg          was_app;
        integer      lba;
        begin
            idx = f[45:40];
            arg = f[39:8];
            was_app = app;
            app = 0;
            if (f[46] !== 1'b1 || f[0] !== 1'b1 || crc7(f[47:8]) != f[7:1]) begin
                bad("command frame or CRC7 wrong");
                ill = 1;
            end else if (PRESENT == 0) begin
                // no card: nothing answers
            end else if (was_app && idx == 41 && cst == C_IDLE) begin
                if (arg[23:15] == 9'd0)
                    bad("ACMD41 without a voltage window");
                if (HC && !V1 && !arg[30])
                    resp48(6'h3F, {1'b0, 31'h00FF8000}, 0);
                else if (acmd_left > 0) begin
                    acmd_left = acmd_left - 1;
                    resp48(6'h3F, {1'b0, 31'h00FF8000}, 0);
                end else begin
                    cst = C_READY;
                    resp48(6'h3F, {1'b1, (HC != 0) && !V1, 30'h00FF8000}, 0);
                end
            end else if (was_app && idx == 6 && cst == C_TRAN) begin
                if (arg[1:0] == 2'b10) w4 = 1;
                else if (arg[1:0] == 2'b00) w4 = 0;
                else bad("ACMD6 bus width not 1 or 4");
                resp48(idx, status(0), 1);
                ill = 0;
            end else case (idx)
                0: begin
                    cst = C_IDLE; app = 0; ill = 0; w4 = 0; rca = 0;
                    acmd_left = init_loops; cqn = 0; cqi = 0; dqn = 0; dqi = 0;
                    wst = W_OFF; busy_left = 0;
                    cmd0s = cmd0s + 1;
                end
                8: if (!V1 && cst == C_IDLE) resp48(idx, {20'd0, arg[11:0]}, 1);
                   else ill = 1;
                55: begin
                    if (cst == C_IDLE || arg[31:16] == rca) begin
                        app = 1;
                        resp48(idx, status(0), 1);
                        ill = 0;
                    end
                end
                2: if (cst == C_READY) begin
                       cst = C_IDENT;
                       resp136;
                   end else ill = 1;
                3: if (cst == C_IDENT || cst == C_STBY) begin
                       cst = C_STBY;
                       rca = 16'hB368;
                       resp48(idx, {rca, 16'h0500}, 1);
                   end else ill = 1;
                7: if (arg[31:16] == rca && cst == C_STBY) begin
                       resp48(idx, status(0), 1);
                       cst = C_TRAN;
                       ill = 0;
                       dqn = 0; dqi = 0; ddly = ncr + 48;   // busy on DAT0 after the response
                       for (lba = 0; lba < sel_busy; lba = lba + 1) dpush(4'h1, 4'h0);
                       busy_left = sel_busy + ncr + 48;
                   end else if (arg[31:16] != rca && cst == C_TRAN)
                       cst = C_STBY;                        // deselected: no response
                   else ill = 1;
                16: if (cst == C_TRAN) begin
                        resp48(idx, status((HC || arg == 512) ? 32'd0 : 32'h20000000), 1);
                        ill = 0;
                    end else ill = 1;
                17, 24: if (cst == C_TRAN) begin
                        lba = HC ? arg : arg / 512;
                        if ((!HC && arg % 512 != 0) || lba >= NBLK)
                            resp48(idx, status(32'h80000000), 1);      // OUT_OF_RANGE
                        else if (lba == bad_cmd)
                            resp48(idx, status(32'h40000000), 1);      // ADDRESS_ERROR
                        else begin
                            resp48(idx, status(0), 1);
                            if (idx == 17)
                                send_block(lba, lba == bad_rd);
                            else begin
                                wlba = lba;
                                wst  = W_START;
                            end
                        end
                        ill = 0;
                    end else ill = 1;
                default: ill = 1;
            endcase
        end
    endtask

    // ---------------- rising edge: sample ----------------
    // DAT1 and DAT2 not connected: the card sees the pull-ups
    wire [3:0] dat_in = DAT12_OPEN ? (dat | 4'b0110) : dat;
    integer wk, nz;
    reg     wok;
    always @(posedge clk) begin
        if (cst < C_STBY && last_rise > 0 && $realtime - last_rise < 2490.0)
            bad("clock above 400 kHz in identification mode");
        if (cst >= C_STBY && last_rise > 0 && $realtime - last_rise < 39.9)
            bad("clock above 25 MHz");
        last_rise = $realtime;

        // commands
        if (cmd_coe) begin
            if (cmd === 1'bx) bad("X on CMD while the card drives it");
        end else if (cbits == 0) begin
            if (cmd === 1'b0) begin
                if (dqi < dqn || busy_left > 0)
                    if (!(wst != W_OFF)) bad("command while the card sends data or is busy");
                csh = 48'd0;
                cbits = 1;
            end else if (cmd === 1'bx)
                bad("X on CMD");
        end else begin
            if (cmd === 1'bx) bad("X on CMD in a command");
            csh = {csh[46:0], cmd};
            cbits = cbits + 1;
            if (cbits == 48) begin
                cbits = 0;
                docmd(csh);
            end
        end

        // write data from the host
        case (wst)
            W_START:
                if (cqi >= cqn && dat_in[0] === 1'b0) begin
                    wst = W_DATA; wn = 0;
                    for (wk = 0; wk < 4; wk = wk + 1) wcrc[wk] = 0;
                end
            W_DATA: begin
                if ((w4 ? ^dat_in : dat_in[0]) === 1'bx) bad("X on DAT in write data");
                if (w4) begin
                    for (wk = 0; wk < 4; wk = wk + 1) wcrc[wk] = crc16(wcrc[wk], dat_in[wk]);
                    if (wn[0] == 0) wnib = dat_in;
                    else wbuf[wn / 2] = {wnib, dat_in};
                    wn = wn + 1;
                    if (wn == 1024) begin wst = W_CRC; wn = 0; end
                end else begin
                    wcrc[0] = crc16(wcrc[0], dat_in[0]);
                    wbuf[wn / 8] = {wbuf[wn / 8][6:0], dat_in[0]};
                    wn = wn + 1;
                    if (wn == 4096) begin wst = W_CRC; wn = 0; end
                end
            end
            W_CRC: begin
                for (wk = 0; wk < (w4 ? 4 : 1); wk = wk + 1) wcrc[wk] = crc16(wcrc[wk], dat_in[wk]);
                wn = wn + 1;
                if (wn == 16) wst = W_END;
            end
            W_END: begin
                wst = W_OFF;
                wok = (dat_in[0] === 1'b1) && wcrc[0] == 0 &&
                      (!w4 || (wcrc[1] == 0 && wcrc[2] == 0 && wcrc[3] == 0 && dat_in === 4'hF));
                if (!wok) bad("write data CRC16 or end bit wrong");
                nz = 0;
                for (wk = 288; wk < 512; wk = wk + 1) if (wbuf[wk] != 8'h00) nz = 1;
                if (nz && !blkvol) bad("written bytes 288-511 not zero");
                dqn = 0; dqi = 0; ddly = 2;
                if (!wok || wlba == bad_wr) begin
                    dpush(4'h1, 4'h0); dpush(4'h1, 4'h1); dpush(4'h1, 4'h0); dpush(4'h1, 4'h1);
                    dpush(4'h1, 4'h1);                              // status 101: rejected
                end else begin
                    for (wk = 0; wk < 512; wk = wk + 1) mem[wlba * 512 + wk] = wbuf[wk];
                    writes = writes + 1;
                    dpush(4'h1, 4'h0); dpush(4'h1, 4'h0); dpush(4'h1, 4'h1); dpush(4'h1, 4'h0);
                    dpush(4'h1, 4'h1);                              // status 010: accepted
                    for (wk = 0; wk < busy_clks; wk = wk + 1) dpush(4'h1, 4'h0);
                    busy_left = busy_clks + 8;
                end
            end
            default: ;
        endcase
        if (busy_left > 0) busy_left = busy_left - 1;
    end

    // ---------------- falling edge: drive ----------------
    always @(negedge clk) begin
        // CMD
        if (cdly > 0 && cqi < cqn)
            cdly = cdly - 1;
        else if (cqi < cqn) begin
            cmd_coe = 1'b1;
            c_val = cq[cqi];
            cqi = cqi + 1;
            cvalid = 0;
            cvalid <= #(T_ODLY) 1'b1;
        end else if (cmd_coe) begin
            cmd_coe = 1'b0;
            c_val = 1'b1;
        end
        // DAT
        if (ddly > 0 && dqi < dqn)
            ddly = ddly - 1;
        else if (dqi < dqn) begin
            d_oe = dq[dqi][7:4];
            if (DAT12_OPEN) d_oe = d_oe & 4'b1001;
            dat_coe = d_oe;
            d_val = dq[dqi][3:0];
            dqi = dqi + 1;
            dvalid = 0;
            dvalid <= #(T_ODLY) 1'b1;
        end else if (dat_coe != 4'h0) begin
            dat_coe = 4'h0;
            d_val = 4'hF;
        end
    end

endmodule
