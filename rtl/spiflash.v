`timescale 1ns / 1ps
`default_nettype none
// spiflash.v - byte-level SPI master for the configuration flash, a CRU
// device in the core control block (docs/rtl1-core-spec.md §10.7;
// decision 64 step 1, §14 step 10). The design is Claude's.
//
// CRU: 16 bits at bit address BASE (software CRU >7F80 for BASE >3FC0),
// privileged like the rest of the control block (§7.2). Software runs the
// flash's command protocol itself, a byte at a time: single-bit SPI, mode 0
// (clock idle low, data out on the falling edge, sampled on the rising one).
// Writes come one bit at a time in ascending order from crusys (wb_*).
//
// Write bits:
//   0-7  the byte to send. Writing bit 7 starts the exchange (LDCR 8): eight
//        bits out, most significant first, and eight bits in.
//   8    chip select: 1 drives CS# low.
// Read bits:
//   0-7  the byte received by the last exchange (STCR 8)
//   8    chip select as written
//   9    BUSY: an exchange (or the start-up clocks) is in progress
//   15   1: the controller is present
//   others 0
// Software sets bit 8 (SBO 8) before the first byte of a command, polls
// BUSY (TB 9) after each byte, and clears bit 8 (SBZ 8) after the last one,
// once BUSY is clear. A byte written while BUSY is lost; so is a chip-select
// change made while BUSY, as far as the flash is concerned.
//
// The serial clock is clk / (2 * HALF). The input is sampled in the clock
// that ends each high half, so a flash output delay of up to about one half
// period is met. On the Cmod A7 the clock pin is the FPGA's configuration
// clock, driven through STARTUPE2 in the board wrapper; the first three
// clocks after configuration don't reach the pin, so after reset the
// controller sends eight clocks with chip select high (BUSY meanwhile).

module spiflash #(
    parameter [14:0]  BASE = 15'h3FC0,
    parameter integer HALF = 2          // clocks per half period of the serial clock
) (
    input  wire        clk,
    input  wire        rst,
    // CRU
    input  wire        wb_we,
    input  wire [14:0] wb_addr,
    input  wire        wb_d,
    input  wire [14:0] c_addr,
    output wire [15:0] x_rdata,
    // flash
    output reg         sck,
    output wire        cs_n,
    output wire        mosi,
    input  wire        miso
);

    reg [6:0]  tlo;                 // bits 0-6 of the byte being written
    reg [7:0]  tx, rx;
    reg [3:0]  nb;                  // bits still to exchange
    reg        busy, csr;
    reg [7:0]  div;
    localparam [7:0] HL = HALF[7:0] - 8'd1;

    assign cs_n = !csr;
    assign mosi = tx[7];

    // ---------------- read ----------------
    wire [15:0] rreg = {1'b1, 5'd0, busy, csr, rx};

    genvar g;
    generate
        for (g = 0; g < 16; g = g + 1) begin : rd
            wire [14:0] off = c_addr + g - BASE;
            assign x_rdata[g] = (off < 15'd16) && rreg[off[3:0]];
        end
    endgenerate

    // ---------------- write and the shifter ----------------
    wire [14:0] woff = wb_addr - BASE;
    wire        w    = wb_we && (woff < 15'd16);

    always @(posedge clk) begin
        if (rst) begin
            tlo  <= 7'd0;
            tx   <= 8'hFF;              // start-up: eight clocks, chip select high
            rx   <= 8'h00;
            nb   <= 4'd8;
            busy <= 1'b1;
            csr  <= 1'b0;
            div  <= 8'd0;
            sck  <= 1'b0;
        end else begin
            if (busy) begin
                if (div == HL) begin
                    div <= 8'd0;
                    if (!sck) begin
                        sck <= 1'b1;
                    end else begin
                        sck <= 1'b0;
                        rx  <= {rx[6:0], miso};
                        tx  <= {tx[6:0], 1'b1};
                        nb  <= nb - 4'd1;
                        if (nb == 4'd1) busy <= 1'b0;
                    end
                end else
                    div <= div + 8'd1;
            end

            if (w) begin
                case (woff[3:0])
                    4'd0, 4'd1, 4'd2, 4'd3, 4'd4, 4'd5, 4'd6:
                        tlo[woff[2:0]] <= wb_d;
                    4'd7: if (!busy) begin
                        tx   <= {wb_d, tlo};
                        nb   <= 4'd8;
                        busy <= 1'b1;
                        div  <= 8'd0;
                    end
                    4'd8: csr <= wb_d;
                    default: ;
                endcase
            end
        end
    end

endmodule

`default_nettype wire
