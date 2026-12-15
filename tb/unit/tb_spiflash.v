`timescale 1ns / 1ps
// tb_spiflash.v - spiflash.v on the MX25L3273F model, driven as software
// would drive it through the CRU (a bit per clock, ascending, as crusys
// does).
//   1  after reset: BUSY for the start-up clocks, chip select high, eight
//      serial clocks; then idle, present bit set
//   2  RDID gives C2 20 16
//   3  RDSR: idle, WEL clear; WREN then RDSR: WEL set
//   4  sector erase at >001000, poll RDSR until WIP clears
//   5  page program 8 bytes at >0010F8 (in the page), wait, READ back 10
//      bytes: the 8 written, then >FF
//   6  FAST READ of the same bytes (dummy byte)
//   7  a byte written while BUSY is lost (the exchange in progress is not
//      disturbed)
//   8  page program without WREN: the model counts one violation, the
//      array is unchanged
// The model's violation count must end at 1 (from step 8). Prints PASS or FAIL.

module tb_spiflash;
    localparam [14:0] BASE = 15'h3FC0;

    reg clk = 0;
    reg rst = 1;
    always #5 clk = ~clk;

    reg         wb_we = 0;
    reg  [14:0] wb_addr = 0;
    reg         wb_d = 0;
    reg  [14:0] c_addr = BASE;
    wire [15:0] x_rdata;
    wire        sck, cs_n, mosi, miso;

    spiflash #(.BASE(BASE), .HALF(2)) dut (
        .clk(clk), .rst(rst),
        .wb_we(wb_we), .wb_addr(wb_addr), .wb_d(wb_d),
        .c_addr(c_addr), .x_rdata(x_rdata),
        .sck(sck), .cs_n(cs_n), .mosi(mosi), .miso(miso)
    );

    spiflash_mx #(.SIZE(65536), .BUSY_CLKS(300)) flash (
        .clk(clk), .sck(sck), .cs_n(cs_n), .mosi(mosi), .miso(miso)
    );

    integer errors = 0;

    task check;
        input [255:0] what;
        input [31:0]  got, want;
        begin
            if (got !== want) begin
                $display("FAIL %0s: got %h want %h", what, got, want);
                errors = errors + 1;
            end
        end
    endtask

    // LDCR: n bits of v from bit address BASE + off, one per clock
    task ldcr;
        input [3:0]  off;
        input [4:0]  n;
        input [15:0] v;
        integer b;
        begin
            for (b = 0; b < n; b = b + 1) begin
                @(negedge clk);
                wb_we = 1; wb_addr = BASE + off + b; wb_d = v[b];
            end
            @(negedge clk);
            wb_we = 0;
        end
    endtask

    function [15:0] stcr;
        input dummy;
        stcr = x_rdata;
    endfunction

    task wait_idle;
        integer t;
        begin
            t = 0;
            while (x_rdata[9] && t < 10000) begin @(negedge clk); t = t + 1; end
            if (x_rdata[9]) begin $display("FAIL BUSY never cleared"); errors = errors + 1; end
        end
    endtask

    reg [7:0] rb;
    task xfer;
        input  [7:0] b;
        begin
            ldcr(0, 8, {8'd0, b});
            wait_idle;
            rb = x_rdata[7:0];
        end
    endtask

    task cs;
        input v;
        begin ldcr(8, 1, {15'd0, v}); end
    endtask

    integer i, sclk, polls;
    reg [7:0] st;

    // count serial clocks with chip select high after reset
    always @(posedge sck) if (cs_n) sclk = sclk + 1;

    initial begin
        sclk = 0;
        repeat (3) @(negedge clk);
        rst = 0;
        @(negedge clk);
        // 1
        check("busy after reset", x_rdata[9], 1);
        check("cs after reset", cs_n, 1);
        wait_idle;
        check("start-up clocks", sclk, 8);
        check("present", x_rdata[15], 1);
        check("idle read", {x_rdata[14:10], x_rdata[8]}, 0);

        // 2
        cs(1);
        check("cs bit reads back", x_rdata[8], 1);
        check("cs pin", cs_n, 0);
        xfer(8'h9F); xfer(8'h00); check("id 0", rb, 8'hC2);
        xfer(8'h00); check("id 1", rb, 8'h20);
        xfer(8'h00); check("id 2", rb, 8'h16);
        cs(0);
        check("cs pin off", cs_n, 1);

        // 3
        cs(1); xfer(8'h05); xfer(8'h00); cs(0); check("rdsr idle", rb, 8'h00);
        cs(1); xfer(8'h06); cs(0);
        cs(1); xfer(8'h05); xfer(8'h00); cs(0); check("rdsr wel", rb, 8'h02);

        // 4
        cs(1); xfer(8'h20); xfer(8'h00); xfer(8'h10); xfer(8'h00); cs(0);
        polls = 0;
        st = 8'h01;
        while (st[0] && polls < 1000) begin
            cs(1); xfer(8'h05); xfer(8'h00); cs(0); st = rb; polls = polls + 1;
        end
        check("erase finished", st, 8'h00);
        if (polls < 2) begin $display("FAIL erase never busy"); errors = errors + 1; end

        // 5
        cs(1); xfer(8'h06); cs(0);
        cs(1); xfer(8'h02); xfer(8'h00); xfer(8'h10); xfer(8'hF8);
        for (i = 0; i < 8; i = i + 1) xfer(8'hA0 + i);
        cs(0);
        st = 8'h01;
        while (st[0]) begin cs(1); xfer(8'h05); xfer(8'h00); cs(0); st = rb; end
        cs(1); xfer(8'h03); xfer(8'h00); xfer(8'h10); xfer(8'hF8);
        for (i = 0; i < 10; i = i + 1) begin
            xfer(8'h00);
            check("read back", rb, i < 8 ? 8'hA0 + i : 8'hFF);
        end
        cs(0);

        // 6
        cs(1); xfer(8'h0B); xfer(8'h00); xfer(8'h10); xfer(8'hFA); xfer(8'h00);
        xfer(8'h00); check("fast read 0", rb, 8'hA2);
        xfer(8'h00); check("fast read 1", rb, 8'hA3);
        cs(0);

        // 7: write a byte, then another at once while BUSY
        cs(1);
        ldcr(0, 8, 16'h009F);
        ldcr(0, 8, 16'h0003);           // lost
        wait_idle;
        xfer(8'h00); check("busy write lost", rb, 8'hC2);
        cs(0);

        // 8
        cs(1); xfer(8'h02); xfer(8'h00); xfer(8'h10); xfer(8'hF8); xfer(8'h00); cs(0);
        repeat (400) @(negedge clk);
        cs(1); xfer(8'h03); xfer(8'h00); xfer(8'h10); xfer(8'hF8); xfer(8'h00); cs(0);
        check("pp without wren", rb, 8'hA0);
        check("violations", flash.violations, 1);

        $display("%0d checks failed", errors);
        if (errors == 0) $display("PASS"); else $display("FAIL");
        $finish;
    end

    initial begin
        #20000000;
        $display("FAIL");
        $finish;
    end
endmodule
