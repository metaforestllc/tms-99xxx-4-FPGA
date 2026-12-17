`timescale 1ns / 1ps
`default_nettype none
// disk.v - TILINE disk controller, TPCS >F800, interrupt 13
// (docs/rtl1-core-spec.md §11.2; decision 52), after sim990's simdsk.c,
// which boot10a, uboot and V6 (drv_990.s, dsk_990.c) run against.
//
// Registers: eight words at >1FF800->1FF80E, plain read/write memory for the
// CPU (d_* port from memsys; answered in one cycle whatever the controller
// is doing). Other words of the TPCS window answer d_nodev (TILINE timeout).
//   W0 +0  status (high byte), attention bits 7-4, attention mask 3-0
//   W1 +2  command (bits 10-8), transfer inhibit >0800, head (bits 5-0)
//   W2 +4  sector (low byte)
//   W3 +6  cylinder (bits 10-0)
//   W4 +8  byte count
//   W5 +A  buffer address, bits 15-0
//   W6 +C  unit select (bits 11-8: >0800 unit 0), address bits 20-16 (bits 4-0)
//   W7 +E  bit 15 idle, 14 complete, 13 error, 12 interrupt enable, error bits
// A CPU write to W7 with bit 15 clear starts a command (ignored while one
// runs). A CPU write to W1-W6 clears W0 (as sim990: DNOS expects it).
// Byte writes reach here as word read-modify-write by the core.
//
// Commands (W1 bits 10-8):
//   0 store registers   up to 3 words: words per track, sectors per track
//                       and overhead/2, heads << 11 | cylinders
//   2 read data         by DMA, over sector, head and cylinder boundaries
//   3 write data        the same; a short last sector is zero filled
//   4 read unformatted  up to 3 words: head << 11 | cylinder, >0100 | sector,
//                       words per sector
//   6 seek, 7 restore   no motion; attention bit for the unit set in W0
//   1 write format, 5 write unformatted: complete with no effect
// Only unit 0 exists (and only while g_ok); others answer W0 off line and
// W7 error, unit error. The buffer address is (W6 bits 4-0 << 16) | W5
// (with a24, the 99115A: W6 bits 7-0, a 24-bit address, decision 75), and
// address and count are rounded up to even, as sim990. DMA to physical
// memory that isn't there is ignored (as sim990). Transfer inhibit reads
// the sectors without storing them.
//
// Completion (as simdsk.c): the parameter checks that fail (no unit,
// cylinder, head or sector out of range) post their W0/W7 bits and leave the
// interrupt enable as written. A command that runs posts W7 | complete |
// idle with the interrupt enable cleared. Either way, if the interrupt
// enable was set, the completion request is raised.
// Interrupt 13 is a level: the completion request, or any attention bit
// whose mask bit is set. The completion request clears on any CPU write to
// W7 (V6 writes >80 to the high byte).
// Reset and RSET: W0 = 0, W7 = idle, error, abnormal completion (>A100).
//
// Sectors live one per 512-byte block (decision 52): block = (cylinder x
// heads + head) x sectors per track + sector. The block port moves the
// first 144 words (288 bytes) of a block, left byte first; the card layer
// pads and discards the rest. A block volume (g_blk, decision 80: the
// volume header gives 512 as the sector length) has no geometry: W2:W3 is
// a 32-bit block number, each block moves whole (256 words), successive
// blocks follow it, and there are no cylinder, head or sector checks (a
// block past the card's end fails with a data error). Seek and restore
// set the attention bit; store registers and read unformatted report
// 512-byte sectors. Geometry comes in on g_* (spec §16: from a
// header block or set by the board).
//
// Block port: b_req is held with b_we and b_lba until the device answers
// b_done (a level, held until b_req drops; b_err is valid with it). Words
// move on b_rvalid & b_rready (read) and b_wvalid & b_wready (write), one
// per clock at most. The device may answer b_done before all the words have
// moved (it gave up: no data token, an error token, an R1 error); the sector
// then ends with W7 error and data error, as a b_err at the end does.

