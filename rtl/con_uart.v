`timescale 1ns / 1ps
`default_nettype none
// con_uart.v - console bridge: the TMS9902 model's byte interface to the
// Cmod A7's USB-UART pins (decision 50; docs/rtl1-core-spec.md §10.5).
//
// Fixed format 8N1, LSB first, CLKS_PER_BIT core clocks per bit (core clock
// / baud rate). No flow control (the USB-UART has no RTS/CTS).
//   transmit: tx_valid/tx_byte accepted while tx_ready is high (idle); the
//             byte then goes out on txd, and tx_ready stays low until its
//             stop bit is done.
//   receive:  rxd is synchronised; a start bit is checked at mid-bit, the
//             eight data bits and the stop bit are sampled at mid-bit; a
//             character with a valid stop bit goes into the receive FIFO.
//             A bad stop bit drops the character (rx_ferr pulses).
//   FIFO:     2**RX_FIFO_AW characters (decision 54: console input is
//             buffered). The head is offered to the 9902 as a one-cycle
//             rx_valid pulse with rx_byte when rx_ready is high (the 9902's
//             RBRL is clear and its last character was read). A character
//             arriving at a full FIFO is dropped (rx_ovf pulses).
//             256 matches V6's TTYHOG, the most its input queue holds.

module con_uart #(
    parameter integer CLKS_PER_BIT = 868,       // 100 MHz / 115200
    parameter integer RX_FIFO_AW   = 8          // FIFO of 2**RX_FIFO_AW characters
) (
    input  wire       clk,
    input  wire       rst,
    // byte side
    input  wire       tx_valid,
    input  wire [7:0] tx_byte,
    output wire       tx_ready,
    output reg        rx_valid,
    output reg  [7:0] rx_byte,
    input  wire       rx_ready,
    output reg        rx_ferr,
    output reg        rx_ovf,
    // pins
    output reg        txd,
    input  wire       rxd
);

    // ---------------- transmit ----------------
    reg [8:0]  tsh;                     // {data, start}, shifted out LSB first
    reg [3:0]  tbits;                   // bits left including stop
    reg [31:0] tcnt;
    assign tx_ready = (tbits == 4'd0);

    always @(posedge clk) begin
        if (rst) begin
            txd   <= 1'b1;
            tsh   <= 9'h1FF;
            tbits <= 4'd0;
            tcnt  <= 32'd0;
        end else if (tbits == 4'd0) begin
            if (tx_valid) begin
                txd   <= 1'b0;          // start bit
                tsh   <= {1'b1, tx_byte};
                tbits <= 4'd10;
                tcnt  <= 32'd0;
            end
        end else if (tcnt == CLKS_PER_BIT - 1) begin
            tcnt  <= 32'd0;
            tbits <= tbits - 4'd1;
            txd   <= (tbits == 4'd1) ? 1'b1 : tsh[0];
            tsh   <= {1'b1, tsh[8:1]};
        end else
            tcnt <= tcnt + 32'd1;
    end

    // ---------------- receive ----------------
    reg [2:0]  sync;
    wire       rx = sync[2];
    reg [3:0]  rbits;                   // 0 idle, 1 start .. 9 data, 10 stop
    reg [31:0] rcnt;
    reg [7:0]  rsh;
    reg        u_valid;                 // a character received (one cycle)
    reg [7:0]  u_byte;

    always @(posedge clk) begin
        u_valid <= 1'b0;
        rx_ferr <= 1'b0;
        if (rst) begin
            sync    <= 3'b111;
            rbits   <= 4'd0;
            rcnt    <= 32'd0;
            rsh     <= 8'h00;
            u_byte  <= 8'h00;
        end else begin
            sync <= {sync[1:0], rxd};
            if (rbits == 4'd0) begin
                if (!rx) begin                      // start bit edge
                    rbits <= 4'd1;
                    rcnt  <= 32'd0;
                end
            end else if (rcnt == ((rbits == 4'd1) ? (CLKS_PER_BIT / 2) - 1 : CLKS_PER_BIT - 1)) begin
                rcnt <= 32'd0;
                if (rbits == 4'd1) begin
                    rbits <= rx ? 4'd0 : 4'd2;      // false start: back to idle
                end else if (rbits <= 4'd9) begin
                    rsh   <= {rx, rsh[7:1]};
                    rbits <= rbits + 4'd1;
                end else begin                      // stop bit
                    rbits <= 4'd0;
                    if (rx) begin
                        u_valid <= 1'b1;
                        u_byte  <= rsh;
                    end else
                        rx_ferr <= 1'b1;
                end
            end else
                rcnt <= rcnt + 32'd1;
        end
    end

    // ---------------- receive FIFO ----------------
    localparam integer DEPTH = 1 << RX_FIFO_AW;
    localparam [31:0]    D32 = DEPTH;
    localparam [RX_FIFO_AW:0] FULLC = D32[RX_FIFO_AW:0];
    reg [7:0]            fmem [0:DEPTH-1];
    reg [RX_FIFO_AW-1:0] fwp, frp;
    reg [RX_FIFO_AW:0]   fcnt;
    wire                 full = (fcnt == FULLC);
    wire                 push = u_valid && !full;
    // one offer at a time: rx_ready may still read high in the cycle after
    // rx_valid, before the 9902 has set RBRL
    wire                 pop  = !rx_valid && rx_ready && (fcnt != 0);

    always @(posedge clk) begin
        rx_valid <= 1'b0;
        rx_ovf   <= 1'b0;
        if (rst) begin
            fwp     <= 0;
            frp     <= 0;
            fcnt    <= 0;
            rx_byte <= 8'h00;
        end else begin
            if (push) begin
                fmem[fwp] <= u_byte;
                fwp       <= fwp + 1'b1;
            end
            if (u_valid && full) rx_ovf <= 1'b1;
            if (pop) begin
                rx_valid <= 1'b1;
                rx_byte  <= fmem[frp];
                frp      <= frp + 1'b1;
            end
            if (push && !pop)      fcnt <= fcnt + 1'b1;
            else if (pop && !push) fcnt <= fcnt - 1'b1;
        end
    end

endmodule

`default_nettype wire
