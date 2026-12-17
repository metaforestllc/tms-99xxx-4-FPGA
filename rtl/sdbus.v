`timescale 1ns / 1ps
`default_nettype none
// sdbus.v - SD card in SD bus mode (4-bit or 1-bit data) behind the disk
// controller's block port (docs/rtl1-core-spec.md §11.3). The same block
// port, volume header and status outputs as sdspi.v; the user asked for the
// 4-bit bus on 2026-12-14. The design is Claude's.
//
// Start-up, at the slow clock (at most 400 kHz): PWRUP_CLKS clocks of wait,
// 80 card clocks with CMD high, CMD0, CMD8 (no answer: a version 1 card),
// CMD55 + ACMD41 until the card is ready (HCS for version 2 cards; OCR bit
// 30 gives block addressing), CMD2, CMD3 (the card's RCA); then at the fast
// clock CMD7 (select, R1b), with WIDE = 1 CMD55 + ACMD6 (4-bit bus), and
// CMD16 512 on byte-addressed cards. Then the volume header from card block
// `base` (decision 53). If that read fails on the 4-bit bus, the card is
// started again and kept on the 1-bit bus (`wide` low), so a card or adapter
// without working DAT1-DAT2 still runs.
//
// Block port: as sdspi.v (b_req ... b_done/b_err; card block base + 1 +
// b_lba; 144 words of the 512-byte block, left byte first; bytes 288-511
// written as zero, decision 52; all 256 words on a block volume, g_blk,
// decision 80). A block goes through a 256-word buffer: a
// read is delivered only after its CRC16 checked, a write is collected
// before CMD24. Errors (no response, response CRC or index wrong, card
// status error bits, no data, data CRC wrong, write not accepted, busy
// timeout) end the request with b_err after the card has been started again
// from CMD0 (decision 58, as sdspi). If it does not start again, sdbus
// answers every request with b_err (`failed`).
//
// Pins: CMD and DAT0-3 are open lines with pull-ups (the board's XDC);
// sdbus drives _o where _oe is high. The card clock runs all the time. One
// card clock is 2 x SLOW_HALF or 2 x FAST_HALF clocks; FAST_HALF must be at
// least 2. Outputs change with the falling card clock; inputs are
// registered every clock, and the value taken at each falling edge is the
// one registered one clock after the rising edge (FAST_HALF = 2 at 100 MHz:
// 10 ns after it, for card output delay of up to 14 ns after its falling
// edge plus pad delays; spec §11.3).

