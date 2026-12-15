`timescale 1ns / 1ps
`default_nettype none
// muldiv.v - MPY, MPYS, DIV, DIVS (RTL 1, docs/rtl1-core-spec.md).
//
// Operands are sampled on the cycle start is high (while idle); they may
// change afterwards. Results are registered: done pulses for one cycle when
// they are valid, and hi, lo, wr, f and fmask hold until the next start.
//
//   MPY   {hi,lo} = dhi * src, unsigned. No status. 2 cycles.
//   MPYS  {hi,lo} = dhi * src, signed. L> A> EQ of the 32-bit product. 2 cycles.
// The product is registered (S_MUL; the DSP block's own register on the
// FPGA) before the results and flags are taken from it, so the multiplier
// is not on one path with the core's operand registers and the status flags
// (for a core clock above 100 MHz, 2026-12-14).
//   DIV   {dhi,dlo} / src, unsigned: hi = quotient, lo = remainder. Overflow
//         is decided from registered operands one cycle after start (S_DOV).
//         OV if src <= dhi (includes src = 0); then nothing is written (wr = 0).
//   DIVS  {dhi,dlo} / src, signed, quotient rounded toward zero, remainder
//         with the sign of the dividend. OV if src = 0 or the quotient is
//         outside -32768..32767; then nothing is written and L> A> EQ are
//         left unchanged (spec §6.5). Otherwise OV = 0 and L> A> EQ of the
//         quotient. C is never changed.
//   DIV and DIVS: 1 cycle when the overflow is found up front, else 18.
//
// The overflow rules match sim990 3.6.0 (simops.c DIV, simeops.c DIVS).
// Flag vector layout as in alu.v: [5] L> [4] A> [3] EQ [2] C [1] OV [0] OP.
//
// Division is restoring, one quotient bit per cycle (no / or % in RTL, spec §2).
// DIVS divides magnitudes and fixes the signs afterwards.

module muldiv (
    input  wire        clk,
    input  wire        rst,
    input  wire        start,
    input  wire [1:0]  op,
    input  wire [15:0] src,     // multiplier or divisor (the source operand)
    input  wire [15:0] dhi,     // multiplicand, or dividend high word
    input  wire [15:0] dlo,     // dividend low word (unused by MPY/MPYS)
    output wire        busy,
    output reg         done,
    output reg  [15:0] hi,
    output reg  [15:0] lo,
    output reg         wr,      // 1 = write hi and lo back
    output reg  [5:0]  f,
    output reg  [5:0]  fmask
);

`include "muldiv_ops.vh"

    localparam [2:0] S_IDLE = 3'd0, S_DIV = 3'd1, S_FIX = 3'd2, S_MUL = 3'd3, S_DOV = 3'd4;

    reg [2:0]  state;
    reg        dovr;    // the division overflows (registered: decided in S_DOV)
    reg [15:0] rem;     // partial remainder
    reg [15:0] quo;     // dividend low bits shifting out, quotient bits shifting in
    reg [15:0] dv;      // divisor magnitude
    reg [3:0]  cnt;
    reg        sgn;     // DIVS
    reg        qneg;    // DIVS quotient negative
    reg        rneg;    // DIVS remainder negative (dividend negative)

    assign busy = (state != S_IDLE);

    // Multiply: 17 x 17 signed covers both the unsigned and the signed forms.
    wire               msgn = (op == MD_MPYS);
    wire signed [16:0] ma   = {msgn & dhi[15], dhi};
    wire signed [16:0] mb   = {msgn & src[15], src};
    wire signed [31:0] mp   = ma * mb;          // the product always fits in 32 bits
    reg  [31:0]        prod;                    // registered product
    reg                psgn;                    // its operation was MPYS

    // Division set-up: magnitudes and the up-front overflow test. For DIV
    // this is exactly "src <= dhi"; for DIVS it catches quotients >= 65536.
    wire        dsgn = (op == MD_DIVS);
    wire [31:0] nn   = {dhi, dlo};
    wire [31:0] nmag = (dsgn & dhi[15]) ? (32'd0 - nn) : nn;
    wire [15:0] dmag = (dsgn & src[15]) ? (16'd0 - src) : src;
    wire        dov  = (dmag == 16'h0000) || (nmag[31:16] >= dmag);

    // One restoring step.
    wire [16:0] t    = {rem, quo[15]};
    wire [16:0] tsub = t - {1'b0, dv};
    wire        ge   = ~tsub[16];

    // Signed fix-up.
    wire [15:0] qres = (sgn & qneg) ? (16'd0 - quo) : quo;
    wire [15:0] rres = (sgn & rneg) ? (16'd0 - rem) : rem;
    wire        sov  = sgn & (qneg ? (quo > 16'h8000) : quo[15]);

    always @(posedge clk) begin
        done <= 1'b0;
        if (rst) begin
            state <= S_IDLE;
            hi    <= 16'h0000;
            lo    <= 16'h0000;
            wr    <= 1'b0;
            f     <= 6'b000000;
            fmask <= 6'b000000;
            rem   <= 16'h0000;
            quo   <= 16'h0000;
            dv    <= 16'h0000;
            cnt   <= 4'd0;
            sgn   <= 1'b0;
            qneg  <= 1'b0;
            rneg  <= 1'b0;
            prod  <= 32'd0;
            psgn  <= 1'b0;
            dovr  <= 1'b0;
        end else begin
            case (state)
                S_IDLE: if (start) begin
                    if (op == MD_MPY || op == MD_MPYS) begin
                        prod  <= mp;
                        psgn  <= msgn;
                        state <= S_MUL;
                    end else if (op == MD_DIV || op == MD_DIVS) begin
                        sgn  <= dsgn;
                        qneg <= dhi[15] ^ src[15];
                        rneg <= dhi[15];
                        dovr <= dov;
                        rem  <= nmag[31:16];
                        quo  <= nmag[15:0];
                        dv   <= dmag;
                        cnt  <= 4'd15;
                        state <= S_DOV;
                    end
                end
                S_DOV:                              // overflow: ST4 only, no result
                    if (dovr) begin
                        wr    <= 1'b0;
                        f     <= 6'b000010;
                        fmask <= 6'b000010;
                        done  <= 1'b1;
                        state <= S_IDLE;
                    end else
                        state <= S_DIV;
                S_DIV: begin
                    rem <= ge ? tsub[15:0] : t[15:0];
                    quo <= {quo[14:0], ge};
                    cnt <= cnt - 4'd1;
                    if (cnt == 4'd0)
                        state <= S_FIX;
                end
                S_FIX: begin
                    done  <= 1'b1;
                    state <= S_IDLE;
                    if (sov) begin
                        wr    <= 1'b0;
                        f     <= 6'b000010;
                        fmask <= 6'b000010;
                    end else begin
                        hi <= qres;
                        lo <= rres;
                        wr <= 1'b1;
                        if (sgn) begin
                            f     <= {|qres, ~qres[15] & |qres, ~|qres, 3'b000};
                            fmask <= 6'b111010;
                        end else begin
                            f     <= 6'b000000;
                            fmask <= 6'b000010;
                        end
                    end
                end
                S_MUL: begin
                    hi    <= prod[31:16];
                    lo    <= prod[15:0];
                    wr    <= 1'b1;
                    done  <= 1'b1;
                    state <= S_IDLE;
                    if (psgn) begin
                        f     <= {|prod, ~prod[31] & |prod, ~|prod, 3'b000};
                        fmask <= 6'b111000;
                    end else begin
                        f     <= 6'b000000;
                        fmask <= 6'b000000;
                    end
                end
                default: state <= S_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
