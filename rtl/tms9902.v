`timescale 1ns / 1ps
`default_nettype none
// tms9902.v - TMS9902 asynchronous communications controller, register level,
// with the 990/10A console control latch (docs/rtl1-core-spec.md §10.5).
//
// CRU: bits 0-31 at bit address BASE (software CRU >1700 for BASE >0B80), the
// 10A latch as bits 32-39 (>1740). Writes come one bit at a time in
// ascending order from crusys (wb_*); reads are combinational for the field
// at c_addr (x_rdata, OR-ed into crusys's read).
//
// Output bits:
//   0-10  data: to the control register if LDCTRL, else the interval
//         register if LDIR, else the rate registers if LRDR/LXDR, else the
//         transmit buffer. Writing the last bit of a register clears its
//         load flag (control and interval: bit 7; rates: bit 10); writing
//         the last bit of a character (per the control register's length)
//         clears XBRE.
//   11 LXDR  12 LRDR  13 LDIR  14 LDCTRL  15 TSTMD (stored only)
//   16 RTSON 17 BRKON (stored only)
//   18 RIENB (any write also clears RBRL and ROVER, unless a character
//         arrives in the same cycle)
//   19 XBIENB
//   20 TIMENB (any write also clears TIMELP and TIMERR)
//   21 DSCENB (any write also clears DSCH)
//   31 RESET (any write)
//   32 DTR  33-37 stored  38 interrupt enable (gates the level request)
//   39 ACA enable
// Input bits:
//   0-7 RBR  9 RCVERR  10 RPER  11 ROVER  12 RFER  13 RFBD  14 RSBD  15 RIN
//   16 RBINT  17 XBINT  19 TIMINT  20 DSCINT  21 RBRL  22 XBRE  23 XSRE
//   24 TIMERR  25 TIMELP  26 RTS  27 DSR (= DTR)  28 CTS (= RTS)  29 DSCH
//   30 FLAG  31 INT
//   32 DCD (= DTR)  35, 36 read 1 (as sim990's 10A port)  38, 39 the latch
//
// Serial side (to the console bridge): a character in the shift register is
// offered on tx_valid/tx_byte and leaves when tx_ready is high (XSRE is set
// when nothing is offered and the bridge is ready). A received character
// arrives as an rx_valid pulse; if RBRL is still set it overwrites RBR and
// sets ROVER.
// rx_ready (decision 54) tells the console bridge's receive FIFO when the
// next character may come: RBRL is clear and the last character has been
// taken, meaning read and then acknowledged.
//   read:        a CRU read (rd_stb from crusys, with c_addr and rd_cnt)
//                covers any of RBR's bits 0-7.
//   acknowledged: a write to RIENB (bit 18) after the read. Any RIENB write
//                clears RBRL, so a character arriving between the read and
//                that write would be lost. V6 clears RBRL (SBZ RIENB) before
//                it reads RBR and writes RIENB again after (SBO RIENB in
//                acarint); the data manual's order is read, then clear.
//   fallback:    with RBRL clear, RX_HOLD clocks after the last step
//                (software that clears RBRL and never reads, or reads and
//                never writes RIENB again), so input can't stall.
// RBRL alone isn't enough: V6's early SBZ RIENB would let the next
// character overwrite one not yet read. Software sees no difference from
// a 9902.
// Parity, framing and break are not modelled (the bridge is 8N1).
// The rate registers are stored; the bridge's rate is fixed (§10.5 [Open]).
// The interval timer counts TIM_UNIT core clocks per unit of the interval
// register (64 internal clocks on a real 9902).
// RESET and RSET (rst_io) put the chip in its reset state; the 10A latch is
// cleared by reset only.

