`timescale 1ns / 1ps
`default_nettype none
// memsys.v - physical memory system (docs/rtl1-core-spec.md §3, §4.4, §9).
//
// Two masters, one access at a time:
//   core  m_*: after the mapper (physical byte address pa, mapping error perr)
//   DMA   x_*: physical byte address x_pa, from the disk controller (§4.4)
// The DMA master goes first when both wait, except between the core's
// interlocked read (m_lock, the SOPL read of ABS) and the core's next
// access, which stay adjacent (decision 46).
//
// Routing by physical address:
//   >000000->07FFFF  SRAM, 512 KB, through sram16 (decision 50)
//   >1FF800->1FFBFF  TPCS device window: d_* port; a device that does not
//                    answer an address raises d_nodev with d_ack, which
//                    counts as no memory
//   >1FFC00->1FFFFF  boot ROM, 512 words, read only; writes are dropped
// BIOS overlay (spec §10.8), core accesses only, while ovl is set:
//   >00D000->00F7FF  BIOS ROM words >0000->13FF, in place of the SRAM
//   >1FFC00->1FFFFF  BIOS ROM words >1400->15FF, in place of the boot ROM
//   (decision 97: the low part starts at >D000, 11 KB in all)
//   Read only; writes are dropped. DMA always reaches the SRAM and the
//   boot ROM.
//   anything else    no memory: TILINE timeout. For the core: completes
//                    with m_tlto (the core abandons the instruction, as for
//                    a mapping error) and pulses tl_timeout (error register
//                    bit 15). V6 sizes memory this way (mmu_990.s clearimg);
//                    sim990 does the same. For DMA: x_tlto, nothing else.
//
// Internal memory (MEM_KB != 0, spec §9.2): main memory is MEM_KB KB of
// block RAM at physical 0 instead of the SRAM; addresses from MEM_KB KB up
// are no memory (TILINE timeout), so V6 sizes it as usual. A write takes
// 2 clocks (M_IDLE, then M_ACC writes and acknowledges), a read 3 (M_IDLE,
// M_ACC addresses the RAM, M_B1 acknowledges with its output). The
// workspace cache is left out: it could not be faster.
//
// Workspace cache (Claude's design, spec §9.1): a direct-mapped,
// write-through cache of SRAM words, 2^WSC_AW entries, tagged by physical
// address. Only the core's workspace-register accesses and map-file word
// reads of LMF, LDS and LDD (m_ws; "WS" below covers both) fill it: a WS
// read that misses fills its entry, and a WS write fills or updates it. Any
// other SRAM write, from the core or DMA, updates an entry that holds its
// address. Every write still goes to the SRAM, so the SRAM is always current:
// a change of WP or of the map needs nothing, and reads other than WS reads
// go to the SRAM as before. A WS read looks in the cache one clock after it
// is accepted (in M_ACC): a hit completes from the cache, a miss goes on to
// the SRAM one clock later than without the cache. WSC_EN = 0 leaves the
// cache out.
//
// Decode (for a faster clock, docs/tomorrow.md): M_IDLE only registers the
// request: the address from the mapper (pa), its mapping error (perr), the
// data. Everything after decodes from those registers in M_ACC, the clock
// after, which also starts the access: the SRAM wrapper and the device
// window see their request in M_ACC, the block RAM and boot ROM read from
// the registered address, and a WS read looks in the cache. So the mapper's
// adder and limit compare end at registers, and no access takes a clock more
// than when M_IDLE decoded them.
//
// Completion: m_ack (x_ack) is high for one clock, in the state whose data
// is ready (M_ACC for a mapping error, no memory, a ROM write, a block RAM
// write or a cache hit; M_B1; M_SRAM with the SRAM's ack; M_ROM; M_DONE
// after a device), which then returns to M_IDLE. Read data comes with it
// (m_rdata is combinational from that source).
//
// A mapping error (perr) completes in M_ACC with m_err and no access.
// m_err and m_tlto are valid with m_ack; x_tlto with x_ack. tl_timeout is
// high with the m_ack of a TILINE timeout.
// Handshakes as spec §4.1: req held until ack, a one-cycle pulse, and
// dropped in the cycle after. The same holds on the d_* port.