module disk (
    input  wire        clk,
    input  wire        rst,
    input  wire        rst_io,              // RSET
    input  wire        a24,                 // 99115A (decision 75): W6 bits 7-0 are address bits 23-16
    // geometry of unit 0
    input  wire        g_ok,                // a volume is present
    input  wire [10:0] g_cyls,
    input  wire [4:0]  g_heads,
    input  wire [7:0]  g_spt,
    input  wire [9:0]  g_ovh,               // overhead bytes per sector (reported only)
    input  wire        g_blk,               // a block volume (decision 80): 512-byte blocks, W2:W3 the block number
    // CPU access to the TPCS window (memsys d_*)
    input  wire        d_req,
    input  wire        d_we,
    input  wire [8:0]  d_wa,
    input  wire [15:0] d_wdata,
    output reg  [15:0] d_rdata,
    output reg         d_ack,
    output reg         d_nodev,
    // DMA (memsys x_*)
    output reg         x_req,
    output reg         x_we,
    output reg  [23:0] x_pa,
    output reg  [15:0] x_wdata,
    input  wire [15:0] x_rdata,
    input  wire        x_ack,
    // block device (sdspi, or the testbench model)
    output reg         b_req,
    output reg         b_we,
    output reg  [31:0] b_lba,
    input  wire        b_rvalid,
    input  wire [15:0] b_rdata,
    output reg         b_rready,
    output reg         b_wvalid,
    output reg  [15:0] b_wdata,
    input  wire        b_wready,
    input  wire        b_done,
    input  wire        b_err,
    // interrupt 13
    output wire        irq
);

    localparam [7:0]  LWORD  = 8'd143;              // last word of a 288-byte sector
    localparam [15:0] SWORDS = 16'd144;
    localparam [15:0] OLBIT = 16'h8000, ECBIT = 16'h0800, SIBIT = 16'h0400,
                      TTBIT = 16'h0020;             // W0 (TTBIT: sector out of range, as sim990)
    localparam [15:0] IDLEB = 16'h8000, COMPB = 16'h4000, ERRB = 16'h2000,
                      INTB  = 16'h1000, ABNB  = 16'h0100, DEB  = 16'h0040,
                      UEB   = 16'h0001;             // W7
    localparam [2:0]  C_STORE = 3'd0, C_READ = 3'd2, C_WRITE = 3'd3,
                      C_RUFMT = 3'd4, C_SEEK = 3'd6, C_RESTORE = 3'd7;

    localparam [3:0] S_IDLE = 4'd0, S_CHECK = 4'd1, S_REGS = 4'd2, S_SEC = 4'd3,
                     S_RW = 4'd4, S_WF = 4'd5, S_DMA = 4'd6, S_BWAIT = 4'd7,
                     S_NEXT = 4'd8, S_DONE = 4'd9, S_DMAD = 4'd10;

    reg [15:0] w [0:7];
    reg        ireq;                        // completion request
    reg        start;                       // a CPU write to W7 asked for a command

    assign irq = ireq | (|(w[0][7:4] & w[0][3:0]));

    reg [3:0]  st;
    reg [2:0]  cmd;
    reg        tih;
    reg [10:0] cyl;
    reg [5:0]  head;
    reg [7:0]  sect;
    reg        bm;                          // block mode: the volume's, at the command's start
    reg [31:0] blk;                         // block mode: the block number
    reg [23:0] addr;
    reg [16:0] left;                        // bytes still to move
    reg [7:0]  wi;                          // word within the sector
    reg [15:0] w0n, w7n;                    // W0/W7 posted at completion
    reg        normal;                      // completion sets complete/idle, takes INT
    reg [1:0]  ri;                          // store / read-unformatted word index
    reg [15:0] wbuf;                        // write: next word for the block
    reg        wbuf_ok;

    // block number, pipelined in two registers (a faster clock,
    // docs/tomorrow.md): lba is right two clocks after cyl, head or sect
    // change, so S_SEC waits for lwait to run out
    reg  [15:0] trk;
    reg  [23:0] lba;
    reg  [1:0]  lwait;
    always @(posedge clk) begin
        trk <= cyl * g_heads + {10'd0, head};
        lba <= trk * g_spt + {16'd0, sect};
    end

    // the store-registers words
    wire [10:0] slen  = (bm ? 11'd512 : 11'd288) + {1'b0, g_ovh};
    wire [18:0] wtrk  = g_spt * slen;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [18:0] wtrkh = wtrk >> 1;
    /* verilator lint_on UNUSEDSIGNAL */

    reg [15:0] regword;
    always @(*) begin
        if (cmd != C_RUFMT)
            case (ri)
                2'd0:    regword = wtrkh[15:0];
                2'd1:    regword = {g_spt, 8'h00} | {7'd0, g_ovh[9:1]};
                default: regword = {g_heads, g_cyls};
            endcase
        else
            case (ri)
                2'd0:    regword = {head[4:0], cyl};
                2'd1:    regword = {8'h01, sect};
                default: regword = bm ? 16'd256 : SWORDS;
            endcase
    end

    wire unit0 = (w[6][11:8] == 4'h8) && g_ok;
    wire [7:0] lastw = bm ? 8'd255 : LWORD;  // last word of a sector or block

    integer k;
    always @(posedge clk) begin
        d_ack   <= 1'b0;
        d_nodev <= 1'b0;
        if (rst || rst_io) begin
            for (k = 0; k < 7; k = k + 1) w[k] <= 16'h0000;
            w[7]     <= IDLEB | ERRB | ABNB;
            ireq     <= 1'b0;
            start    <= 1'b0;
            st       <= S_IDLE;
            x_req    <= 1'b0;
            x_we     <= 1'b0;
            x_pa     <= 24'd0;
            x_wdata  <= 16'h0000;
            b_req    <= 1'b0;
            b_we     <= 1'b0;
            b_lba    <= 32'd0;
            b_rready <= 1'b0;
            b_wvalid <= 1'b0;
            b_wdata  <= 16'h0000;
            d_rdata  <= 16'h0000;
            cmd <= 3'd0; tih <= 1'b0; cyl <= 11'd0; head <= 6'd0; sect <= 8'd0;
            bm <= 1'b0; blk <= 32'd0;
            addr <= 24'd0; left <= 17'd0; wi <= 8'd0;
            w0n <= 16'h0000; w7n <= 16'h0000; normal <= 1'b1; ri <= 2'd0;
            wbuf <= 16'h0000; wbuf_ok <= 1'b0; lwait <= 2'd0;
        end else begin
            // ---------------- CPU register access ----------------
            if (d_req && !d_ack) begin
                d_ack <= 1'b1;
                if (d_wa[8:3] != 6'd0)
                    d_nodev <= 1'b1;
                else if (d_we) begin
                    w[d_wa[2:0]] <= d_wdata;
                    if (d_wa[2:0] != 3'd0 && d_wa[2:0] != 3'd7)
                        w[0] <= 16'h0000;
                    if (d_wa[2:0] == 3'd7) begin
                        ireq <= 1'b0;
                        if (!d_wdata[15] && st == S_IDLE) start <= 1'b1;
                    end
                end else
                    d_rdata <= w[d_wa[2:0]];
            end

            // ---------------- command engine ----------------
            case (st)
                S_IDLE: if (start) begin
                    start   <= 1'b0;
                    cmd     <= w[1][10:8];
                    tih     <= w[1][11];
                    head    <= w[1][5:0];
                    sect    <= w[2][7:0];
                    cyl     <= w[3][10:0];
                    bm      <= g_blk;
                    blk     <= {w[2], w[3]};
                    left    <= ({1'b0, w[4]} + 17'd1) & 17'h1FFFE;
                    addr    <= ({a24 ? w[6][7:5] : 3'b000, w[6][4:0], w[5]} + 24'd1) & 24'hFFFFFE;
                    w0n     <= {8'h00, w[0][7:0]};
                    w7n     <= w[7];
                    normal  <= 1'b1;
                    ri      <= 2'd0;
                    st      <= S_CHECK;
                end

                S_CHECK: begin
                    st <= S_DONE;
                    if (!unit0) begin
                        w0n    <= w0n | OLBIT;
                        w7n    <= w7n | IDLEB | ERRB | UEB;
                        normal <= 1'b0;
                    end else if (cmd == C_STORE)
                        st <= S_REGS;
                    else if (cmd == C_RESTORE)
                        w0n <= w0n | 16'h0080;                  // attention, unit 0
                    else if (bm) begin                          // block volume: no geometry checks
                        if (cmd == C_SEEK)
                            w0n <= w0n | 16'h0080;
                        else if (cmd == C_RUFMT)
                            st <= S_REGS;
                        else if ((cmd == C_READ || cmd == C_WRITE) && left != 17'd0) begin
                            st    <= S_SEC;
                            lwait <= 2'd2;
                        end
                    end else if (cyl >= g_cyls) begin
                        w0n    <= w0n | SIBIT;
                        w7n    <= w7n | IDLEB | COMPB | ERRB | UEB;
                        normal <= 1'b0;
                    end else if (cmd == C_SEEK)
                        w0n <= w0n | 16'h0080;
                    else if (head >= {1'b0, g_heads}) begin
                        w0n    <= w0n | ECBIT;
                        w7n    <= w7n | IDLEB | COMPB | ERRB;
                        normal <= 1'b0;
                    end else if (sect >= g_spt) begin
                        w0n    <= w0n | TTBIT;
                        w7n    <= w7n | IDLEB | COMPB | ERRB;
                        normal <= 1'b0;
                    end else if (cmd == C_RUFMT)
                        st <= S_REGS;
                    else if ((cmd == C_READ || cmd == C_WRITE) && left != 17'd0)
                        st    <= S_SEC;
                        lwait <= 2'd2;
                end

                // store registers / read unformatted: up to three words by DMA
                S_REGS:
                    if (left == 17'd0 || ri == 2'd3)
                        st <= S_DONE;
                    else begin
                        x_req   <= 1'b1;
                        x_we    <= 1'b1;
                        x_pa    <= addr;
                        x_wdata <= regword;
                        st      <= S_DMA;
                    end

                // open a block, once lba has caught up
                S_SEC: if (lwait != 2'd0)
                    lwait <= lwait - 2'd1;
                else begin
                    b_req    <= 1'b1;
                    b_we     <= (cmd == C_WRITE);
                    b_lba    <= bm ? blk : {8'd0, lba};
                    b_rready <= (cmd != C_WRITE);
                    wi       <= 8'd0;
                    wbuf_ok  <= 1'b0;
                    st       <= (cmd == C_WRITE) ? S_WF : S_RW;
                end

                // read: a word from the block goes to memory (or is dropped).
                // b_done before the data: the device gave up (no token,
                // error token, R1 error): end the sector as S_BWAIT does on
                // an error.
                S_RW:
                    if (b_done) begin
                        b_req    <= 1'b0;
                        b_rready <= 1'b0;
                        w7n      <= w7n | ERRB | DEB;
                        st       <= S_NEXT;
                    end else if (b_rready && b_rvalid) begin
                        b_rready <= 1'b0;
                        if (left != 17'd0 && !tih) begin
                            x_req   <= 1'b1;
                            x_we    <= 1'b1;
                            x_pa    <= addr;
                            x_wdata <= b_rdata;
                            st      <= S_DMA;
                        end else begin
                            wi <= wi + 8'd1;
                            if (left != 17'd0) left <= left - 17'd2;
                            if (wi == lastw) st <= S_BWAIT;
                            else b_rready <= 1'b1;
                        end
                    end

                // write: fetch a word from memory (zero past the count), hand it on;
                // b_done before the last word: the device gave up (R1 error)
                S_WF:
                    if (b_done) begin
                        b_req    <= 1'b0;
                        b_wvalid <= 1'b0;
                        w7n      <= w7n | ERRB | DEB;
                        st       <= S_NEXT;
                    end else if (!wbuf_ok) begin
                        if (left != 17'd0) begin
                            x_req <= 1'b1;
                            x_we  <= 1'b0;
                            x_pa  <= addr;
                            st    <= S_DMA;
                        end else begin
                            wbuf    <= 16'h0000;
                            wbuf_ok <= 1'b1;
                        end
                    end else if (!b_wvalid) begin
                        b_wvalid <= 1'b1;
                        b_wdata  <= wbuf;
                    end else if (b_wready) begin
                        b_wvalid <= 1'b0;
                        wbuf_ok  <= 1'b0;
                        wi       <= wi + 8'd1;
                        if (wi == lastw) st <= S_BWAIT;
                    end

                // x_ack ends the request and latches read data only; the rest
                // follows in S_DMAD, a clock later, so the counters and the
                // state don't load on memsys's combinational x_ack (the
                // 120 MHz build, spec §17.20)
                S_DMA: if (x_ack) begin
                    x_req <= 1'b0;
                    if (!x_we) wbuf <= x_rdata;
                    st    <= S_DMAD;
                end

                S_DMAD: begin
                    addr  <= addr + 24'd2;
                    if (left != 17'd0) left <= left - 17'd2;
                    case (cmd)
                        C_STORE, C_RUFMT: begin
                            ri <= ri + 2'd1;
                            st <= S_REGS;
                        end
                        C_READ: begin
                            wi <= wi + 8'd1;
                            if (wi == lastw) st <= S_BWAIT;
                            else begin
                                b_rready <= 1'b1;
                                st       <= S_RW;
                            end
                        end
                        default: begin                          // write
                            wbuf_ok <= 1'b1;
                            st      <= S_WF;
                        end
                    endcase
                end

                // the block device finishes the sector
                S_BWAIT: if (b_done) begin
                    b_req <= 1'b0;
                    if (b_err) w7n <= w7n | ERRB | DEB;
                    st <= S_NEXT;
                end

                // next sector (sim990 bumpsector), unless done or failed
                S_NEXT:
                    if (left == 17'd0 || w7n[13])
                        st <= S_DONE;
                    else if (!b_done) begin                     // device saw b_req drop
                        if (bm)
                            blk <= blk + 32'd1;
                        else if (sect == g_spt - 8'd1) begin
                            sect <= 8'd0;
                            if (head == {1'b0, g_heads} - 6'd1) begin
                                head <= 6'd0;
                                cyl  <= (cyl == g_cyls - 11'd1) ? 11'd0 : cyl + 11'd1;
                            end else
                                head <= head + 6'd1;
                        end else
                            sect <= sect + 8'd1;
                        st    <= S_SEC;
                        lwait <= 2'd2;
                    end

                S_DONE: begin
                    w[0] <= w0n;
                    w[7] <= normal ? ((w7n & ~INTB) | COMPB | IDLEB) : w7n;
                    if (w7n[12]) ireq <= 1'b1;
                    st   <= S_IDLE;
                end

                default: st <= S_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
