`timescale 1ns / 1ps
`default_nettype none
// memsys.v - physical memory system (docs/rtl1-core-spec.md §3, §9).
//
// Takes the core's memory request after the mapper (physical byte address pa,
// mapping error perr) and routes it by physical address:
//
//   >000000->07FFFF  SRAM, 512 KB, through sram16 (decision 50)
//   >1FF800->1FFBFF  TPCS device window (disk controller): d_* port
//   >1FFC00->1FFFFF  boot ROM, 512 words, read only; writes are dropped
//   anything else    no memory: completes with m_tlto (the core abandons
//                    the instruction, as for a mapping error), and
//                    tl_timeout pulses (error register bit 15, TILINE
//                    timeout). V6 sizes memory this way (mmu_990.s
//                    clearimg); sim990 does the same.
//
// A mapping error (perr) completes at once with m_err and no access.
// m_err and m_tlto are valid with m_ack.
// Handshake as spec §4.1: m_req held until m_ack, a one-cycle pulse, and
// dropped in the cycle after. The same holds on the d_* port.

module memsys #(
    parameter integer SRAM_WAIT    = 2,
    parameter         BOOTROM_FILE = ""
) (
    input  wire        clk,
    input  wire        rst,
    // from the core, through the mapper
    input  wire        m_req,
    input  wire        m_we,
    input  wire [15:0] m_wdata,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [20:0] pa,              // byte address; bit 0 unused (word accesses)
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire        perr,
    output reg  [15:0] m_rdata,
    output wire        m_ack,
    output reg         m_err,
    output reg         m_tlto,
    output reg         tl_timeout,
    // TPCS device window, word address within >1FF800->1FFBFF
    output wire        d_req,
    output wire        d_we,
    output wire [8:0]  d_wa,
    output wire [15:0] d_wdata,
    input  wire [15:0] d_rdata,
    input  wire        d_ack,
    // SRAM pins (sram16)
    output wire [18:0] sram_a,
    output wire [7:0]  sram_d_o,
    input  wire [7:0]  sram_d_i,
    output wire        sram_d_oe,
    output wire        sram_ce_n,
    output wire        sram_oe_n,
    output wire        sram_we_n
);

    localparam [2:0] M_IDLE = 3'd0, M_SRAM = 3'd1, M_ROM = 3'd2, M_DEV = 3'd3,
                     M_DONE = 3'd4;

    reg [2:0] state;

    wire is_sram = (pa[20:19] == 2'b00);
    wire is_rom  = (pa[20:10] == 11'h7FF);
    wire is_dev  = (pa[20:10] == 11'h7FE);

    // ---------------- boot ROM (block RAM, registered read) ----------------
    reg [15:0] rom [0:511];
    reg [15:0] rom_q;
    always @(posedge clk) rom_q <= rom[pa[9:1]];

    integer i;
    initial begin
        for (i = 0; i < 512; i = i + 1) rom[i] = 16'h0000;
        if (BOOTROM_FILE != "") $readmemh(BOOTROM_FILE, rom);
    end

    // ---------------- SRAM ----------------
    wire [15:0] s_rd;
    wire        s_ack;
    sram16 #(.WAIT(SRAM_WAIT)) u_sram (
        .clk(clk), .rst(rst),
        .req(state == M_SRAM), .we(m_we), .be(2'b11), .wa(pa[18:1]), .wd(m_wdata),
        .rd(s_rd), .ack(s_ack),
        .sa(sram_a), .sd_o(sram_d_o), .sd_i(sram_d_i), .sd_oe(sram_d_oe),
        .ce_n(sram_ce_n), .oe_n(sram_oe_n), .we_n(sram_we_n));

    // ---------------- device window ----------------
    assign d_req   = (state == M_DEV);
    assign d_we    = m_we;
    assign d_wa    = pa[9:1];
    assign d_wdata = m_wdata;

    assign m_ack = (state == M_DONE);

    always @(posedge clk) begin
        tl_timeout <= 1'b0;
        if (rst) begin
            state   <= M_IDLE;
            m_rdata <= 16'h0000;
            m_err   <= 1'b0;
            m_tlto  <= 1'b0;
        end else begin
            case (state)
                M_IDLE: if (m_req) begin
                    m_err   <= 1'b0;
                    m_tlto  <= 1'b0;
                    m_rdata <= 16'h0000;
                    if (perr) begin
                        m_err <= 1'b1;
                        state <= M_DONE;
                    end else if (is_sram)
                        state <= M_SRAM;
                    else if (is_rom)
                        state <= m_we ? M_DONE : M_ROM;     // ROM writes dropped
                    else if (is_dev)
                        state <= M_DEV;
                    else begin
                        tl_timeout <= 1'b1;                 // no memory here
                        m_tlto     <= 1'b1;
                        state      <= M_DONE;
                    end
                end
                M_SRAM: if (s_ack) begin
                    m_rdata <= s_rd;
                    state   <= M_DONE;
                end
                M_ROM: begin
                    m_rdata <= rom_q;
                    state   <= M_DONE;
                end
                M_DEV: if (d_ack) begin
                    m_rdata <= d_rdata;
                    state   <= M_DONE;
                end
                M_DONE:  state <= M_IDLE;
                default: state <= M_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
