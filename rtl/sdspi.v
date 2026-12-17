`timescale 1ns / 1ps
`default_nettype none
// sdspi.v - SD card in SPI mode behind the disk controller's block port
// (docs/rtl1-core-spec.md §11.2; decisions 50 and 52).
//
// After reset: PWRUP_CLKS clocks of wait, 80 SPI clocks with CS high, then
// CMD0, CMD8 (version 2 test), CMD55+ACMD41 until the card leaves idle (HCS
// set for version 2 cards), CMD58 (CCS: block or byte addressing), and
// CMD16 512 on byte-addressed cards, all at the slow clock (at most
// 400 kHz); then, at the fast clock, the volume header from card block
// `base` (decision 53), which sets g_* (g_ok low if it is missing or
// invalid; blocks are still served). `ready` then stays high; `failed`
// goes high if the card does not answer or refuses, and every block
// request then ends with b_err.
//
// Block port (the same as disk.v's): b_req held with b_we and b_lba until
// b_done, a level held until b_req drops; b_err valid with b_done. The card
// block is base + 1 + b_lba (sectors follow the header block). Read (CMD17): the first 144 words (288 bytes) of
// the 512-byte block go out on b_rvalid/b_rready, left byte first; the rest
// and the CRC are dropped. Write (CMD24): 144 words come in on
// b_wvalid/b_wready and fill bytes 0-287; bytes 288-511 are written as zero
// (decision 52). On a block volume (g_blk, decision 80) all 256 words move
// both ways. Errors (no R1, R1 not 0, data error token, token timeout,
// write not accepted, busy timeout) end the request with b_err, after the
// card has been reset and started again from CMD0 (at the slow clock, the
// volume header not read again): a card that answered late or not at all
// may still owe the host a data block, and would answer the next command
// with it. If the card does not start again, sdspi goes to the failed state,
// which answers every request with b_err.
//
// SPI mode 0: SCLK idles low, MOSI changes after the falling edge, MISO is
// sampled at the rising edge. One SCLK half period is SLOW_HALF or
// FAST_HALF clocks. CRC7 is sent on every command; data CRCs are not
// checked (CRC is off in SPI mode after CMD0).

