`timescale 1ns / 1ps
`default_nettype none
// intctl.v - interrupt controller (docs/rtl1-core-spec.md §4.3, §6.4;
// decision 40).
//
// RTL 1 form: 15 level-sensitive request lines for levels 1-15 and an NMI
// input. Each device holds its request until it is serviced; a device whose
// request is an event (the real-time clock) latches it itself and clears it
// on irq_ack at its level, which intctl passes through unchanged.
// Level 2 errors come to the core from crusys (err_irq), not through here.
//
// To the core (combinational, so a request a device drops is gone at once):
//   irq_pend  any of levels 1-15 requesting
//   irq_lvl   the highest-priority (lowest-numbered) requesting level; the
//             core compares it with the mask
//   nmi_pend  NMI latched on a rising edge of nmi_in, cleared by nmi_ack
//
// Not in RTL 1 (decision 40): the 99000 INTREQ/IC0-IC3 pass-through for
// external devices and any vector remapping.

module intctl (
    input  wire        clk,
    input  wire        rst,
    input  wire [15:1] req,         // level n requests while req[n] is high
    input  wire        nmi_in,      // NMI, edge-triggered
    input  wire        nmi_ack,
    output reg  [3:0]  irq_lvl,
    output wire        irq_pend,
    output reg         nmi_pend
);

    assign irq_pend = |req;

    integer n;
    always @(*) begin
        irq_lvl = 4'd0;
        for (n = 15; n >= 1; n = n - 1)
            if (req[n]) irq_lvl = n[3:0];
    end

    reg nmi_d;
    always @(posedge clk) begin
        if (rst) begin
            nmi_d    <= 1'b0;
            nmi_pend <= 1'b0;
        end else begin
            nmi_d <= nmi_in;
            if (nmi_in && !nmi_d)
                nmi_pend <= 1'b1;
            else if (nmi_ack)
                nmi_pend <= 1'b0;
        end
    end

endmodule

`default_nettype wire