module sdbus #(
    parameter integer SLOW_HALF  = 125,        // 100 MHz / 250 = 400 kHz
    parameter integer FAST_HALF  = 2,          // 100 MHz / 4 = 25 MHz (default speed)
    parameter integer PWRUP_CLKS = 100000,     // 1 ms at 100 MHz
    parameter integer WIDE       = 1,          // use the 4-bit bus
    parameter integer INIT_TRIES = 4000,       // ACMD41 attempts (about 1.5 s at 400 kHz)
    parameter integer NAC_SLOTS  = 4000000,    // card clocks to wait for read data (160 ms at 25 MHz; SD: 100 ms)
    parameter integer BUSY_SLOTS = 25000000    // card clocks to wait for write busy (1 s at 25 MHz; SD: 250/500 ms)
) (
    input  wire        clk,
    input  wire        rst,
    input  wire [31:0] base,
    output reg         ready,
    output reg         failed,
    output reg         card_hc,
    output reg         wide,                   // the 4-bit bus is in use
    output reg         g_ok,
    output reg  [10:0] g_cyls,
    output reg  [4:0]  g_heads,
    output reg  [7:0]  g_spt,
    output reg  [9:0]  g_ovh,
    output reg         g_blk,                  // the header gives 512: whole blocks (decision 80)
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
    output reg         sd_clk,
    output reg         sd_cmd_o,
    output reg         sd_cmd_oe,
    input  wire        sd_cmd_i,
    output reg  [3:0]  sd_dat_o,
    output reg  [3:0]  sd_dat_oe,
    input  wire [3:0]  sd_dat_i
);

    // ---------------- card clock ----------------
    localparam [31:0] SLOW_M1W = SLOW_HALF - 1;
    localparam [31:0] FAST_M1W = FAST_HALF - 1;
    localparam [7:0]  SLOW_M1  = SLOW_M1W[7:0];
    localparam [7:0]  FAST_M1  = FAST_M1W[7:0];

    reg  [7:0] half, hcnt;
    reg        cmd_q;                           // inputs, registered every clock
    reg  [3:0] dat_q;
    wire       fall = (hcnt == 8'd0) && sd_clk; // this edge ends a card clock

    always @(posedge clk) begin
        cmd_q <= sd_cmd_i;
        dat_q <= sd_dat_i;
        if (rst) begin
            hcnt   <= 8'd0;
            sd_clk <= 1'b0;
        end else if (hcnt != 8'd0)
            hcnt <= hcnt - 8'd1;
        else begin
            hcnt   <= half;
            sd_clk <= !sd_clk;
        end
    end

    // ---------------- CRCs ----------------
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

    function [15:0] crc16;                      // one bit into CRC-16-CCITT
        input [15:0] c;
        input        b;
        crc16 = {c[14:0], 1'b0} ^ ((b ^ c[15]) ? 16'h1021 : 16'h0000);
    endfunction

    // ---------------- state ----------------
    localparam [5:0]
        S_PWR    = 6'd0,  S_80     = 6'd1,  S_CMD0   = 6'd2,  S_CMD8   = 6'd3,
        S_CMD8R  = 6'd4,  S_55     = 6'd5,  S_55R    = 6'd6,  S_41     = 6'd7,
        S_41R    = 6'd8,  S_CMD2   = 6'd9,  S_CMD2R  = 6'd10, S_CMD3   = 6'd11,
        S_CMD3R  = 6'd12, S_CMD7   = 6'd13, S_CMD7R  = 6'd14, S_CMD7B  = 6'd15,
        S_A55    = 6'd16, S_A55R   = 6'd17, S_ACMD6  = 6'd18, S_ACMD6R = 6'd19,
        S_CMD16  = 6'd20, S_CMD16R = 6'd21, S_HDR    = 6'd22, S_HCHK   = 6'd23,
        S_IDLE   = 6'd24, S_FAIL   = 6'd25, S_RD     = 6'd26, S_RDR    = 6'd27,
        S_RDW    = 6'd28, S_RDEL   = 6'd29, S_RHAND  = 6'd30, S_WFILL  = 6'd31,
        S_WR     = 6'd32, S_WRR    = 6'd33, S_WDW    = 6'd34, S_DONE   = 6'd35,
        S_EDONE  = 6'd36, S_REST   = 6'd37, S_RDQ    = 6'd38,
        S_C_GAP  = 6'd40, S_C_SEND = 6'd41, S_C_RESP = 6'd42, S_C_BITS = 6'd43,
        S_C_CHK  = 6'd44;

    localparam [1:0] R_NONE = 2'd0, R_R1 = 2'd1, R_R3 = 2'd2, R_R2 = 2'd3;

    localparam [3:0]
        D_IDLE  = 4'd0,  D_RWAIT = 4'd1,  D_RDATA = 4'd2,  D_RCRC  = 4'd3,
        D_REND  = 4'd4,  D_WGAP  = 4'd5,  D_WDATA = 4'd6,  D_WCRC  = 4'd7,
        D_WEND  = 4'd8,  D_WREL  = 4'd9,  D_STAT  = 4'd10, D_STATB = 4'd11,
        D_BUSY  = 4'd12, D_FIN   = 4'd13;

    reg [5:0]   st, cret;
    reg [3:0]   ds;
    reg [47:0]  cmdf;
    reg [5:0]   cidx;                           // index of the command sent
    reg [1:0]   rtype;
    reg [7:0]   cnt;                            // bits of a command or response
    reg [47:0]  resp;
    reg         rok, rnone;                     // response good; no response at all
    reg         darm;                           // start the read engine as the command ends
    reg         v1, w1;                         // version 1 card; kept on the 1-bit bus
    reg [15:0]  rca;
    reg [15:0]  itries;
    reg [24:0]  tcnt;                           // clocks or card clocks
    reg         err, rinit, hdr;
    reg [191:0] hsh;
    reg [7:0]   bi;                             // buffer word for the block port

    // data engine
    reg [15:0]  dbuf [0:255];
    reg [11:0]  dn;                             // nibble (4-bit) or bit (1-bit) of the block
    /* verilator lint_off UNUSEDSIGNAL */
    reg [15:0]  rsh;                            // bit 15 shifts out unused
    /* verilator lint_on UNUSEDSIGNAL */
    reg [15:0]  crc0, crc1, crc2, crc3;
    reg         derr;
    reg [2:0]   sts;

    wire [31:0] blk  = hdr ? base : base + 32'd1 + b_lba;
    wire        full = g_blk && !hdr;           // the whole block goes through the port
    wire [7:0]  bil  = full ? 8'd255 : 8'd143;  // the port's last word
    wire [31:0] addr = card_hc ? blk : {blk[22:0], 9'd0};
    wire [5:0]  rdone = hdr ? S_HCHK : S_DONE;
    wire [31:0] r1st = resp[39:8];              // card status of an R1
    wire        r1bad = (r1st & 32'hFDF90008) != 32'd0;
    wire        rgood = rok && !r1bad;

    // the data unit dn: its word and position
    wire [7:0]  widx  = wide ? dn[9:2] : dn[11:4];
    wire        wlast = wide ? (dn[1:0] == 2'd3) : (dn[3:0] == 4'd15);
    wire        dlast = wide ? (dn == 12'd1023) : (dn == 12'd4095);
    // The buffer has one read port, registered (an inferred RAM block on parts
    // without LUT RAM): the block port's word in S_RDEL..S_RDQ, else the data
    // engine's. The engine moves only on a card-clock edge, at least two
    // clocks apart, so rq holds dbuf[widx] by the edge that uses it.
    wire        rbi   = (st == S_RDEL) || (st == S_RDQ);
    wire [7:0]  ra    = rbi ? bi : widx;
    reg  [15:0] rq;
    reg         rqok;
    always @(posedge clk) begin
        rq   <= dbuf[ra];
        rqok <= rbi || full || (widx < 8'd144);
    end
    wire [15:0] wword = rqok ? rq : 16'h0000;
    wire [3:0]  wnib  = wide ? (dn[1:0] == 2'd0 ? wword[15:12] : dn[1:0] == 2'd1 ? wword[11:8] :
                                dn[1:0] == 2'd2 ? wword[7:4] : wword[3:0])
                             : {3'b111, wword[~dn[3:0]]};
    wire [15:0] rword = wide ? {rsh[11:0], dat_q} : {rsh[14:0], dat_q[0]};
    wire [3:0]  doe   = wide ? 4'b1111 : 4'b0001;

    // the buffer's one write port: the block port's words, or a word read from the card
    wire        bw_fill = (st == S_WFILL) && b_wvalid && b_wready;
    wire        bw_card = fall && (ds == D_RDATA) && wlast && (full || widx < 8'd144);
    always @(posedge clk)
        if (bw_fill || bw_card)
            dbuf[bw_fill ? bi : widx] <= bw_fill ? b_wdata : rword;

    task command;                               // send idx/arg, response type rt, then st <= r
        input [5:0]  idx;
        input [31:0] arg;
        input [1:0]  rt;
        input [5:0]  r;
        begin
            cmdf  <= frame(idx, arg);
            cidx  <= idx;
            rtype <= rt;
            cret  <= r;
            cnt   <= 8'd0;
            st    <= S_C_GAP;
        end
    endtask

    always @(posedge clk) begin
        if (rst) begin
            st <= S_PWR; cret <= S_PWR; ds <= D_IDLE;
            half <= SLOW_M1;
            ready <= 1'b0; failed <= 1'b0; card_hc <= 1'b0; wide <= 1'b0;
            g_blk <= 1'b0; g_ok <= 1'b0; g_cyls <= 11'd0; g_heads <= 5'd0; g_spt <= 8'd0; g_ovh <= 10'd0;
            b_rvalid <= 1'b0; b_rdata <= 16'h0000; b_wready <= 1'b0; b_done <= 1'b0; b_err <= 1'b0;
            sd_cmd_o <= 1'b1; sd_cmd_oe <= 1'b0; sd_dat_o <= 4'b1111; sd_dat_oe <= 4'b0000;
            cmdf <= 48'd0; cidx <= 6'd0; rtype <= R_NONE; cnt <= 8'd0; resp <= 48'd0;
            rok <= 1'b0; rnone <= 1'b0; darm <= 1'b0; v1 <= 1'b0; w1 <= 1'b0; rca <= 16'd0;
            itries <= 16'd0; tcnt <= 25'd0; err <= 1'b0; rinit <= 1'b0; hdr <= 1'b0;
            hsh <= 192'd0; bi <= 8'd0;
            dn <= 12'd0; rsh <= 16'd0; crc0 <= 16'd0; crc1 <= 16'd0; crc2 <= 16'd0; crc3 <= 16'd0;
            derr <= 1'b0; sts <= 3'd0;
        end else begin
            // ================ control ================
            case (st)
                S_PWR:
                    if (tcnt == PWRUP_CLKS[24:0]) begin
                        tcnt <= 25'd0;
                        st   <= S_80;
                    end else
                        tcnt <= tcnt + 25'd1;

                S_80:                                   // 80 card clocks, CMD high
                    if (fall) begin
                        sd_cmd_oe <= 1'b1;
                        sd_cmd_o  <= 1'b1;
                        if (tcnt == 25'd79) begin
                            tcnt <= 25'd0;
                            st   <= S_CMD0;
                        end else
                            tcnt <= tcnt + 25'd1;
                    end

                S_CMD0: command(6'd0, 32'd0, R_NONE, S_CMD8);
                S_CMD8: command(6'd8, 32'h000001AA, R_R1, S_CMD8R);
                S_CMD8R: begin
                    itries <= 16'd0;
                    if (rnone) begin                    // no answer: version 1 (or no card)
                        v1 <= 1'b1;
                        st <= S_55;
                    end else if (rok && resp[19:8] == 12'h1AA) begin
                        v1 <= 1'b0;
                        st <= S_55;
                    end else
                        st <= S_FAIL;
                end
                S_55:  command(6'd55, 32'd0, R_R1, S_55R);
                S_55R: st <= rok ? S_41 : S_FAIL;
                S_41:  command(6'd41, v1 ? 32'h00FF8000 : 32'h40FF8000, R_R3, S_41R);
                S_41R:
                    if (!rok)
                        st <= S_FAIL;
                    else if (resp[39]) begin            // OCR bit 31: power-up done
                        card_hc <= resp[38] && !v1;
                        st      <= S_CMD2;
                    end else if (itries != INIT_TRIES[15:0]) begin
                        itries <= itries + 16'd1;
                        st     <= S_55;
                    end else
                        st <= S_FAIL;
                S_CMD2:  command(6'd2, 32'd0, R_R2, S_CMD2R);
                S_CMD2R: st <= rok ? S_CMD3 : S_FAIL;
                S_CMD3:  command(6'd3, 32'd0, R_R1, S_CMD3R);
                S_CMD3R:
                    if (rok) begin                      // R6: RCA in bits 31-16
                        rca  <= resp[39:24];
                        half <= FAST_M1;                // data transfer mode: the fast clock
                        st   <= S_CMD7;
                    end else
                        st <= S_FAIL;
                S_CMD7:  command(6'd7, {rca, 16'd0}, R_R1, S_CMD7R);
                S_CMD7R:
                    if (rgood) begin
                        tcnt <= 25'd0;
                        ds   <= D_BUSY;                 // R1b
                        st   <= S_CMD7B;
                    end else
                        st <= S_FAIL;
                S_CMD7B:
                    if (ds == D_FIN) begin
                        ds <= D_IDLE;
                        st <= derr ? S_FAIL : (WIDE != 0 && !w1) ? S_A55 : card_hc ? S_HDR : S_CMD16;
                    end
                S_A55:    command(6'd55, {rca, 16'd0}, R_R1, S_A55R);
                S_A55R:   st <= rgood ? S_ACMD6 : S_FAIL;
                S_ACMD6:  command(6'd6, 32'd2, R_R1, S_ACMD6R);
                S_ACMD6R:
                    if (rgood) begin
                        wide <= 1'b1;
                        st   <= card_hc ? S_HDR : S_CMD16;
                    end else
                        st <= S_FAIL;
                S_CMD16:  command(6'd16, 32'd512, R_R1, S_CMD16R);
                S_CMD16R: st <= rgood ? S_HDR : S_FAIL;

                // ---------------- volume header (decision 53; as sdspi) ----------------
                S_HDR:
                    if (rinit)                          // restarted after an error: report it
                        st <= S_DONE;
                    else begin
                        hdr <= 1'b1;
                        err <= 1'b0;
                        st  <= S_RD;
                    end
                S_HCHK:
                    if (err && wide) begin              // the 4-bit bus failed: start again on 1 bit
                        w1   <= 1'b1;
                        wide <= 1'b0;
                        err  <= 1'b0;
                        st   <= S_REST;
                    end else begin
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
                    failed    <= 1'b1;
                    ds        <= D_IDLE;
                    sd_dat_oe <= 4'b0000;
                    if (b_req && !b_done) begin
                        b_done <= 1'b1;
                        b_err  <= 1'b1;
                    end else if (!b_req) begin
                        b_done <= 1'b0;
                        b_err  <= 1'b0;
                    end
                end

                // ---------------- idle ----------------
                S_IDLE: begin
                    ready <= 1'b1;
                    err   <= 1'b0;
                    bi    <= 8'd0;
                    if (b_req && !b_done) begin
                        b_wready <= b_we;
                        st       <= b_we ? S_WFILL : S_RD;
                    end
                end

                // ---------------- read ----------------
                S_RD: begin
                    darm <= 1'b1;
                    command(6'd17, addr, R_R1, S_RDR);
                end
                S_RDR:
                    if (!rgood) begin
                        ds  <= D_IDLE;                  // the card is started again below
                        err <= 1'b1;
                        st  <= rdone;
                    end else
                        st <= S_RDW;
                S_RDW:
                    if (ds == D_FIN) begin
                        ds  <= D_IDLE;
                        err <= derr;
                        bi  <= 8'd0;
                        st  <= (derr || hdr) ? rdone : S_RDEL;
                    end
                S_RDEL:                                 // the read port takes bi
                    st <= S_RDQ;
                S_RDQ: begin
                    b_rdata  <= rq;
                    b_rvalid <= 1'b1;
                    st       <= S_RHAND;
                end
                S_RHAND:
                    if (b_rready) begin
                        b_rvalid <= 1'b0;
                        bi       <= bi + 8'd1;
                        st       <= (bi == bil) ? S_DONE : S_RDEL;
                    end

                // ---------------- write ----------------
                S_WFILL:
                    if (bw_fill) begin
                        bi <= bi + 8'd1;
                        if (bi == bil) begin
                            b_wready <= 1'b0;
                            st       <= S_WR;
                        end
                    end
                S_WR: command(6'd24, addr, R_R1, S_WRR);
                S_WRR:
                    if (!rgood) begin
                        err <= 1'b1;
                        st  <= S_DONE;
                    end else begin
                        tcnt <= 25'd0;
                        ds   <= D_WGAP;
                        st   <= S_WDW;
                    end
                S_WDW:
                    if (ds == D_FIN) begin
                        ds  <= D_IDLE;
                        err <= derr;
                        st  <= S_DONE;
                    end

                // ---------------- end of a request ----------------
                S_DONE:
                    if (err && !rinit) begin            // start the card again first (decision 58)
                        rinit <= 1'b1;
                        st    <= S_REST;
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
                S_REST: begin                           // from the top, at the slow clock
                    half      <= SLOW_M1;
                    wide      <= 1'b0;
                    ds        <= D_IDLE;
                    sd_dat_oe <= 4'b0000;
                    tcnt      <= 25'd0;
                    st        <= S_80;
                end

                // ---------------- command subroutine ----------------
                S_C_GAP:                                // 8 card clocks with CMD high (NCC, NRC)
                    if (fall) begin
                        sd_cmd_oe <= 1'b1;
                        sd_cmd_o  <= 1'b1;
                        if (cnt == 8'd7) begin
                            cnt <= 8'd0;
                            st  <= S_C_SEND;
                        end else
                            cnt <= cnt + 8'd1;
                    end
                S_C_SEND:
                    if (fall) begin
                        if (cnt == 8'd48) begin         // after the end bit: let go of CMD
                            sd_cmd_oe <= 1'b0;
                            sd_cmd_o  <= 1'b1;
                            cnt       <= 8'd0;
                            rok       <= rtype == R_NONE;
                            rnone     <= 1'b0;
                            st        <= (rtype == R_NONE) ? cret : S_C_RESP;
                            if (darm) begin             // read data may start before the response ends
                                darm <= 1'b0;
                                tcnt <= 25'd0;
                                ds   <= D_RWAIT;
                            end
                        end else begin
                            sd_cmd_o <= cmdf[47];
                            cmdf     <= {cmdf[46:0], 1'b0};
                            cnt      <= cnt + 8'd1;
                        end
                    end
                S_C_RESP:                               // wait for a start bit (NCR <= 64)
                    if (fall) begin
                        if (!cmd_q) begin
                            resp <= 48'd0;
                            cnt  <= 8'd1;
                            st   <= S_C_BITS;
                        end else if (cnt == 8'd80) begin
                            rok   <= 1'b0;
                            rnone <= 1'b1;
                            resp  <= 48'd0;
                            st    <= cret;
                        end else
                            cnt <= cnt + 8'd1;
                    end
                S_C_BITS:
                    if (fall) begin
                        resp <= {resp[46:0], cmd_q};
                        cnt  <= cnt + 8'd1;
                        if (cnt == ((rtype == R_R2) ? 8'd135 : 8'd47))
                            st <= S_C_CHK;
                    end
                S_C_CHK: begin
                    case (rtype)
                        R_R1:    rok <= resp[0] && resp[46] == 1'b0 && resp[45:40] == cidx
                                        && crc7(resp[47:8]) == resp[7:1];
                        default: rok <= resp[0];        // R2, R3: no CRC of their own to check
                    endcase
                    st <= cret;
                end

                default: st <= S_FAIL;
            endcase

            // ================ data engine (card clock falling edges) ================
            if (fall) case (ds)
                D_RWAIT:                                // start bit on DAT0
                    if (!dat_q[0]) begin
                        dn   <= 12'd0;
                        crc0 <= 16'd0; crc1 <= 16'd0; crc2 <= 16'd0; crc3 <= 16'd0;
                        ds   <= D_RDATA;
                    end else if (tcnt == NAC_SLOTS[24:0]) begin
                        derr <= 1'b1;
                        ds   <= D_FIN;
                    end else
                        tcnt <= tcnt + 25'd1;
                D_RDATA: begin
                    crc0 <= crc16(crc0, dat_q[0]);
                    crc1 <= crc16(crc1, dat_q[1]);
                    crc2 <= crc16(crc2, dat_q[2]);
                    crc3 <= crc16(crc3, dat_q[3]);
                    rsh  <= rword;
                    if (wlast && hdr && widx < 8'd12)
                        hsh <= {hsh[175:0], rword};
                    if (dlast) begin
                        dn <= 12'd0;
                        ds <= D_RCRC;
                    end else
                        dn <= dn + 12'd1;
                end
                D_RCRC: begin                           // the CRCs run on through their own bits
                    crc0 <= crc16(crc0, dat_q[0]);
                    crc1 <= crc16(crc1, dat_q[1]);
                    crc2 <= crc16(crc2, dat_q[2]);
                    crc3 <= crc16(crc3, dat_q[3]);
                    dn   <= dn + 12'd1;
                    if (dn == 12'd15) ds <= D_REND;
                end
                D_REND: begin                           // end bit; every CRC must now be 0
                    derr <= !dat_q[0] || crc0 != 16'd0 ||
                            (wide && (!(&dat_q) || crc1 != 16'd0 || crc2 != 16'd0 || crc3 != 16'd0));
                    ds   <= D_FIN;
                end

                D_WGAP: begin                           // NWR: two card clocks with DAT high
                    sd_dat_oe <= doe;
                    sd_dat_o  <= 4'b1111;
                    if (tcnt == 25'd1) begin
                        dn   <= 12'd0;
                        crc0 <= 16'd0; crc1 <= 16'd0; crc2 <= 16'd0; crc3 <= 16'd0;
                        ds   <= D_WDATA;
                    end
                    tcnt <= tcnt + 25'd1;
                end
                D_WDATA:                                // start bit, then the data units
                    if (tcnt == 25'd2) begin
                        sd_dat_o <= {wide ? 3'b000 : 3'b111, 1'b0};
                        tcnt     <= 25'd3;
                    end else begin
                        sd_dat_o <= wnib;
                        crc0 <= crc16(crc0, wnib[0]);
                        crc1 <= crc16(crc1, wnib[1]);
                        crc2 <= crc16(crc2, wnib[2]);
                        crc3 <= crc16(crc3, wnib[3]);
                        if (dlast) begin
                            dn <= 12'd0;
                            ds <= D_WCRC;
                        end else
                            dn <= dn + 12'd1;
                    end
                D_WCRC: begin
                    sd_dat_o <= wide ? {crc3[15], crc2[15], crc1[15], crc0[15]} : {3'b111, crc0[15]};
                    crc0 <= {crc0[14:0], 1'b0};
                    crc1 <= {crc1[14:0], 1'b0};
                    crc2 <= {crc2[14:0], 1'b0};
                    crc3 <= {crc3[14:0], 1'b0};
                    dn   <= dn + 12'd1;
                    if (dn == 12'd15) ds <= D_WEND;
                end
                D_WEND: begin
                    sd_dat_o <= 4'b1111;
                    ds       <= D_WREL;
                end
                D_WREL: begin                           // let go after the end bit
                    sd_dat_oe <= 4'b0000;
                    tcnt      <= 25'd0;
                    ds        <= D_STAT;
                end
                D_STAT:                                 // CRC status start bit on DAT0
                    if (tcnt != 25'd0 && !dat_q[0]) begin
                        dn <= 12'd0;
                        ds <= D_STATB;
                    end else if (tcnt == 25'd32) begin
                        derr <= 1'b1;
                        ds   <= D_FIN;
                    end else
                        tcnt <= tcnt + 25'd1;
                D_STATB: begin                          // three status bits and the end bit
                    sts <= {sts[1:0], dat_q[0]};
                    dn  <= dn + 12'd1;
                    if (dn == 12'd3) begin
                        if ({sts[2:0], dat_q[0]} != 4'b0101) begin
                            derr <= 1'b1;               // not "accepted"
                            ds   <= D_FIN;
                        end else begin
                            tcnt <= 25'd0;
                            ds   <= D_BUSY;
                        end
                    end
                end
                D_BUSY:                                 // DAT0 low while the card is busy
                    if (tcnt >= 25'd2 && dat_q[0])
                        ds <= D_FIN;
                    else if (tcnt == BUSY_SLOTS[24:0]) begin
                        derr <= 1'b1;
                        ds   <= D_FIN;
                    end else
                        tcnt <= tcnt + 25'd1;
                default: ;
            endcase

            // a new transfer starts with no error
            if ((st == S_RD) || (st == S_WRR && rgood) || (st == S_CMD7R && rgood))
                derr <= 1'b0;
        end
    end

endmodule

`default_nettype wire