module sdspi #(
    parameter integer SLOW_HALF  = 15,         // 12 MHz / 30 = 400 kHz
    parameter integer FAST_HALF  = 1,          // 12 MHz / 2  = 6 MHz
    parameter integer PWRUP_CLKS = 12000,      // 1 ms at 12 MHz
    parameter integer INIT_TRIES = 4000,       // ACMD41 attempts (about 1 s at 400 kHz)
    parameter integer TOKEN_TRIES = 400000,    // bytes to wait for a read token (about 0.34 s at 10 MHz; SD: 100 ms)
    parameter integer BUSY_TRIES  = 1000000    // bytes to wait for write busy to end (about 0.85 s; SD: 250 ms SDHC, 500 ms SDXC)
) (
    input  wire        clk,
    input  wire        rst,
    input  wire [31:0] base,                   // first card block of the volume
    output reg         ready,
    output reg         failed,
    output reg         card_hc,                // block-addressed (SDHC/SDXC)
    // geometry from the volume header (decision 53)
    output reg         g_ok,                   // header read and valid
    output reg         g_blk,                  // the header gives 512: whole blocks (decision 80)
    output reg  [10:0] g_cyls,
    output reg  [4:0]  g_heads,
    output reg  [7:0]  g_spt,
    output reg  [9:0]  g_ovh,
    // block port
    input  wire        b_req,
    input  wire        b_we,
    input  wire [31:0] b_lba,
    output reg         b_rvalid,
    output reg  [15:0] b_rdata,
    input  wire        b_rready,
    input  wire        b_wvalid,
    input  wire [15:0] b_wdata,
    output reg         b_wready,
    output reg         b_done,
    output reg         b_err,
    // card pins
    output reg         sd_sclk,
    output reg         sd_mosi,
    input  wire        sd_miso,
    output reg         sd_cs_n
);

    // ---------------- byte engine ----------------
    reg        go;                             // start a byte (one-cycle pulse)
    reg  [7:0] txb;
    reg        bbusy;
    reg        bdone;                          // one-cycle pulse; rxb valid
    reg  [7:0] rxb;
    reg  [7:0] tsh;
    reg  [2:0] bitn;
    reg  [7:0] hcnt;
    reg  [7:0] half;                           // clocks per half period, minus 1

    localparam [31:0] SLOW_M1W = SLOW_HALF - 1;
    localparam [31:0] FAST_M1W = FAST_HALF - 1;
    localparam [7:0]  SLOW_M1  = SLOW_M1W[7:0];
    localparam [7:0]  FAST_M1  = FAST_M1W[7:0];

    always @(posedge clk) begin
        bdone <= 1'b0;
        if (rst) begin
            bbusy   <= 1'b0;
            sd_sclk <= 1'b0;
            sd_mosi <= 1'b1;
            tsh     <= 8'hFF;
            rxb     <= 8'hFF;
            bitn    <= 3'd0;
            hcnt    <= 8'd0;
        end else if (go) begin
            bbusy   <= 1'b1;
            sd_mosi <= txb[7];
            tsh     <= {txb[6:0], 1'b1};
            bitn    <= 3'd0;
            hcnt    <= half;
        end else if (bbusy) begin
            if (hcnt != 8'd0)
                hcnt <= hcnt - 8'd1;
            else begin
                hcnt <= half;
                if (!sd_sclk) begin             // rising edge: sample MISO
                    sd_sclk <= 1'b1;
                    rxb     <= {rxb[6:0], sd_miso};
                end else begin                  // falling edge: next bit out
                    sd_sclk <= 1'b0;
                    if (bitn == 3'd7) begin
                        bbusy   <= 1'b0;
                        bdone   <= 1'b1;
                        sd_mosi <= 1'b1;
                    end else begin
                        bitn    <= bitn + 3'd1;
                        sd_mosi <= tsh[7];
                        tsh     <= {tsh[6:0], 1'b1};
                    end
                end
            end
        end
    end

    // ---------------- command frames ----------------
    function [6:0] crc7;
        input [39:0] d;
        integer i;
        reg [6:0] c;
        reg       fb;
        begin
            c = 7'd0;
            for (i = 39; i >= 0; i = i - 1) begin
                fb = d[i] ^ c[6];
                c  = {c[5:0], 1'b0};
                if (fb) c = c ^ 7'h09;
            end
            crc7 = c;
        end
    endfunction

    function [47:0] frame;
        input [5:0]  idx;
        input [31:0] arg;
        frame = {2'b01, idx, arg, crc7({2'b01, idx, arg}), 1'b1};
    endfunction

    // ---------------- control ----------------
    localparam [5:0]
        S_PWR    = 6'd0,  S_80     = 6'd1,  S_CMD0   = 6'd2,  S_CMD0R  = 6'd3,
        S_CMD8   = 6'd4,  S_CMD8R  = 6'd5,  S_CMD55  = 6'd6,  S_CMD55R = 6'd7,
        S_ACMD41 = 6'd8,  S_A41R   = 6'd9,  S_CMD58  = 6'd10, S_CMD58R = 6'd11,
        S_CMD16  = 6'd12, S_CMD16R = 6'd13, S_IDLE   = 6'd14, S_FAIL   = 6'd15,
        // command subroutine
        S_C_SEND = 6'd17, S_C_POLL = 6'd18, S_C_EXT  = 6'd19,
        S_BYTE   = 6'd20,                       // wait for a byte, then go to nxt
        S_END    = 6'd21,                       // CS high, one byte, then to eret
        // read
        S_RD     = 6'd22, S_RDR    = 6'd23, S_RTOK   = 6'd24, S_RDAT   = 6'd25,
        S_RHAND  = 6'd26,
        // write
        S_WR     = 6'd27, S_WRR    = 6'd28, S_WTOK   = 6'd29, S_WDAT   = 6'd30,
        S_WGET   = 6'd31, S_WLO    = 6'd32, S_WCRC   = 6'd33, S_WRESP  = 6'd34,
        S_WBUSY  = 6'd35,
        S_DONE   = 6'd36, S_EDONE  = 6'd37,
        S_HDR    = 6'd38, S_HCHK   = 6'd39;

    reg [5:0]  st, nxt, cret, eret;
    reg [47:0] cmdf;
    reg [2:0]  ci;                              // command byte index
    reg [3:0]  pi;                              // R1 poll count
    reg [2:0]  rlen, ri;                        // extra response bytes (0 or 4)
    reg [7:0]  r1;
    /* verilator lint_off UNUSEDSIGNAL */
    reg [31:0] resp;                            // R7 / OCR: bits 30 and 11-0 used
    /* verilator lint_on UNUSEDSIGNAL */
    reg        v1;                              // version 1 card (CMD8 illegal)
    reg [19:0] tries;
    reg [15:0] itries;
    reg [9:0]  bc;                              // data byte count
    wire [9:0] dlen = (g_blk && !hdr) ? 10'd512 : 10'd288;   // bytes through the port
    reg [7:0]  wlo;                             // low byte of the word being written
    reg        err;
    reg        rinit;                           // restarting the card after an error

    reg         hdr;                            // reading the volume header
    reg [191:0] hsh;                            // its first 24 bytes
    wire [31:0] blk  = hdr ? base : base + 32'd1 + b_lba;
    wire [5:0]  rdone = hdr ? S_HCHK : S_DONE;  // where a read ends
    wire [31:0] addr = card_hc ? blk : {blk[22:0], 9'd0};

    // byte helper: send t, continue at n
    task sendb;
        input [7:0] t;
        input [5:0] n;
        begin
            go  <= 1'b1;
            txb <= t;
            nxt <= n;
            st  <= S_BYTE;
        end
    endtask

    // command helper: frame f, rl extra response bytes, return to r
    task command;
        input [47:0] f;
        input [2:0]  rl;
        input [5:0]  r;
        begin
            cmdf    <= f;
            rlen    <= rl;
            cret    <= r;
            sd_cs_n <= 1'b0;
            sendb(8'hFF, S_C_SEND);
            ci      <= 3'd0;
            pi      <= 4'd0;
            ri      <= 3'd0;
        end
    endtask

    // end of a transaction: CS high, eight clocks, continue at r
    task finish;
        input [5:0] r;
        begin
            sd_cs_n <= 1'b1;
            eret    <= r;
            sendb(8'hFF, S_END);
        end
    endtask

    always @(posedge clk) begin
        go <= 1'b0;
        if (rst) begin
            st <= S_PWR; nxt <= S_PWR; cret <= S_PWR; eret <= S_PWR;
            ready <= 1'b0; failed <= 1'b0; card_hc <= 1'b0; v1 <= 1'b0;
            sd_cs_n <= 1'b1;
            half <= SLOW_M1;
            txb <= 8'hFF; cmdf <= 48'd0; ci <= 3'd0; pi <= 4'd0; rlen <= 3'd0; ri <= 3'd0;
            hdr <= 1'b0; hsh <= 192'd0;
            g_ok <= 1'b0; g_blk <= 1'b0; g_cyls <= 11'd0; g_heads <= 5'd0; g_spt <= 8'd0; g_ovh <= 10'd0;
            r1 <= 8'hFF; resp <= 32'd0; tries <= 20'd0; itries <= 16'd0; bc <= 10'd0;
            wlo <= 8'h00; err <= 1'b0; rinit <= 1'b0;
            b_rvalid <= 1'b0; b_rdata <= 16'h0000; b_wready <= 1'b0;
            b_done <= 1'b0; b_err <= 1'b0;
        end else case (st)
            // ---------------- initialisation ----------------
            S_PWR:
                if (tries == PWRUP_CLKS[19:0]) begin
                    tries <= 20'd0;
                    st    <= S_80;
                end else
                    tries <= tries + 20'd1;

            S_80:                                       // 10 bytes with CS high
                if (tries == 20'd10) begin
                    tries <= 20'd0;
                    st    <= S_CMD0;
                end else begin
                    tries <= tries + 20'd1;
                    sendb(8'hFF, S_80);
                end

            S_CMD0: command(frame(6'd0, 32'd0), 3'd0, S_CMD0R);
            S_CMD0R:
                if (r1 == 8'h01) begin
                    tries <= 20'd0;
                    finish(S_CMD8);
                end else if (tries == 20'd15)
                    finish(S_FAIL);
                else begin
                    tries <= tries + 20'd1;
                    finish(S_CMD0);
                end

            S_CMD8: command(frame(6'd8, 32'h000001AA), 3'd4, S_CMD8R);
            S_CMD8R: begin
                itries <= 16'd0;
                if (r1 == 8'h05) begin                  // illegal command: version 1
                    v1 <= 1'b1;
                    finish(S_CMD55);
                end else if (r1 == 8'h01 && resp[11:0] == 12'h1AA)
                    finish(S_CMD55);
                else
                    finish(S_FAIL);
            end

            S_CMD55: command(frame(6'd55, 32'd0), 3'd0, S_CMD55R);
            S_CMD55R:
                if (r1[7:1] != 7'd0)
                    finish(S_FAIL);
                else
                    st <= S_ACMD41;                     // CS stays low

            S_ACMD41: command(frame(6'd41, v1 ? 32'd0 : 32'h40000000), 3'd0, S_A41R);
            S_A41R:
                if (r1 == 8'h00)
                    finish(v1 ? S_CMD16 : S_CMD58);
                else if (r1 == 8'h01 && itries != INIT_TRIES[15:0]) begin
                    itries <= itries + 16'd1;
                    finish(S_CMD55);
                end else
                    finish(S_FAIL);

            S_CMD58: command(frame(6'd58, 32'd0), 3'd4, S_CMD58R);
            S_CMD58R:
                if (r1 != 8'h00)
                    finish(S_FAIL);
                else begin
                    card_hc <= resp[30];
                    finish(resp[30] ? S_HDR : S_CMD16);
                end

            S_CMD16: command(frame(6'd16, 32'd512), 3'd0, S_CMD16R);
            S_CMD16R: finish(r1 == 8'h00 ? S_HDR : S_FAIL);

            // ---------------- volume header (decision 53) ----------------
            // Block `base`: "TI990DSK", then sim990's image header: cylinders,
            // heads, overhead << 8 | sectors per track, sector length (4 bytes
            // each, MSB first). Valid if the marker matches, the sector length
            // is 288 (or 512, a block volume: decision 80) and the fields fit.
            S_HDR:
                if (rinit) begin                        // restarted after an error: report it
                    half <= FAST_M1;
                    st   <= S_DONE;
                end else begin
                    hdr  <= 1'b1;
                    half <= FAST_M1;
                    err  <= 1'b0;
                    st   <= S_RD;
                end
            S_HCHK: begin
                hdr     <= 1'b0;
                g_cyls  <= hsh[106:96];
                g_heads <= hsh[68:64];
                g_spt   <= hsh[39:32];
                g_ovh   <= hsh[49:40];
                g_blk   <= hsh[31:0] == 32'd512;
                g_ok    <= !err && hsh[191:128] == 64'h544939393044534B
                           && hsh[127:107] == 21'd0 && hsh[106:96] != 11'd0
                           && hsh[95:69] == 27'd0 && hsh[68:64] != 5'd0
                           && hsh[63:50] == 14'd0 && hsh[39:32] != 8'd0
                           && (hsh[31:0] == 32'd288 || hsh[31:0] == 32'd512);
                st      <= S_IDLE;
            end

            S_FAIL: begin
                failed <= 1'b1;
                if (b_req && !b_done) begin
                    b_done <= 1'b1;
                    b_err  <= 1'b1;
                end else if (!b_req) begin
                    b_done <= 1'b0;
                    b_err  <= 1'b0;
                end
            end

            // ---------------- idle: wait for a block request ----------------
            S_IDLE: begin
                ready <= 1'b1;
                half  <= FAST_M1;
                err   <= 1'b0;
                if (b_req && !b_done)
                    st <= b_we ? S_WR : S_RD;
            end

            // ---------------- read a block ----------------
            S_RD: command(frame(6'd17, addr), 3'd0, S_RDR);
            S_RDR:
                if (r1 != 8'h00) begin
                    err <= 1'b1;
                    finish(rdone);
                end else begin
                    tries <= 20'd0;
                    sendb(8'hFF, S_RTOK);
                end
            S_RTOK:
                if (rxb == 8'hFE) begin
                    bc <= 10'd0;
                    sendb(8'hFF, S_RDAT);
                end else if (rxb != 8'hFF || tries == TOKEN_TRIES[19:0]) begin
                    err <= 1'b1;                        // error token or no token
                    finish(rdone);
                end else begin
                    tries <= tries + 20'd1;
                    sendb(8'hFF, S_RTOK);
                end
            S_RDAT: begin                               // rxb is data byte bc
                if (hdr && bc < 10'd288) begin    // header: keep bytes 0-23
                    if (bc < 10'd24) hsh <= {hsh[183:0], rxb};
                    bc <= bc + 10'd1;
                    sendb(8'hFF, S_RDAT);
                end else if (bc < dlen) begin
                    if (!bc[0]) begin
                        b_rdata[15:8] <= rxb;
                        bc <= bc + 10'd1;
                        sendb(8'hFF, S_RDAT);
                    end else begin
                        b_rdata[7:0] <= rxb;
                        b_rvalid     <= 1'b1;
                        st           <= S_RHAND;
                    end
                end else if (bc == 10'd513)             // last CRC byte
                    finish(rdone);
                else begin
                    bc <= bc + 10'd1;
                    sendb(8'hFF, S_RDAT);
                end
            end
            S_RHAND:
                if (b_rvalid && b_rready) begin
                    b_rvalid <= 1'b0;
                    bc       <= bc + 10'd1;
                    sendb(8'hFF, S_RDAT);
                end

            // ---------------- write a block ----------------
            S_WR: command(frame(6'd24, addr), 3'd0, S_WRR);
            S_WRR:
                if (r1 != 8'h00) begin
                    err <= 1'b1;
                    finish(S_DONE);
                end else
                    sendb(8'hFF, S_WTOK);               // one byte gap
            S_WTOK: begin
                bc <= 10'd0;
                sendb(8'hFE, S_WDAT);
            end
            S_WDAT:                                     // send byte bc
                if (bc == 10'd512) begin
                    bc <= 10'd0;
                    sendb(8'hFF, S_WCRC);
                end else if (bc < dlen) begin
                    b_wready <= 1'b1;
                    st       <= S_WGET;
                end else begin
                    bc <= bc + 10'd1;
                    sendb(8'h00, S_WDAT);
                end
            S_WGET:
                if (b_wvalid && b_wready) begin
                    b_wready <= 1'b0;
                    wlo      <= b_wdata[7:0];
                    bc       <= bc + 10'd1;
                    sendb(b_wdata[15:8], S_WLO);
                end
            S_WLO: begin
                bc <= bc + 10'd1;
                sendb(wlo, S_WDAT);
            end
            S_WCRC: begin                               // second CRC byte, then the response
                tries <= 20'd0;
                sendb(8'hFF, S_WRESP);
            end
            S_WRESP:
                if (tries == 20'd0) begin               // the CRC byte went out
                    tries <= 20'd1;
                    sendb(8'hFF, S_WRESP);
                end else if (rxb[4:0] != 5'b00101) begin
                    err <= 1'b1;                        // not accepted
                    finish(S_DONE);
                end else begin
                    tries <= 20'd0;
                    sendb(8'hFF, S_WBUSY);
                end
            S_WBUSY:
                if (rxb == 8'hFF)
                    finish(S_DONE);
                else if (tries == BUSY_TRIES[19:0]) begin
                    err <= 1'b1;
                    finish(S_DONE);
                end else begin
                    tries <= tries + 20'd1;
                    sendb(8'hFF, S_WBUSY);
                end

            // ---------------- end of a request ----------------
            S_DONE:
                if (err && !rinit) begin                // restart the card first
                    rinit <= 1'b1;
                    half  <= SLOW_M1;
                    tries <= 20'd0;
                    st    <= S_80;
                end else begin
                    rinit  <= 1'b0;
                    b_done <= 1'b1;
                    b_err  <= err;
                    st     <= S_EDONE;
                end
            S_EDONE:
                if (!b_req) begin
                    b_done <= 1'b0;
                    b_err  <= 1'b0;
                    st     <= S_IDLE;
                end

            // ---------------- subroutines ----------------
            S_BYTE: if (bdone) st <= nxt;

            S_C_SEND:                                   // after the gap byte or a frame byte
                if (ci == 3'd6) begin
                    sendb(8'hFF, S_C_POLL);
                end else begin
                    ci   <= ci + 3'd1;
                    cmdf <= {cmdf[39:0], 8'h00};
                    sendb(cmdf[47:40], S_C_SEND);
                end
            S_C_POLL:                                   // rxb: a byte after the frame
                if (!rxb[7]) begin
                    r1 <= rxb;
                    if (rlen != 3'd0)
                        sendb(8'hFF, S_C_EXT);
                    else
                        st <= cret;
                end else if (pi == 4'd8) begin
                    r1 <= 8'hFF;                        // no response
                    st <= cret;
                end else begin
                    pi <= pi + 4'd1;
                    sendb(8'hFF, S_C_POLL);
                end
            S_C_EXT: begin
                resp <= {resp[23:0], rxb};
                if (ri == rlen - 3'd1)
                    st <= cret;
                else begin
                    ri <= ri + 3'd1;
                    sendb(8'hFF, S_C_EXT);
                end
            end
            S_END: st <= eret;                          // reached after the byte

            default: st <= S_FAIL;
        endcase
    end

endmodule

`default_nettype wire
