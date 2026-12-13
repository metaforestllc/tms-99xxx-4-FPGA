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
//             character with a valid stop bit is delivered as a one-cycle
//             rx_valid pulse with rx_byte. A bad stop bit drops the
//             character (rx_ferr pulses).

module con_uart #(
    parameter integer CLKS_PER_BIT = 868        // 100 MHz / 115200
) (
    input  wire       clk,
    input  wire       rst,
    // byte side
    input  wire       tx_valid,
    input  wire [7:0] tx_byte,
    output wire       tx_ready,
    output reg        rx_valid,
    output reg  [7:0] rx_byte,
    output reg        rx_ferr,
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

    always @(posedge clk) begin
        rx_valid <= 1'b0;
        rx_ferr  <= 1'b0;
        if (rst) begin
            sync    <= 3'b111;
            rbits   <= 4'd0;
            rcnt    <= 32'd0;
            rsh     <= 8'h00;
            rx_byte <= 8'h00;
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
                        rx_valid <= 1'b1;
                        rx_byte  <= rsh;
                    end else
                        rx_ferr <= 1'b1;
                end
            end else
                rcnt <= rcnt + 32'd1;
        end
    end

endmodule

`default_nettype wire
