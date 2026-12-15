`timescale 1ns / 1ps
`default_nettype none
// spiflash_mx.v - behavioural SPI NOR flash, after the Macronix MX25L3273F on
// the Cmod A7 (single-bit commands only; simulation only).
//
// SPI mode 0: mosi sampled on the rising edge of sck while cs_n is low;
// miso changes on the falling edge. A command starts with the first byte
// after cs_n falls.
//   9F RDID       manufacturer and device ID (ID, three bytes), repeated
//   03 READ       3 address bytes, then data from there on, wrapping at SIZE
//   0B FAST READ  3 address bytes and a dummy byte, then data
//   05 RDSR       status: bit 0 WIP (busy), bit 1 WEL, repeated
//   06 WREN, 04 WRDI   set, clear WEL
//   02 PP         3 address bytes and 1-256 data bytes: programmed (AND-ed)
//                 when cs_n rises at a byte boundary, wrapping in the page
//                 (more than 256 bytes is counted as a violation here)
//   20 SE (4 KB), 52 BE32 (32 KB), D8 BE (64 KB): erased to >FF
//   60, C7 CE     the whole array
// PP and the erases need WEL; they run when cs_n rises after a whole number
// of bytes (otherwise they are ignored, as on the real part), then WIP is
// set for BUSY_CLKS cycles of clk and WEL clears. Commands other than RDSR
// while WIP are ignored.
// violations counts protocol errors a test can check: PP or an erase
// without WEL or not ending on a byte boundary, any command but RDSR while
// busy, an unknown opcode.
// The array is SIZE bytes (address bits above it are ignored), erased at
// start, or loaded from INIT ($readmemh) if given.

module spiflash_mx #(
    parameter integer SIZE      = 65536,
    parameter [23:0]  ID        = 24'hC22016,
    parameter integer BUSY_CLKS = 2000,
    parameter         INIT      = ""
) (
    input  wire clk,            // only times WIP
    input  wire sck,
    input  wire cs_n,
    input  wire mosi,
    output wire miso
);

    reg [7:0] mem [0:SIZE-1];
    integer   i;
    initial begin
        for (i = 0; i < SIZE; i = i + 1) mem[i] = 8'hFF;
        if (INIT != "") $readmemh(INIT, mem);
    end

    integer violations = 0;
    integer wip = 0;            // clocks of busy left
    reg     wel = 1'b0;

    always @(posedge clk) if (wip > 0) wip = wip - 1;

    reg [7:0]  sr;              // shift in
    integer    nbit, nbyte;
    reg [7:0]  op;
    reg [23:0] addr;
    reg [7:0]  out;             // byte being shifted out
    reg [7:0]  pbuf [0:255];
    integer    pn;

    function [7:0] rdbyte;
        input [23:0] a;
        rdbyte = mem[a % SIZE];
    endfunction

    // byte completed: decide what comes next
    task got_byte;
        input [7:0] b;
        begin
            if (nbyte == 0) begin
                op = b;
                if (wip > 0 && b != 8'h05) begin
                    violations = violations + 1;
                    op = 8'h00;     // ignored
                end else case (b)
                    8'h9F: out = ID[23:16];
                    8'h05: out = {6'd0, wel, wip > 0};
                    8'h06: wel = 1'b1;
                    8'h04: wel = 1'b0;
                    8'h03, 8'h0B, 8'h02, 8'h20, 8'h52, 8'hD8, 8'h60, 8'hC7: ;
                    default: violations = violations + 1;
                endcase
                pn = 0;
            end else begin
                case (op)
                    8'h9F: out = (nbyte % 3 == 1) ? ID[15:8] : (nbyte % 3 == 2) ? ID[7:0] : ID[23:16];
                    8'h05: out = {6'd0, wel, wip > 0};
                    8'h03, 8'h0B, 8'h02, 8'h20, 8'h52, 8'hD8: begin
                        if (nbyte <= 3) addr = {addr[15:0], b};
                        if (op == 8'h03 && nbyte >= 3) begin
                            out  = rdbyte(addr);
                            addr = addr + 24'd1;
                        end
                        if (op == 8'h0B && nbyte >= 4) begin
                            out  = rdbyte(addr);
                            addr = addr + 24'd1;
                        end
                        if (op == 8'h02 && nbyte >= 4) begin
                            pbuf[pn % 256] = b;
                            pn = pn + 1;
                        end
                    end
                    default: ;
                endcase
            end
            nbyte = nbyte + 1;
        end
    endtask

    always @(negedge cs_n) begin
        nbit  = 0;
        nbyte = 0;
        op    = 8'h00;
        out   = 8'hFF;
        sr    = 8'h00;
    end

    always @(posedge sck) if (!cs_n) begin
        sr   = {sr[6:0], mosi};
        nbit = nbit + 1;
        if (nbit % 8 == 0) got_byte(sr);
    end

    reg mo = 1'b1;
    always @(negedge sck) if (!cs_n) mo <= out[7 - (nbit % 8)];
    assign miso = cs_n ? 1'b1 : mo;     // released (pulled high) while deselected

    // end of command: program and erase run here
    integer   k;
    reg [23:0] base;
    always @(posedge cs_n) begin
        if (op == 8'h02 || op == 8'h20 || op == 8'h52 || op == 8'hD8 || op == 8'h60 || op == 8'hC7) begin
            if (!wel || nbit % 8 != 0 || (op == 8'h02 && (nbyte < 5 || pn > 256)) ||
                ((op == 8'h20 || op == 8'h52 || op == 8'hD8) && nbyte != 4))
                violations = violations + 1;
            else begin
                case (op)
                    8'h02: begin
                        for (k = 0; k < pn; k = k + 1) begin
                            base = {addr[23:8], addr[7:0] + k[7:0]};
                            mem[base % SIZE] = mem[base % SIZE] & pbuf[k];
                        end
                    end
                    8'h20: begin base = addr & 24'hFFF000; for (k = 0; k < 4096;  k = k + 1) mem[(base + k) % SIZE] = 8'hFF; end
                    8'h52: begin base = addr & 24'hFF8000; for (k = 0; k < 32768; k = k + 1) mem[(base + k) % SIZE] = 8'hFF; end
                    8'hD8: begin base = addr & 24'hFF0000; for (k = 0; k < 65536; k = k + 1) mem[(base + k) % SIZE] = 8'hFF; end
                    default: for (k = 0; k < SIZE; k = k + 1) mem[k] = 8'hFF;
                endcase
                wel = 1'b0;
                wip = BUSY_CLKS;
            end
        end
    end

endmodule

`default_nettype wire
