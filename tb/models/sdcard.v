`timescale 1ns / 1ps
// sdcard.v - behavioural SD card in SPI mode (mode 0) for the sdspi tests.
//
// MISO is unknown (X) from each falling SCLK edge until T_ODLY after it, so
// a host that samples too soon reads X.
// Commands: CMD0, CMD8, CMD55 + ACMD41, CMD58, CMD16, CMD17, CMD24; others
// answer "illegal command". CMD0 drops any output still queued (the rest of a
// read the host gave up on), as a card reset does. Card kinds (parameters): HC = 1 block
// addressing (SDHC), HC = 0 byte addressing (SDSC); V1 = 1 an old card on
// which CMD8 is illegal. PRESENT = 0 leaves MISO high (no card).
// A high-capacity card never leaves idle for an ACMD41 without HCS, as real
// ones do.
//
// Memory: NBLK blocks of 512 bytes; byte i of block n starts as
// (n & >FF) for even i and (i/2 & >FF) for odd i, i.e. word i/2 = n << 8 | i/2,
// for i < 288 (the pattern of sim/mkdisk.py), and >EE after that.
//
// Knobs the testbench may set at any time: ncr (0-8 bytes before R1),
// tok_wait (bytes before a read token), busy_bytes (write busy), init_loops
// (ACMD41 answers of "idle" before "ready"), bad_rd / bad_wr (a block number
// that gives a read error token / a rejected write; -1 for none), bad_cmd
// (a block whose CMD17 or CMD24 gets R1 = address error; -1 for none).
//
// Checks, counted in `violations` and reported with $display:
//   - SCLK faster than 400 kHz before the card is initialised, or than
//     25 MHz after (default speed)
//   - a command CRC7 that is wrong
//   - a written block whose bytes 288-511 are not zero (decision 52; not on a block
// volume, blkvol set by the test, decision 80)
//   - a command started while the card is busy writing
//   - a data block that does not start with >FE after a CMD24
// Counters: reads, writes.

module sdcard #(
    parameter integer NBLK    = 256,
    parameter integer HC      = 1,
    parameter integer V1      = 0,
    parameter integer PRESENT = 1,
    parameter integer T_ODLY  = 14          // ns from SCLK falling to MISO valid
) (
    input  wire sclk,
    input  wire mosi,
    input  wire cs_n,
    output wire miso
);

    reg [7:0] mem [0:NBLK*512-1];
    integer ncr, tok_wait, busy_bytes, init_loops, bad_rd, bad_wr, bad_cmd;
    reg     blkvol;                     // a block volume (decision 80): bytes 288-511 are data, set by the test
    integer violations, reads, writes;

    // response queue
    reg [7:0] q [0:2047];
    integer qh, qt;
    reg [7:0] osh;
    reg       loadnext;

    // command and data state
    reg [7:0] cmd [0:5];
    integer ci, mode, di, wlba, acmd_left, i, n;
    reg       app, inited;
    reg [7:0] rx;
    integer   nbit;
    reg [7:0] wbuf [0:513];
    realtime  last_rise;
    integer   busy_left;                // bytes of busy still to clock out

    localparam M_CMD = 0, M_WTOK = 1, M_WDATA = 2;

    reg       mvalid;                   // MISO settled after the last falling edge
    assign miso = (PRESENT == 0 || cs_n) ? 1'b1 : mvalid ? osh[7] : 1'bx;

    initial begin
        for (n = 0; n < NBLK; n = n + 1)
            for (i = 0; i < 512; i = i + 1)
                mem[n * 512 + i] = (i >= 288) ? 8'hEE : (i % 2 == 0) ? n[7:0] : (i / 2);
        ncr = 1; tok_wait = 2; busy_bytes = 4; init_loops = 3; bad_rd = -1; bad_wr = -1; bad_cmd = -1;
        violations = 0; reads = 0; writes = 0; blkvol = 0;
        qh = 0; qt = 0; osh = 8'hFF; loadnext = 0;
        ci = 0; mode = M_CMD; di = 0; app = 0; inited = 0; nbit = 0; rx = 8'hFF;
        acmd_left = 0; last_rise = 0; busy_left = 0; mvalid = 1;
    end

    // Card contents from a raw card file (as tools/sdimg.py writes): byte k
    // of the file is card byte k. Bytes past the end of the file keep their
    // pattern; a file longer than the card is cut. Returns the bytes loaded.
    task load;
        input  [1023:0] name;
        output integer  got;
        integer fd, c;
        begin
            got = 0;
            fd = $fopen(name, "rb");
            if (fd == 0) begin
                $display("sdcard: cannot open %0s", name);
            end else begin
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

    // The first nbytes of the card to a raw card file.
    task save;
        input [1023:0] name;
        input integer  nbytes;
        integer fd, k;
        begin
            fd = $fopen(name, "wb");
            if (fd == 0) begin
                $display("sdcard: cannot write %0s", name);
            end else begin
                for (k = 0; k < nbytes && k < NBLK * 512; k = k + 1)
                    $fwrite(fd, "%c", mem[k]);
                $fclose(fd);
            end
        end
    endtask

    task push;
        input [7:0] b;
        begin
            q[qt % 2048] = b;
            qt = qt + 1;
        end
    endtask

    function [7:0] pop;
        input dummy;
        begin
            if (qh != qt) begin
                pop = q[qh % 2048];
                qh = qh + 1;
                if (busy_left > 0 && pop == 8'h00) busy_left = busy_left - 1;
            end else
                pop = 8'hFF;
        end
    endfunction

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

    task bad;
        input [8*48-1:0] what;
        begin
            violations = violations + 1;
            $display("sdcard %m: %0t: %0s", $time, what);
        end
    endtask

    task respond;                       // NCR fill, then R1
        input [7:0] r;
        integer k;
        begin
            for (k = 0; k < ncr; k = k + 1) push(8'hFF);
            push(r);
        end
    endtask

    task docmd;
        reg [5:0]  idx;
        reg [31:0] arg;
        reg [7:0]  idle;
        integer    lba, k;
        begin
            idx  = cmd[0][5:0];
            arg  = {cmd[1], cmd[2], cmd[3], cmd[4]};
            idle = inited ? 8'h00 : 8'h01;
            if ({crc7({cmd[0], arg}), 1'b1} != cmd[5])
                bad("command CRC7 wrong");
            if (busy_left > 0)
                bad("command while busy");
            if (app) begin
                app = 0;
                if (idx == 41) begin
                    if (HC && !V1 && !arg[30])
                        respond(8'h01);                 // never ready without HCS
                    else if (acmd_left > 0) begin
                        acmd_left = acmd_left - 1;
                        respond(8'h01);
                    end else begin
                        inited = 1;
                        respond(8'h00);
                    end
                end else
                    respond(8'h04 | idle);
            end else case (idx)
                0: begin                                // reset: drop what was still to send
                    qh = qt; busy_left = 0; mode = M_CMD;
                    inited = 0; app = 0; acmd_left = init_loops;
                    respond(8'h01);
                end
                8: if (V1)
                       respond(8'h05);
                   else begin
                       respond(idle);
                       push(8'h00); push(8'h00); push({4'h0, arg[11:8]}); push(arg[7:0]);
                   end
                55: begin
                    app = 1;
                    respond(idle);
                end
                58: begin
                    respond(idle);
                    push({inited, (HC != 0) && inited, 6'b000000});
                    push(8'hFF); push(8'h80); push(8'h00);
                end
                16: if (!inited) respond(8'h05);
                    else if (HC || arg == 512) respond(8'h00);
                    else respond(8'h40);
                17, 24: begin
                    lba = HC ? arg : arg / 512;
                    if (!inited)
                        respond(8'h05);
                    else if ((!HC && arg % 512 != 0) || lba >= NBLK)
                        respond(8'h40);                 // parameter error
                    else if (lba == bad_cmd)
                        respond(8'h20);                 // address error
                    else if (idx == 17) begin
                        respond(8'h00);
                        for (k = 0; k < tok_wait; k = k + 1) push(8'hFF);
                        if (lba == bad_rd)
                            push(8'h08);                // error token: out of range
                        else begin
                            push(8'hFE);
                            for (k = 0; k < 512; k = k + 1) push(mem[lba * 512 + k]);
                            push(8'h5A); push(8'hA5);   // CRC, not checked by the host
                            reads = reads + 1;
                        end
                    end else begin
                        respond(8'h00);
                        wlba = lba;
                        mode = M_WTOK;
                    end
                end
                default: respond(8'h04 | idle);
            endcase
        end
    endtask

    task byte_in;
        input [7:0] b;
        integer k, nz;
        begin
            case (mode)
                M_CMD:
                    if (ci == 0) begin
                        if (b[7:6] == 2'b01) begin
                            cmd[0] = b;
                            ci = 1;
                        end
                    end else begin
                        cmd[ci] = b;
                        ci = ci + 1;
                        if (ci == 6) begin
                            ci = 0;
                            docmd;
                        end
                    end
                M_WTOK:
                    if (b == 8'hFE) begin
                        mode = M_WDATA;
                        di = 0;
                    end else if (b != 8'hFF) begin
                        bad("bad start of a write data block");
                        mode = M_CMD;
                    end
                M_WDATA: begin
                    wbuf[di] = b;
                    di = di + 1;
                    if (di == 514) begin
                        mode = M_CMD;
                        nz = 0;
                        for (k = 288; k < 512; k = k + 1)
                            if (wbuf[k] != 8'h00) nz = 1;
                        if (nz && !blkvol) bad("written bytes 288-511 not zero");
                        if (wlba == bad_wr)
                            push(8'h0B);                // rejected: CRC error
                        else begin
                            for (k = 0; k < 512; k = k + 1) mem[wlba * 512 + k] = wbuf[k];
                            writes = writes + 1;
                            push(8'h05);
                            busy_left = busy_bytes;
                            for (k = 0; k < busy_bytes; k = k + 1) push(8'h00);
                        end
                    end
                end
            endcase
        end
    endtask

    always @(negedge cs_n) begin
        nbit = 0;
        osh = pop(0);
        loadnext = 0;
    end

    always @(posedge cs_n) begin
        ci = 0;
        if (mode == M_WDATA) mode = M_CMD;
    end

    always @(posedge sclk) if (!cs_n || mode == M_CMD) begin
        if (!inited && last_rise > 0 && $realtime - last_rise < 2490.0)
            bad("SCLK above 400 kHz before initialisation");
        if (inited && last_rise > 0 && $realtime - last_rise < 39.9)
            bad("SCLK above 25 MHz");
        last_rise = $realtime;
        if (!cs_n) begin
            rx = {rx[6:0], mosi};
            nbit = nbit + 1;
            if (nbit == 8) begin
                nbit = 0;
                byte_in(rx);
                loadnext = 1;
            end
        end
    end

    always @(negedge sclk) if (!cs_n) begin
        mvalid = 0;
        mvalid <= #(T_ODLY) 1'b1;
        if (loadnext) begin
            osh = pop(0);
            loadnext = 0;
        end else
            osh = {osh[6:0], 1'b1};
    end

endmodule
