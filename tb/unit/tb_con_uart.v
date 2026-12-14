`timescale 1ns / 1ps
`default_nettype none
// tb_con_uart.v - self-checking unit test for con_uart.
// Loopback (txd to rxd) at CLKS_PER_BIT = 16 with a 16-character receive
// FIFO (RX_FIFO_AW = 4) and a sink that behaves like the 9902: rx_ready
// drops in the cycle after rx_valid and stays low for a random time.
//   1. 2000 random bytes sent with random gaps arrive in order, with no
//      framing errors, no overflow, and never an offer while the sink is
//      busy or two offers in a row.
//   2. With the sink held off, 20 characters: the first 16 are kept, 4 are
//      dropped with rx_ovf; released, the 16 arrive in order.
//   3. A backlog of 8, then 300 characters back to back with the sink busy
//      a fixed 155 clocks (just faster than the line's 160): arrivals and
//      departures fall in the same clock now and then; all arrive in order
//      with no overflow.
//   4. A character with a bad stop bit, driven by hand, gives rx_ferr and
//      nothing received; the next good one still arrives.
// Prints PASS or FAIL.

module tb_con_uart;

    localparam integer CPB = 16;
    localparam integer AW  = 4;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    reg        tx_valid = 0;
    reg  [7:0] tx_byte = 0;
    wire       tx_ready, rx_valid, rx_ferr, rx_ovf, txd;
    wire [7:0] rx_byte;
    reg        drive = 0, dval = 1;
    wire       rxd = drive ? dval : txd;
    reg        sink_ready = 1;          // like the 9902's rx_ready
    reg        hold = 0;                // test: keep the sink busy
    integer    busy = 0;
    integer    busy_fixed = -1;         // >= 0: the sink is busy this long

    con_uart #(.CLKS_PER_BIT(CPB), .RX_FIFO_AW(AW)) dut (
        .clk(clk), .rst(rst), .tx_valid(tx_valid), .tx_byte(tx_byte), .tx_ready(tx_ready),
        .rx_valid(rx_valid), .rx_byte(rx_byte), .rx_ready(sink_ready && !hold),
        .rx_ferr(rx_ferr), .rx_ovf(rx_ovf), .txd(txd), .rxd(rxd));

    integer errors = 0, checks = 0, sent = 0, got = 0, ferrs = 0, ovfs = 0, i, gap;
    reg [7:0] q [0:4095];
    reg       last_valid = 0, last_ready = 1;

    always @(posedge clk) begin
        if (rx_valid) begin
            checks = checks + 1;
            if (rx_byte !== q[got]) begin
                errors = errors + 1;
                if (errors < 10) $display("byte %0d: got %h, expected %h", got, rx_byte, q[got]);
            end
            if (!last_ready || last_valid) begin
                errors = errors + 1;
                if (errors < 10) $display("byte %0d offered while the sink was busy", got);
            end
            got = got + 1;
        end
        if (rx_ferr) ferrs = ferrs + 1;
        if (rx_ovf)  ovfs = ovfs + 1;
        last_valid = rx_valid;
        last_ready = sink_ready && !hold;
        // the sink: busy for a random time after each character
        if (rx_valid) begin
            sink_ready <= 1'b0;
            busy = (busy_fixed >= 0) ? busy_fixed : ($random & 127);
        end else if (!sink_ready) begin
            if (busy == 0) sink_ready <= 1'b1;
            else busy = busy - 1;
        end
    end

    task send_bits;                     // drive one character on rxd by hand
        input [7:0] b;
        input       stop;
        integer k;
        begin
            drive = 1;
            dval = 0; repeat (CPB) @(posedge clk);
            for (k = 0; k < 8; k = k + 1) begin
                dval = b[k]; repeat (CPB) @(posedge clk);
            end
            dval = stop; repeat (CPB) @(posedge clk);
            dval = 1; repeat (3 * CPB) @(posedge clk);
            drive = 0;
        end
    endtask

    task send;                          // one byte through the transmitter
        input [7:0] b;
        begin
            @(negedge clk);
            while (!tx_ready) @(negedge clk);
            tx_byte  = b;
            tx_valid = 1;
            @(negedge clk);
            tx_valid = 0;
        end
    endtask

    initial begin
        repeat (4) @(posedge clk);
        rst = 0;
        // 1. loopback through the FIFO to a slow sink
        for (i = 0; i < 2000; i = i + 1) begin
            q[sent] = $random;
            send(q[sent]);
            sent = sent + 1;
            gap = $random & 63;
            if (gap > 40) repeat (gap * 3) @(negedge clk);
        end
        repeat (40 * CPB) @(posedge clk);
        checks = checks + 1;
        if (got != sent || ferrs != 0 || ovfs != 0) begin
            errors = errors + 1;
            $display("loopback: sent %0d, received %0d, framing errors %0d, overflows %0d",
                     sent, got, ferrs, ovfs);
        end
        // 2. overflow: 20 characters into a 16-character FIFO
        hold = 1;
        for (i = 0; i < 20; i = i + 1) begin
            if (i < (1 << AW)) q[sent + i] = 8'h40 + i;
            send(8'h40 + i);
        end
        repeat (20 * CPB) @(posedge clk);
        checks = checks + 1;
        if (got != sent || ovfs != 4) begin
            errors = errors + 1;
            $display("held off: received %0d (expected %0d), overflows %0d (expected 4)", got, sent, ovfs);
        end
        sent = sent + (1 << AW);
        hold = 0;
        repeat (200 * (1 << AW)) @(posedge clk);
        checks = checks + 1;
        if (got != sent) begin
            errors = errors + 1;
            $display("released: received %0d, expected %0d", got, sent);
        end
        // 3. a backlog, then back to back with a sink just faster than the line
        busy_fixed = 155;
        hold = 1;
        for (i = 0; i < 308; i = i + 1) begin
            q[sent] = $random;
            send(q[sent]);
            sent = sent + 1;
            if (i == 7) hold = 0;
        end
        repeat (200 * (1 << AW)) @(posedge clk);
        busy_fixed = -1;
        checks = checks + 1;
        if (got != sent || ovfs != 4) begin
            errors = errors + 1;
            $display("backlog: received %0d (expected %0d), overflows %0d (expected the 4 before)",
                     got, sent, ovfs);
        end
        // 4. bad stop bit: no character, one framing error
        send_bits(8'hA5, 1'b0);
        checks = checks + 1;
        if (got != sent || ferrs != 1) begin
            errors = errors + 1;
            $display("bad stop bit: received %0d (expected %0d), framing errors %0d", got, sent, ferrs);
        end
        q[sent] = 8'h3C; sent = sent + 1;
        send_bits(8'h3C, 1'b1);
        repeat (300) @(posedge clk);
        checks = checks + 1;
        if (got != sent) begin
            errors = errors + 1;
            $display("after the bad character: received %0d, expected %0d", got, sent);
        end
        $display("tb_con_uart: %0d checks, %0d errors", checks, errors);
        if (errors == 0) $display("PASS"); else $display("FAIL");
        $finish;
    end

endmodule

`default_nettype wire