module tms9902 #(
    parameter [14:0]  BASE     = 15'h0B80,
    parameter integer TIM_UNIT = 6400,
    parameter integer RX_HOLD  = 1048576    // clocks; see rx_ready above
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        rst_io,      // RSET (crusys xi_rset)
    // CRU
    input  wire        wb_we,
    input  wire [14:0] wb_addr,
    input  wire        wb_d,
    input  wire [14:0] c_addr,
    input  wire        rd_stb,      // crusys: a CRU read samples the field now
    input  wire [4:0]  rd_cnt,      // its bit count (0 = 16)
    output wire [15:0] x_rdata,
    // interrupt (level 8 on the 10A)
    output wire        irq,
    // serial side
    output reg         tx_valid,
    output reg  [7:0]  tx_byte,
    input  wire        tx_ready,
    input  wire        rx_valid,
    input  wire [7:0]  rx_byte,
    output wire        rx_ready
);

    // Stored but not acted on in RTL 1: control register bits 2-7 (stop
    // bits, parity, clock), the rate registers, TSTMD.
    /* verilator lint_off UNUSEDSIGNAL */
    reg [7:0]  ctrl;
    reg [10:0] rdr, xdr;
    reg        tstmd;
    /* verilator lint_on UNUSEDSIGNAL */
    reg [7:0]  intvl, xbr, rbr;
    reg        ldctrl, ldir, lrdr, lxdr, rtson, brkon;
    reg        rienb, xbienb, timenb, dscenb;
    reg        rbrl, xbre, rover, timelp, timerr, dsch;
    reg        unread;                      // RBR loaded and not yet read
    reg        unack;                       // read, RIENB not yet written since
    reg [31:0] hcnt;                        // clocks with RBRL clear, not taken
    reg        hclr;                        // hcnt clears next clock (registered: a faster clock)
    reg [7:0]  latch;                       // 10A latch, bits 32-39

    wire [2:0] msb   = 3'd4 + {1'b0, ctrl[1:0]};    // last bit of a character
    wire       xsre  = !tx_valid && tx_ready;
    wire       rbint = rbrl & rienb;
    wire       xbint = xbre & xbienb;
    wire       timint = timelp & timenb;
    wire       dscint = dsch & dscenb;
    wire       intr  = rbint | xbint | timint | dscint;
    wire       flag  = ldctrl | ldir | lrdr | lxdr | brkon;

    assign irq      = intr & latch[6];      // bit 38
    assign rx_ready = !rbrl && !unread && !unack;

    // ---------------- read ----------------
    function rbit;
        input [5:0]  n;
        input [7:0]  rb;
        input [15:0] s;                     // status bits 16-31
        /* verilator lint_off UNUSEDSIGNAL */
        input [7:0]  l;                     // bits 1-5 not readable
        /* verilator lint_on UNUSEDSIGNAL */
        input        e9, e10, e11;
        begin
            if (n < 6'd8)        rbit = rb[n[2:0]];
            else if (n < 6'd16)
                case (n[2:0])
                    3'd1:    rbit = e9;
                    3'd2:    rbit = e10;
                    3'd3:    rbit = e11;
                    3'd7:    rbit = 1'b1;   // RIN: line idle
                    default: rbit = 1'b0;
                endcase
            else if (n < 6'd32)  rbit = s[n[3:0]];
            else
                case (n[2:0])
                    3'd0:    rbit = l[0];   // DCD = DTR
                    3'd3:    rbit = 1'b1;
                    3'd4:    rbit = 1'b1;
                    3'd6:    rbit = l[6];
                    3'd7:    rbit = l[7];
                    default: rbit = 1'b0;
                endcase
        end
    endfunction

    wire [15:0] stat = {intr, flag, dsch, rtson, latch[0], rtson, timelp, timerr,
                        xsre, xbre, rbrl, dscint, timint, 1'b0, xbint, rbint};
    // rbr masked to the character length
    wire [7:0]  rbm  = rbr & (8'hFF >> (3'd3 - {1'b0, ctrl[1:0]}));

    wire [15:0] rbr_bit;
    genvar g;
    generate
        for (g = 0; g < 16; g = g + 1) begin : rd
            wire [14:0] off = c_addr + g - BASE;
            assign x_rdata[g] = (off < 15'd40) ?
                rbit(off[5:0], rbm, stat, latch, rover, 1'b0, rover) : 1'b0;
            // field bit g exists (g < count) and is one of RBR's bits 0-7
            localparam [4:0] GI = g;
            assign rbr_bit[g] = (rd_cnt == 5'd0 || GI < rd_cnt) && (off < 15'd8);
        end
    endgenerate
    wire rbr_read = rd_stb && (rbr_bit != 16'h0000);

    // ---------------- interval timer ----------------
    reg [31:0] tcnt;
    reg [7:0]  tunits;

    // ---------------- write, transmit, receive ----------------
    wire [14:0] woff = wb_addr - BASE;
    wire        wsel = wb_we && (woff < 15'd40);
    wire [5:0]  wn   = woff[5:0];

    task chip_reset;
        begin
            ldctrl <= 1'b1; ldir <= 1'b1; lrdr <= 1'b1; lxdr <= 1'b1;
            tstmd  <= 1'b0; rtson <= 1'b0; brkon <= 1'b0;
            rienb  <= 1'b0; xbienb <= 1'b0; timenb <= 1'b0; dscenb <= 1'b0;
            rbrl   <= 1'b0; xbre <= 1'b1; rover <= 1'b0;
            timelp <= 1'b0; timerr <= 1'b0; dsch <= 1'b0;
            tx_valid <= 1'b0;
            tcnt   <= 32'd0; tunits <= 8'd0;
            unread <= 1'b0; unack <= 1'b0; hcnt <= 32'd0; hclr <= 1'b0;
        end
    endtask

    always @(posedge clk) begin
        if (rst) begin
            chip_reset;
            ctrl <= 8'h00; intvl <= 8'h00; xbr <= 8'h00; rbr <= 8'h00;
            rdr <= 11'd0; xdr <= 11'd0; tx_byte <= 8'h00;
            latch <= 8'h00;
        end else if (rst_io || (wsel && wn == 6'd31)) begin
            chip_reset;
        end else begin
            // transmit: buffer to shift register when the line is free
            if (tx_valid && tx_ready)
                tx_valid <= 1'b0;
            else if (!tx_valid && !xbre && rtson) begin
                tx_byte  <= xbr & (8'hFF >> (3'd3 - {1'b0, ctrl[1:0]}));
                tx_valid <= 1'b1;
                xbre     <= 1'b1;
            end

            // receive
            if (rx_valid) begin
                rbr  <= rx_byte;
                if (rbrl) rover <= 1'b1;
                rbrl <= 1'b1;
            end
            // taken yet? (rx_ready): a new character wins over everything
            // else in the same cycle. Each event restarts the hold count one
            // clock later (hclr), so the count never reaches its end in the
            // clock after an event.
            hclr <= 1'b0;
            if (rx_valid) begin
                unread <= 1'b1;
                unack  <= 1'b0;
                hclr   <= 1'b1;
            end else if (unread && rbr_read) begin
                unread <= 1'b0;
                unack  <= 1'b1;
                hclr   <= 1'b1;
            end else if (unack && wsel && wn == 6'd18) begin
                unack  <= 1'b0;
                hclr   <= 1'b1;
            end else if ((unread || unack) && !rbrl && !hclr && hcnt == RX_HOLD - 1) begin
                unread <= 1'b0;
                unack  <= 1'b0;
                hclr   <= 1'b1;
            end
            if (hclr || !(unread || unack) || rbrl)
                hcnt <= 32'd0;
            else
                hcnt <= hcnt + 32'd1;

            // interval timer
            if (timenb && intvl != 8'd0) begin
                if (tcnt == TIM_UNIT - 1) begin
                    tcnt <= 32'd0;
                    if (tunits == intvl - 8'd1) begin
                        tunits <= 8'd0;
                        if (timelp) timerr <= 1'b1;
                        timelp <= 1'b1;
                    end else
                        tunits <= tunits + 8'd1;
                end else
                    tcnt <= tcnt + 32'd1;
            end

            // CRU writes (after the above, so they win in the same cycle)
            if (wsel) begin
                if (wn <= 6'd10) begin
                    if (ldctrl) begin
                        if (wn <= 6'd7) ctrl[wn[2:0]] <= wb_d;
                        if (wn == 6'd7) ldctrl <= 1'b0;
                    end else if (ldir) begin
                        if (wn <= 6'd7) intvl[wn[2:0]] <= wb_d;
                        if (wn == 6'd7) begin
                            ldir   <= 1'b0;
                            tcnt   <= 32'd0;
                            tunits <= 8'd0;
                        end
                    end else if (lrdr || lxdr) begin
                        if (lrdr) rdr[wn[3:0]] <= wb_d;
                        if (lxdr) xdr[wn[3:0]] <= wb_d;
                        if (wn == 6'd10) begin
                            lrdr <= 1'b0;
                            lxdr <= 1'b0;
                        end
                    end else if (wn <= 6'd7) begin
                        xbr[wn[2:0]] <= wb_d;
                        if (wn[2:0] == msb) xbre <= 1'b0;
                    end
                end else
                    case (wn)
                        6'd11: lxdr   <= wb_d;
                        6'd12: lrdr   <= wb_d;
                        6'd13: ldir   <= wb_d;
                        6'd14: ldctrl <= wb_d;
                        6'd15: tstmd  <= wb_d;
                        6'd16: begin
                            if (rtson != wb_d) dsch <= 1'b1;   // CTS follows RTS
                            rtson <= wb_d;
                        end
                        6'd17: brkon  <= wb_d;
                        6'd18: begin                        // clears RBRL, ROVER
                            rienb <= wb_d;
                            if (!rx_valid) begin
                                rbrl  <= 1'b0;
                                rover <= 1'b0;
                            end
                        end
                        6'd19: xbienb <= wb_d;
                        6'd20: begin
                            timenb <= wb_d; timelp <= 1'b0; timerr <= 1'b0;
                            tcnt   <= 32'd0; tunits <= 8'd0;
                        end
                        6'd21: begin dscenb <= wb_d; dsch <= 1'b0; end
                        default:
                            if (wn >= 6'd32) begin
                                latch[wn[2:0]] <= wb_d;
                                if (wn == 6'd32 && latch[0] != wb_d) dsch <= 1'b1;   // DSR follows DTR
                            end
                    endcase
            end
        end
    end

endmodule

`default_nettype wire
