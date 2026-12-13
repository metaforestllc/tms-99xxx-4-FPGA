`timescale 1ns / 1ps
`default_nettype none
// tb_con_uart.v - self-checking unit test for con_uart.
// Loopback (txd to rxd) at CLKS_PER_BIT = 16: 2000 random bytes sent with
// random gaps must arrive in order with no framing errors. Then a character
// with a bad stop bit, driven by hand, must give rx_ferr and no rx_valid,
// and the next good one must still arrive. Prints PASS or FAIL.

module tb_con_uart;

    localparam integer CPB = 16;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    reg        tx_valid = 0;
    reg  [7:0] tx_byte = 0;
    wire       tx_ready, rx_valid, rx_ferr, txd;
    wire [7:0] rx_byte;
    reg        drive = 0, dval = 1;
    wire       rxd = drive ? dval : txd;

    con_uart #(.CLKS_PER_BIT(CPB)) dut (
        .clk(clk), .rst(rst), .tx_valid(tx_valid), .tx_byte(tx_byte), .tx_ready(tx_ready),
        .rx_valid(rx_valid), .rx_byte(rx_byte), .rx_ferr(rx_ferr), .txd(txd), .rxd(rxd));

    integer errors = 0, checks = 0, sent = 0, got = 0, ferrs = 0, i, gap;
    reg [7:0] q [0:4095];

    always @(posedge clk) begin
        if (rx_valid) begin
            checks = checks + 1;
            if (rx_byte !== q[got]) begin
                errors = errors + 1;
                if (errors < 10) $display("byte %0d: got %h, expected %h", got, rx_byte, q[got]);
            end
            got = got + 1;
        end
        if (rx_ferr) ferrs = ferrs + 1;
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

    initial begin
        repeat (4) @(posedge clk);
        rst = 0;
        for (i = 0; i < 2000; i = i + 1) begin
            @(negedge clk);
            while (!tx_ready) @(negedge clk);
            tx_byte  = $random;
            q[sent]  = tx_byte;
            sent     = sent + 1;
            tx_valid = 1;
            @(negedge clk);
            tx_valid = 0;
            gap = $random & 63;
            if (gap > 40) repeat (gap * 3) @(negedge clk);
        end
        repeat (20 * CPB) @(posedge clk);
        checks = checks + 1;
        if (got != sent || ferrs != 0) begin
            errors = errors + 1;
            $display("loopback: sent %0d, received %0d, framing errors %0d", sent, got, ferrs);
        end
        // bad stop bit: no character, one framing error
        send_bits(8'hA5, 1'b0);
        checks = checks + 1;
        if (got != sent || ferrs != 1) begin
            errors = errors + 1;
            $display("bad stop bit: received %0d (expected %0d), framing errors %0d", got, sent, ferrs);
        end
        q[sent] = 8'h3C; sent = sent + 1;
        send_bits(8'h3C, 1'b1);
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
