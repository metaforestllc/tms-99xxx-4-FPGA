`timescale 1ns / 1ps
`default_nettype none
// sram8.v - behavioural 512K x 8 asynchronous SRAM (Cmod A7 on-board SRAM)
// with timing checks. Simulation only.
//
// Read: dq is driven T_AA after the address, CE or OE last changed, while
// CE and OE are low and WE is high. Write: the byte on dq is stored when WE
// rises (or CE rises) after a WE-low pulse with CE low.
// Checks (each reported once per kind, counted in `violations`):
//   - address changes while WE is low (CE low)
//   - WE pulse shorter than T_WP
//   - data not stable (X/Z) at the end of a write
//   - data bus driven from outside while the SRAM drives it (bus_ext high
//     while CE and OE are low and WE is high)

module sram8 #(
    parameter real T_AA = 8.0,      // read access time, ns (unverified; spec §9)
    parameter real T_WP = 6.0       // minimum write pulse width, ns
) (
    input  wire [18:0] a,
    inout  wire [7:0]  dq,
    input  wire        ce_n,
    input  wire        oe_n,
    input  wire        we_n,
    input  wire        bus_ext     // the controller is driving dq
);

    reg [7:0] mem [0:524287];
    integer   violations = 0;
    reg       warned_addr = 0, warned_wp = 0, warned_data = 0, warned_cont = 0;

    wire      reading = !ce_n && !oe_n && we_n;
    reg [7:0] rval;
    integer   seq = 0, tag = -1;

    // Output data is unknown from any change of address or control until
    // T_AA after the last change. Each change schedules its value with a
    // sequence tag; only the latest one counts as valid.
    always @(a or ce_n or oe_n or we_n) begin
        seq = seq + 1;
        rval <= #(T_AA) mem[a];
        tag  <= #(T_AA) seq;
    end
    assign dq = !reading ? 8'hzz : (tag == seq) ? rval : 8'hxx;

    realtime we_fall;
    always @(negedge we_n) we_fall = $realtime;

    always @(posedge we_n) begin
        if (!ce_n) begin
            if ($realtime - we_fall < T_WP) begin
                violations = violations + 1;
                if (!warned_wp) begin
                    $display("sram8: WE pulse %0.1f ns < %0.1f ns at %0t", $realtime - we_fall, T_WP, $time);
                    warned_wp = 1;
                end
            end
            if (^dq === 1'bx) begin
                violations = violations + 1;
                if (!warned_data) begin
                    $display("sram8: write data not stable (%b) at %0t", dq, $time);
                    warned_data = 1;
                end
            end
            mem[a] = dq;
        end
    end

    always @(a) begin
        if (!ce_n && !we_n) begin
            violations = violations + 1;
            if (!warned_addr) begin
                $display("sram8: address changed during a write pulse at %0t", $time);
                warned_addr = 1;
            end
        end
    end

    always @(*) begin
        if (reading && bus_ext) begin
            violations = violations + 1;
            if (!warned_cont) begin
                $display("sram8: bus contention (SRAM output enabled while driven) at %0t", $time);
                warned_cont = 1;
            end
        end
    end

    integer i;
    initial for (i = 0; i < 524288; i = i + 1) mem[i] = 8'h00;

endmodule

`default_nettype wire
