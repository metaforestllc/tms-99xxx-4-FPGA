`timescale 1ns / 1ps
`default_nettype none
// sram16.v - 16-bit word memory over the Cmod A7's 512K x 8 asynchronous SRAM
// (decision 50; docs/rtl1-core-spec.md §9).
//
// Request side: req is held until ack, a one-cycle pulse; the requester must
// drop req in the cycle after ack (true for a registered request). Read data
// is valid while ack is high.
//
// Byte order (990, big-endian): word wa is SRAM bytes {wa,0} = left byte
// (data bits 15:8) and {wa,1} = right byte (bits 7:0). Reads always fetch
// both bytes; writes store the bytes whose be bit is set (be[1] left,
// be[0] right).
//
// SRAM cycles, all outputs registered:
//   read byte:  address with CE and OE low, data sampled WAIT clocks later.
//   write byte: address with OE high (one cycle, so the SRAM releases the
//               data bus before we drive it); then data driven and WE low
//               for WAIT clocks; then WE high with address and data held
//               for one more clock.
// WAIT >= 1. Choose WAIT * clock period >= the SRAM's read access time and
// write pulse width, plus board and I/O delays.
// The data pins are an _o/_i/_oe triple, resolved in the board wrapper.

module sram16 #(
    parameter integer WAIT = 2
) (
    input  wire        clk,
    input  wire        rst,
    // word interface
    input  wire        req,
    input  wire        we,
    input  wire [1:0]  be,
    input  wire [17:0] wa,
    input  wire [15:0] wd,
    output reg  [15:0] rd,
    output wire        ack,
    // SRAM pins
    output reg  [18:0] sa,
    output reg  [7:0]  sd_o,
    input  wire [7:0]  sd_i,
    output reg         sd_oe,
    output reg         ce_n,
    output reg         oe_n,
    output reg         we_n
);

    localparam [2:0] S_IDLE = 3'd0, S_R0 = 3'd1, S_R1 = 3'd2, S_W0 = 3'd3,
                     S_W1 = 3'd4,   S_W2 = 3'd5, S_W3 = 3'd6, S_ACK = 3'd7;

    reg [2:0]  state;
    reg        bsel;            // 0 = left byte (even address), 1 = right byte
    reg [17:0] a;
    reg [15:0] d;
    reg [1:0]  ben;
    reg [7:0]  cnt;

    assign ack = (state == S_ACK);

    always @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            bsel  <= 1'b0;
            a     <= 18'd0;
            d     <= 16'h0000;
            ben   <= 2'b00;
            cnt   <= 8'd0;
            rd    <= 16'h0000;
            sa    <= 19'd0;
            sd_o  <= 8'h00;
            sd_oe <= 1'b0;
            ce_n  <= 1'b1;
            oe_n  <= 1'b1;
            we_n  <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    ce_n  <= 1'b1;
                    oe_n  <= 1'b1;
                    we_n  <= 1'b1;
                    sd_oe <= 1'b0;
                    if (req) begin
                        a     <= wa;
                        d     <= wd;
                        ben   <= be;
                        bsel  <= 1'b0;
                        state <= we ? S_W0 : S_R0;
                    end
                end

                // ---- read ----
                S_R0: begin
                    sa    <= {a, bsel};
                    ce_n  <= 1'b0;
                    oe_n  <= 1'b0;
                    cnt   <= WAIT[7:0];
                    state <= S_R1;
                end
                S_R1: begin
                    if (cnt == 8'd1) begin
                        if (bsel) begin
                            rd[7:0] <= sd_i;
                            oe_n    <= 1'b1;
                            ce_n    <= 1'b1;
                            state   <= S_ACK;
                        end else begin
                            rd[15:8] <= sd_i;
                            bsel     <= 1'b1;
                            state    <= S_R0;
                        end
                    end else
                        cnt <= cnt - 8'd1;
                end

                // ---- write ----
                S_W0: begin
                    if (bsel ? ben[0] : ben[1]) begin
                        sa    <= {a, bsel};
                        ce_n  <= 1'b0;
                        oe_n  <= 1'b1;
                        we_n  <= 1'b1;
                        state <= S_W1;
                    end else if (bsel)
                        state <= S_ACK;
                    else
                        bsel  <= 1'b1;
                end
                S_W1: begin
                    sd_o  <= bsel ? d[7:0] : d[15:8];
                    sd_oe <= 1'b1;
                    we_n  <= 1'b0;
                    cnt   <= WAIT[7:0];
                    state <= S_W2;
                end
                S_W2: begin
                    if (cnt == 8'd1) begin
                        we_n  <= 1'b1;
                        state <= S_W3;
                    end else
                        cnt <= cnt - 8'd1;
                end
                S_W3: begin                         // hold address and data
                    sd_oe <= 1'b0;
                    if (bsel) begin
                        ce_n  <= 1'b1;
                        state <= S_ACK;
                    end else begin
                        bsel  <= 1'b1;
                        state <= S_W0;
                    end
                end

                S_ACK: state <= S_IDLE;
                default: state <= S_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