module memsys #(
    parameter integer SRAM_WAIT    = 2,
    parameter         BOOTROM_FILE = "",
    parameter         BIOS_FILE    = "",    // BIOS overlay image, 5632 words
    parameter integer WSC_EN       = 1,     // workspace cache on
    parameter integer WSC_AW       = 8,     // its index bits: 2^WSC_AW words
    parameter integer MEM_KB       = 0      // 0: SRAM; else block RAM of this many KB (spec §9.2)
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        ovl,             // BIOS overlay on (crusys, §10.8)
    input  wire        nodev,           // 99115A (decision 74): no device page at >1FF800
    // core, through the mapper
    input  wire        m_req,
    input  wire        m_we,
    input  wire        m_lock,          // with m_req: the interlocked read
    input  wire        m_ws,            // with m_req: a workspace register or map-file word access
    input  wire [15:0] m_wdata,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [20:0] pa,              // byte address; bit 0 unused (word accesses)
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire        perr,
    output reg  [15:0] m_rdata,
    output wire        m_ack,
    output wire        m_err,
    output wire        m_tlto,
    output wire        tl_timeout,
    // DMA master (physical)
    input  wire        x_req,
    input  wire        x_we,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [23:0] x_pa,         // bits 23-21 not 0: no memory (decision 75)
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire [15:0] x_wdata,
    output wire [15:0] x_rdata,
    output wire        x_ack,
    output wire        x_tlto,
    // TPCS device window, word address within >1FF800->1FFBFF
    output wire        d_req,
    output wire        d_we,
    output wire [8:0]  d_wa,
    output wire [15:0] d_wdata,
    input  wire [15:0] d_rdata,
    input  wire        d_ack,
    input  wire        d_nodev,
    // SRAM pins (sram16)
    output wire [18:0] sram_a,
    output wire [7:0]  sram_d_o,
    input  wire [7:0]  sram_d_i,
    output wire        sram_d_oe,
    output wire        sram_ce_n,
    output wire        sram_oe_n,
    output wire        sram_we_n,
    // debug: a workspace read answered by the cache (one clock)
    output wire        wc_hitp
);

    localparam [2:0] M_IDLE = 3'd0, M_ACC = 3'd1, M_SRAM = 3'd2, M_ROM = 3'd3,
                     M_DEV  = 3'd4, M_DONE = 3'd5, M_B1 = 3'd6;
    localparam integer WSC_ON = (WSC_EN != 0 && MEM_KB == 0) ? 1 : 0;
    localparam integer MEM_W  = (MEM_KB == 0) ? 1 : MEM_KB * 512;   // words

    reg  [2:0]  state;
    reg         own;                    // 0 core, 1 DMA
    /* verilator lint_off UNUSEDSIGNAL */
    reg  [20:1] ra;                     // bits 20-19 only decoded before latching
    /* verilator lint_on UNUSEDSIGNAL */
    reg         rwe;
    reg  [15:0] rwd;
    reg  [15:0] rdata;
    reg         rerr;                   // the core's mapping error for this access
    reg         dnomem;                 // the device window did not answer
    reg         locked;                 // core interlocked pair in progress
    reg         rws;                    // this access is the core's WS access
    reg         rovl;                   // core access to the BIOS overlay's low part
    reg         rhi;                    // DMA above the 21-bit space: no memory

    wire        take_x  = x_req && !locked;
    wire [20:1] sel_a   = take_x ? x_pa[20:1] : pa[20:1];
    wire        sel_we  = take_x ? x_we : m_we;

    // decode of the registered request (M_ACC)
    wire        acc     = (state == M_ACC);
    wire        is_main = ((MEM_KB == 0) ? (ra[20:19] == 2'b00) : ({12'd0, ra} < MEM_W)) && !rovl && !rhi;
    wire        is_top  = (ra[20:10] == 11'h7FF) && !rhi;
    wire        is_rcpy = (ra[20:10] == 11'h7FC) && !rhi;   // the boot ROM again, never overlaid
    wire        is_rom  = is_top || is_rcpy || rovl;
    wire        is_dev  = (ra[20:10] == 11'h7FE) && !nodev && !rhi;
    wire        a_ok    = acc && !rerr;
    wire        a_main  = a_ok && is_main;
    wire        a_nomem = a_ok && !is_main && !is_rom && !is_dev;
    wire        a_look  = a_main && (WSC_ON != 0) && rws && !rwe;  // WS read: the cache first

    // ---------------- boot ROM (block RAM, registered read) ----------------
    reg [15:0] rom [0:511];
    reg [15:0] rom_q;
    always @(posedge clk) rom_q <= rom[ra[9:1]];

    // BIOS overlay ROM (decision 97): the low part by ra[13:1] less >1800
    // (>00D000->00F7FF gives >0000->13FF), the top 1 KB at >1400->15FF
    reg [15:0]  bios [0:5631];
    reg [15:0]  bios_q;
    wire [1:0]  bseg = ra[13:12] - 2'd1;    // >D, >E, >F give 0, 1, 2
    wire [12:0] bix = rovl ? {bseg, ra[11:1]} : {4'b1010, ra[9:1]};
    always @(posedge clk) bios_q <= bios[bix];
    wire [15:0] romd = (rovl || (ovl && !own && !is_rcpy)) ? bios_q : rom_q;

    integer i;
    initial begin
        for (i = 0; i < 512; i = i + 1) rom[i] = 16'h0000;
        if (BOOTROM_FILE != "") $readmemh(BOOTROM_FILE, rom);
        for (i = 0; i < 5632; i = i + 1) bios[i] = 16'h0000;
        if (BIOS_FILE != "") $readmemh(BIOS_FILE, bios);
    end

    // ---------------- internal memory (MEM_KB != 0) ----------------
    function integer clog2;
        input integer v;
        integer t;
        begin
            clog2 = 0;
            for (t = v - 1; t > 0; t = t >> 1) clog2 = clog2 + 1;
        end
    endfunction
    localparam integer MEM_AW = (MEM_W > 1) ? clog2(MEM_W) : 1;     // word address bits

    wire [15:0] bram_q;
    generate if (MEM_KB != 0) begin : g_bram
        reg [15:0] bram [0:MEM_W-1];
        reg [15:0] q;
        integer k;
        initial for (k = 0; k < MEM_W; k = k + 1) bram[k] = 16'h0000;   // as the FPGA powers up
        // simple dual port, both from the registered address: a write is
        // done in M_ACC; a read is addressed in M_ACC and its data
        // acknowledged in M_B1
        wire b_wr = a_main && rwe;
        always @(posedge clk) begin
            if (b_wr) bram[ra[MEM_AW:1]] <= rwd;
            q <= bram[ra[MEM_AW:1]];
        end
        assign bram_q = q;
    end else begin : g_nobram
        assign bram_q = 16'h0000;
    end endgenerate

    // ---------------- SRAM ----------------
    wire [15:0] s_rd;
    wire        s_ack;
    sram16 #(.WAIT(SRAM_WAIT)) u_sram (
        .clk(clk), .rst(rst),
        .req((state == M_SRAM) || (a_main && !a_look)), .we(rwe), .be(2'b11), .wa(ra[18:1]), .wd(rwd),
        .rd(s_rd), .ack(s_ack),
        .sa(sram_a), .sd_o(sram_d_o), .sd_i(sram_d_i), .sd_oe(sram_d_oe),
        .ce_n(sram_ce_n), .oe_n(sram_oe_n), .we_n(sram_we_n));

    // ---------------- workspace cache ----------------
    localparam integer WSC_N  = 1 << WSC_AW;
    localparam integer WSC_TW = 18 - WSC_AW;            // tag: ra[18:WSC_AW+1]
    reg  [WSC_TW+15:0] wc [0:WSC_N-1];                  // {tag, data}; no reset
    reg  [WSC_N-1:0]   wv;                              // valid
    wire [WSC_AW-1:0]  wi     = ra[WSC_AW:1];
    wire [WSC_TW+15:0] wc_q   = wc[wi];
    wire               wc_hit = (WSC_ON != 0) && wv[wi] && (wc_q[WSC_TW+15:16] == ra[18:WSC_AW+1]);
    // fill or update at the end of an SRAM access: a WS access fills; any
    // write updates an entry holding its address
    wire               wc_we  = (WSC_ON != 0) && (state == M_SRAM) && s_ack &&
                                ((!own && rws) || (rwe && wc_hit));
    wire [15:0]        wc_d   = rwe ? rwd : s_rd;
    always @(posedge clk) if (wc_we) wc[wi] <= {ra[18:WSC_AW+1], wc_d};
    wire               a_hit  = a_look && wc_hit;
    assign wc_hitp = a_hit;

    // ---------------- device window ----------------
    assign d_req   = (state == M_DEV) || (a_ok && is_dev);    // d_ack comes a clock later at the soonest
    assign d_we    = rwe;
    assign d_wa    = ra[9:1];
    assign d_wdata = rwd;

    // ---------------- completions ----------------
    wire   a_fin   = (acc && rerr) || a_nomem || a_hit ||
                     (a_ok && is_rom && rwe) ||                 // ROM writes dropped
                     ((MEM_KB != 0) && a_main && rwe);          // block RAM write
    wire   fin     = a_fin || (state == M_DONE) || (state == M_B1) || (state == M_ROM) ||
                     (state == M_SRAM && s_ack);
    wire [15:0] fin_d = (state == M_B1)   ? bram_q :
                        (state == M_SRAM) ? s_rd :
                        (state == M_ROM)  ? romd :
                        acc ? (a_hit ? wc_q[15:0] : 16'h0000) : rdata;
    // The DMA side's completion and data leave out the cache hit: rws is
    // never set for a DMA access (own), so a_hit is 0 there. Spelled out so
    // synthesis keeps the cache lookup out of x_ack and x_rdata (the 120 MHz
    // build, spec §17.20).
    wire   x_fin   = (acc && rerr) || a_nomem ||
                     (a_ok && is_rom && rwe) ||
                     ((MEM_KB != 0) && a_main && rwe) ||
                     (state == M_DONE) || (state == M_B1) || (state == M_ROM) ||
                     (state == M_SRAM && s_ack);
    wire [15:0] x_d = (state == M_B1)   ? bram_q :
                      (state == M_SRAM) ? s_rd :
                      (state == M_ROM)  ? romd :
                      acc ? 16'h0000 : rdata;
    wire   tlto    = a_nomem || ((state == M_DONE) && dnomem);
    assign m_ack   = fin && !own;
    assign x_ack   = x_fin && own;
    assign x_rdata = x_d;
    assign x_tlto  = tlto;
    assign m_err   = rerr;
    assign m_tlto  = tlto;
    assign tl_timeout = m_ack && tlto;

    always @(*) m_rdata = fin_d;

    always @(posedge clk) begin
        if (rst) begin
            state  <= M_IDLE;
            own    <= 1'b0;
            ra     <= 20'd0;
            rwe    <= 1'b0;
            rwd    <= 16'h0000;
            rdata  <= 16'h0000;
            rerr   <= 1'b0;
            dnomem <= 1'b0;
            locked <= 1'b0;
            rws    <= 1'b0;
            rovl   <= 1'b0;
            rhi    <= 1'b0;
            wv     <= {WSC_N{1'b0}};
        end else begin
            if (wc_we) wv[wi] <= 1'b1;
            case (state)
                M_IDLE: if (take_x || m_req) begin
                    own    <= take_x;
                    ra     <= sel_a;
                    rwe    <= sel_we;
                    rwd    <= take_x ? x_wdata : m_wdata;
                    rerr   <= !take_x && perr;
                    dnomem <= 1'b0;
                    rws    <= !take_x && m_ws;
                    rovl   <= !take_x && ovl && (sel_a[20:14] == 7'h03) && (sel_a[13:12] != 2'b00)
                              && (sel_a[13:11] != 3'b111);    // >D000->F7FF
                    rhi    <= take_x && (x_pa[23:21] != 3'd0);
                    if (!take_x) locked <= m_lock;
                    state  <= M_ACC;
                end
                M_ACC:
                    if (a_fin)
                        state <= M_IDLE;
                    else if (a_main)                    // not a hit, not a block RAM write
                        state <= (MEM_KB != 0) ? M_B1 : M_SRAM;
                    else if (is_rom)
                        state <= M_ROM;                 // rom_q follows ra
                    else
                        state <= M_DEV;                 // is_dev: d_req is up
                M_SRAM: if (s_ack) state <= M_IDLE;     // acknowledged with s_rd
                M_B1:   state <= M_IDLE;                // block RAM read: acknowledged with bram_q
                M_ROM:  state <= M_IDLE;                // acknowledged with rom_q
                M_DEV: if (d_ack) begin
                    rdata  <= d_nodev ? 16'h0000 : d_rdata;
                    dnomem <= d_nodev;
                    state  <= M_DONE;
                end
                M_DONE:  state <= M_IDLE;
                default: state <= M_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
