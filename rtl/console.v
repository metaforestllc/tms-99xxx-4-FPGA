`timescale 1ns / 1ps
`default_nettype none
// console.v - the console: the TMS9902 at CRU >1700 (990/10A) and the TTY/EIA
// interface at CRU >0000 (990/10, 990/12), one of them on the console bridge
// (docs/rtl1-core-spec.md §10.5, §10.6; compatibility-modes.md "Personality
// field"). The design is Claude's.
//
// eia_sel comes from the active device map (crusys): 0 the 9902, 1 the EIA.
// The other model is not decoded: its writes are dropped, its CRU bits read
// 0, irqroute gives its interrupt level 0, and it sees an idle serial side (no
// characters arrive, the transmitter is always ready), so it doesn't stall
// or raise a request when it is selected again. Both keep their state.

module console #(
    parameter integer TIM_UNIT = 6400,
    parameter integer RX_HOLD  = 1048576
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        rst_io,      // RSET (crusys xi_rset)
    input  wire        eia_sel,
    // CRU
    input  wire        wb_we,
    input  wire [14:0] wb_addr,
    input  wire        wb_d,
    input  wire [14:0] c_addr,
    input  wire        rd_stb,
    input  wire [4:0]  rd_cnt,
    output wire [15:0] x_rdata,
    output wire        tty_irq,     // the 9902's request (irqroute gives it level 0 unless selected)
    output wire        eia_irq,     // the EIA's request (likewise)
    // console bridge
    output wire        tx_valid,
    output wire [7:0]  tx_byte,
    input  wire        tx_ready,
    input  wire        rx_valid,
    input  wire [7:0]  rx_byte,
    output wire        rx_ready
);

    wire [15:0] t_rd, e_rd;
    wire        t_txv, e_txv, t_rxr, e_rxr;
    wire [7:0]  t_txb, e_txb;

    tms9902 #(.BASE(15'h0B80), .TIM_UNIT(TIM_UNIT), .RX_HOLD(RX_HOLD)) u_9902 (
        .clk(clk), .rst(rst), .rst_io(rst_io),
        .wb_we(wb_we && !eia_sel), .wb_addr(wb_addr), .wb_d(wb_d),
        .c_addr(c_addr), .rd_stb(rd_stb && !eia_sel), .rd_cnt(rd_cnt), .x_rdata(t_rd),
        .irq(tty_irq),
        .tx_valid(t_txv), .tx_byte(t_txb), .tx_ready(tx_ready || eia_sel),
        .rx_valid(rx_valid && !eia_sel), .rx_byte(rx_byte), .rx_ready(t_rxr));

    eia #(.BASE(15'h0000), .RX_HOLD(RX_HOLD)) u_eia (
        .clk(clk), .rst(rst), .rst_io(rst_io),
        .wb_we(wb_we && eia_sel), .wb_addr(wb_addr), .wb_d(wb_d),
        .c_addr(c_addr), .rd_stb(rd_stb && eia_sel), .rd_cnt(rd_cnt), .x_rdata(e_rd),
        .irq(eia_irq),
        .tx_valid(e_txv), .tx_byte(e_txb), .tx_ready(tx_ready || !eia_sel),
        .rx_valid(rx_valid && eia_sel), .rx_byte(rx_byte), .rx_ready(e_rxr));

    assign x_rdata  = eia_sel ? e_rd  : t_rd;
    assign tx_valid = eia_sel ? e_txv : t_txv;
    assign tx_byte  = eia_sel ? e_txb : t_txb;
    assign rx_ready = eia_sel ? e_rxr : t_rxr;

endmodule

`default_nettype wire
