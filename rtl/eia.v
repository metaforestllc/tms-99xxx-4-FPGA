`timescale 1ns / 1ps
`default_nettype none
// eia.v - the 990 TTY/EIA interface (the 990/10 and /12 console), register
// level (docs/rtl1-core-spec.md §10.6; compatibility-modes.md "Personality
// field"). Behaviour from sim990 3.6.0 simeia.c and from how V6's
// drv_ttyeia.c and low.s drive it; the design is Claude's.
//
// CRU: bits 0-15 at bit address BASE (software CRU >0000 for BASE 0).
// Writes come one bit at a time in ascending order from crusys (wb_*);
// reads are combinational for the field at c_addr (x_rdata).
//
// Output bits:
//   0-7  transmit character. Writing bit 7 sends the character if RTS is
//        set (LDCR 8); with RTS clear it is dropped, as sim990.
//   9 DTR (stored)   10 RTS   11 clear WRQ (any write)
//   12 clear RRQ (any write)   13 clear NSF (any write; no state here)
//   14 interrupt enable   15 diagnostic mode (stored, no effect)
// Input bits:
//   0-7  the received character (STCR 8). TB 0 (a 1-bit read of bit 0)
//        reads 1, sim990's TTYI with no break.
//   8 XMTING (a character is being sent)   9 TIMERR 0   10 RCR 0
//   11 WRQ: set when a character has left (the transmitter is free again)
//   12 RRQ: set when a character arrives, until cleared through bit 12
//   13 DCD 1   14 DSR 1   15 INT = RRQ or WRQ
// Interrupt request: interrupt enable and (RRQ or WRQ), held until cleared.
//
// Serial side (the console bridge, con_uart): tx_valid/tx_byte/tx_ready as
// the 9902 model. rx_ready (decision 54) tells the bridge's receive FIFO
// when the next character may come: RRQ is clear and the character has
// been read (a CRU read, rd_stb, covering any of bits 0-7; not TB 0). V6 clears RRQ
// (SBZ 12 in low.s) before acarint reads the character, so RRQ alone would
// let the next character overwrite one not yet read. Fallback: with RRQ
// clear, RX_HOLD clocks after the arrival or the clear, so software that
// clears RRQ and never reads can't stall input. Software sees no difference
// from the card, where the next character takes a character time to arrive.
//
// Differences from sim990 (Claude's choices): sim990 sends only the low 7
// bits and sends at once; here all 8 bits go to the UART and WRQ is set
// when the character has left. sim990's LDCR with count 0 loads the control
// bits as a word and, with RTS already set, sends a NUL; here the bits are
// applied one at a time like any CRU device (decision 24), so no NUL is
// sent unless RTS was already set when bit 7 is written. sim990 reads STCR
// 16 as >6000 plus RRQ; here bits 0-7 hold the character and 8-15 the
// status above. RESET and RSET (rst_io) clear the control bits and requests.

module eia #(
    parameter [14:0]  BASE    = 15'h0000,
    parameter integer RX_HOLD = 1048576     // clocks; see rx_ready above
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        rst_io,      // RSET (crusys xi_rset)
    // CRU
    input  wire        wb_we,
    input  wire [14:0] wb_addr,
    input  wire        wb_d,
    input  wire [14:0] c_addr,
    input  wire        rd_stb,      // a CRU read happens (crusys)
    input  wire [4:0]  rd_cnt,      // the read's bit count (0 = 16)
    output wire [15:0] x_rdata,
    // interrupt request
    output wire        irq,
    // serial side
    output wire        tx_valid,
    output reg  [7:0]  tx_byte,
    input  wire        tx_ready,
    input  wire        rx_valid,
    input  wire [7:0]  rx_byte,
    output wire        rx_ready
);

    reg [6:0] tdat;             // bits 0-6 of the character being written
    reg       tpend;            // character waiting for the UART
    reg       dtr, rts, ien, diag;
    reg       wrq, rrq;
    reg [7:0] inchar;
    reg       xmt_d;
    reg       unread;           // a character arrived and has not been read
    reg [31:0] hcnt;            // clocks with RRQ clear, not read
    reg       hclr;             // hcnt clears next clock

    wire xmting = tpend || !tx_ready;
    assign tx_valid = tpend;
    assign rx_ready = !rrq && !unread;
    assign irq      = ien && (rrq || wrq);

    // ---------------- read ----------------
    wire [15:0] rreg = {rrq || wrq, 1'b1, 1'b1, rrq, wrq, 1'b0, 1'b0, xmting, inchar};

    wire [15:0] chr_bit;
    genvar g;
    generate
        for (g = 0; g < 16; g = g + 1) begin : rd
            wire [14:0] off = c_addr + g - BASE;
            assign x_rdata[g] = (off < 15'd16) &&
                                ((off == 15'd0 && rd_cnt == 5'd1) ? 1'b1 : rreg[off[3:0]]);
            // field bit g exists (g < count) and is one of bits 0-7; TB 0
            // reads the break line, not the character
            localparam [4:0] GI = g;
            assign chr_bit[g] = (rd_cnt == 5'd0 || GI < rd_cnt) && (off < 15'd8) &&
                                !(off == 15'd0 && rd_cnt == 5'd1);
        end
    endgenerate
    wire chr_read = rd_stb && (chr_bit != 16'h0000);

    // ---------------- write and state ----------------
    wire [14:0] woff = wb_addr - BASE;
    wire        w    = wb_we && (woff < 15'd16);

    always @(posedge clk) begin
        if (rst || rst_io) begin
            tdat <= 7'd0; tpend <= 1'b0; tx_byte <= 8'h00;
            dtr <= 1'b0; rts <= 1'b0; ien <= 1'b0; diag <= 1'b0;
            wrq <= 1'b0; rrq <= 1'b0; inchar <= 8'h00; xmt_d <= 1'b0;
            unread <= 1'b0; hcnt <= 32'd0; hclr <= 1'b0;
        end else begin
            xmt_d <= xmting;
            if (tpend && tx_ready) tpend <= 1'b0;

            if (w) begin
                case (woff[3:0])
                    4'd0, 4'd1, 4'd2, 4'd3, 4'd4, 4'd5, 4'd6:
                        tdat[woff[2:0]] <= wb_d;
                    4'd7: if (rts) begin
                        tx_byte <= {wb_d, tdat};
                        tpend   <= 1'b1;
                    end
                    4'd9:  dtr  <= wb_d;
                    4'd10: rts  <= wb_d;
                    4'd11: wrq  <= 1'b0;
                    4'd12: rrq  <= 1'b0;
                    4'd14: ien  <= wb_d;
                    4'd15: diag <= wb_d;
                    default: ;
                endcase
            end

            // events win over a clear in the same cycle
            if (xmt_d && !xmting) wrq <= 1'b1;
            if (rx_valid && !rrq) begin
                inchar <= rx_byte;
                rrq    <= 1'b1;
            end
            // read yet? (rx_ready): an arrival wins; each event restarts
            // the hold count one clock later (hclr)
            hclr <= 1'b0;
            if (rx_valid && !rrq) begin
                unread <= 1'b1;
                hclr   <= 1'b1;
            end else if (unread && chr_read) begin
                unread <= 1'b0;
                hclr   <= 1'b1;
            end else if (unread && !rrq && !hclr && hcnt == RX_HOLD - 1) begin
                unread <= 1'b0;
                hclr   <= 1'b1;
            end
            if (hclr || !unread || rrq)
                hcnt <= 32'd0;
            else
                hcnt <= hcnt + 32'd1;
        end
    end

    wire unused_ok = &{1'b0, dtr, diag};

endmodule

`default_nettype wire
