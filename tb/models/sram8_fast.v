`timescale 1ns / 1ps
`default_nettype none
// sram8_fast.v - 512K x 8 SRAM for the Verilator build of tb_core: no
// timing, no tri-state (Verilator is two-state). Read data follows the
// address at once; a byte is stored when WE has risen with CE low, sampled
// on the next clock (sram16 holds address and data for a cycle after WE
// rises). Timing is checked only in the Icarus build (sram8.v).

module sram8_fast (
    input  wire        clk,
    input  wire [18:0] a,
    input  wire [7:0]  d_i,         // from the controller
    output wire [7:0]  d_o,
    input  wire        ce_n,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire        oe_n,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire        we_n
);
    reg [7:0] mem [0:524287];
    integer   violations = 0;       // same name as sram8; always 0 here
    reg       we_q = 1'b1;

    assign d_o = mem[a];

    always @(posedge clk) begin
        we_q <= we_n;
        if (!we_q && we_n && !ce_n) mem[a] <= d_i;
    end
endmodule

`default_nettype wire
