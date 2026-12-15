`timescale 1ns / 1ps
`default_nettype none
// rtclock.v - 990 real-time (line) clock divided from the core clock
// (docs/rtl1-core-spec.md §11.1; decision 41).
//
// A free-running divider ticks every DIV core clocks. While enabled by CKON
// a tick latches a request on its interrupt level (level, from the active
// device map in crusys; §10.4); the request is cleared when the
// core takes that level (irq_ack), by CKOF, and by RSET. CKOF and RSET also
// disable the clock; reset leaves it disabled. A tick while a request is
// already pending is lost (one request per tick at most, as sim990).
// DIV = core clock / 120 for 120 Hz on hardware; small in simulation.

module rtclock #(
    parameter integer DIV   = 2000
) (
    input  wire        clk,
    input  wire        rst,
    input  wire [3:0]  level,       // its interrupt level (5 in the 990 personalities)
    input  wire        ckon,        // crusys xi_ckon
    input  wire        ckof,        // crusys xi_ckof
    input  wire        rset,        // crusys xi_rset
    input  wire        irq_ack,
    input  wire [3:0]  irq_ack_lvl,
    output reg         req,
    output reg         enabled
);

    reg [31:0] cnt;
    wire       tick = (cnt == DIV - 1);

    always @(posedge clk) begin
        if (rst) begin
            cnt     <= 32'd0;
            req     <= 1'b0;
            enabled <= 1'b0;
        end else begin
            cnt <= tick ? 32'd0 : cnt + 32'd1;
            if (ckof || rset) begin
                enabled <= 1'b0;
                req     <= 1'b0;
            end else begin
                if (ckon) enabled <= 1'b1;
                if (irq_ack && irq_ack_lvl == level)
                    req <= 1'b0;
                else if (tick && enabled)
                    req <= 1'b1;
            end
        end
    end

endmodule

`default_nettype wire
