`timescale 1ns / 1ps
`default_nettype none
// irqroute.v - interrupt levels of the internal devices by the active device
// map (docs/rtl1-core-spec.md §10.4; decision 63), and the highest-priority
// request among them and intctl's. The design is Claude's.
//
// Devices: 0 the real-time clock, 1 the 9902, 2 the TTY/EIA interface, 3 the
// disk. The console level goes to the 9902 or the EIA by eia_sel; the other
// one gets level 0, which disconnects a device.
//
// The levels change only at a restart, so they are registered, together with
// each pair's priority order (lower level first; on equal levels the lower
// device number). The request path then has no compare and no 15-level
// priority encoder: a device wins if it requests and every other requesting
// device is behind it, and the winner's registered level is selected (the
// 120 MHz build, spec §17.19). The levels follow a change one clock later,
// long before the trap that follows a restart can take an interrupt.
//
// The requests are registered too (the 120 MHz build, spec §17.20), so a
// request reaches the core a clock after the device raises or drops it.
// That is safe because software can only drop a request in ways that give
// the register time to follow before the core's next instruction boundary:
//   - CRU writes (9902, EIA, CKOF, RSET): crusys acknowledges two clocks
//     after the last bit's strobe;
//   - memory writes to the disk's registers: the disk updates them with
//     d_ack, and memsys spends a clock in M_DONE before the core's ack;
//   - the core taking the clock's level: the trap's new mask blocks it.
// intctl's own lines (the testbench device) are not registered.
//
// intctl's own level and pending flag (its req lines: the testbench's test
// device; constant 0 in tms99k_top, where its encoder folds away) are merged
// with the devices' winner; the lower level wins.

module irqroute (
    input  wire        clk,
    input  wire        rst,
    input  wire        eia_sel,
    input  wire        clk_req,     // real-time clock
    input  wire [3:0]  clk_lvl,
    input  wire        tty_req,     // 9902
    input  wire        eia_req,     // TTY/EIA interface
    input  wire [3:0]  con_lvl,
    input  wire        dsk_req,     // disk controller
    input  wire [3:0]  dsk_lvl,
    input  wire [3:0]  ic_lvl,      // intctl
    input  wire        ic_pend,
    output wire [3:0]  irq_lvl,     // to the core
    output wire        irq_pend
);

    reg [15:0] lv;                  // device i's level: lv[4i+3:4i]
    reg [3:0]  en;
    reg [15:0] ahead;               // ahead[4i+j]: device i before device j

    // the next levels
    wire [3:0] nl [0:3];
    assign nl[0] = clk_lvl;
    assign nl[1] = eia_sel ? 4'd0 : con_lvl;
    assign nl[2] = eia_sel ? con_lvl : 4'd0;
    assign nl[3] = dsk_lvl;

    integer i, j;
    always @(posedge clk) begin
        if (rst) begin
            lv    <= 16'd0;
            ahead <= 16'd0;
            en    <= 4'd0;
        end else begin
            for (i = 0; i < 4; i = i + 1) begin
                lv[4*i +: 4] <= nl[i];
                en[i] <= (nl[i] != 4'd0);
                for (j = 0; j < 4; j = j + 1)
                    ahead[4*i + j] <= (nl[i] < nl[j]) || (nl[i] == nl[j] && i < j);
            end
        end
    end

    reg [3:0] rq;
    always @(posedge clk) begin
        if (rst) rq <= 4'd0;
        else     rq <= {dsk_req, eia_req, tty_req, clk_req};
    end

    wire [3:0] r = rq & en;

    reg [3:0] win;
    reg [3:0] dlvl;
    always @(*) begin
        dlvl = 4'd0;
        for (i = 0; i < 4; i = i + 1) begin
            win[i] = r[i];
            for (j = 0; j < 4; j = j + 1)
                if (j != i) win[i] = win[i] && (!r[j] || ahead[4*i + j]);
            if (win[i]) dlvl = dlvl | lv[4*i +: 4];
        end
    end

    wire dpend = |r;
    assign irq_pend = dpend || ic_pend;
    assign irq_lvl  = (dpend && (!ic_pend || dlvl <= ic_lvl)) ? dlvl : ic_lvl;

endmodule

`default_nettype wire
