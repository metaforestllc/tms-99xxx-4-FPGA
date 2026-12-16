`timescale 1ns / 1ps
`default_nettype none
// fpu.v - 990/12 floating point unit (decision 66, spec §6.8).
//
// IBM hexadecimal floating point (Asm Ref §2.8.6-2.8.8): a sign bit, a
// 7-bit exponent biased by >40 (powers of 16) and a hexadecimal fraction of
// 6 digits (single, 2 words) or 14 digits (double, 4 words).
//
// The arithmetic is sim990 3.6.0's (ibmfloat.c, taken from Hercules), the
// executable reference where the Asm Ref is silent: one guard digit in add
// and subtract, truncation everywhere, operands of multiply and divide
// normalized first, an exponent that leaves 0-127 wrapped to 7 bits with
// the overflow or underflow reported, the sign of an add or subtract that
// overflows forced to +. The unit test (tb/unit/tb_fpu.v) compares it with
// vectors that sim990's own ibmfloat.c computes (sim/fpvec.c).
//
// Operands are 64 bits: a is the FPA (R0-R3), b the other operand. A single
// precision value is in bits 63:32, and its low 32 bits are ignored and
// returned as 0. Inside, a single fraction sits in the top 24 bits of a
// 56-bit fraction; every right shift clears the bits below it, which gives
// single precision's truncation (multiply and divide come out the same from
// the 56-bit result cut to 24 bits).
//
// Operations (op):
//   ADD SUB MUL DIV   FPA op b
//   FIX16             real a to a 16-bit integer (CRI, CDI), in r[63:48]
//   FIX32             real a to a 32-bit integer (CRE, CDE), in r[63:32]
//   FLT               the 32-bit integer in b[63:32] to real (CIR, CID take
//                     the sign-extended word, CER, CED R0-R1)
//   NEG               a negated (a nonzero value only)
//   LOAD, STORE       b, a (for the status)
//
// Status out: lgt, agt, eq compare the result with zero as sim990 does (a
// real: L> if any bit is set, A> if the fraction is not zero and the sign +,
// EQ if the fraction is zero; an integer: a signed compare). c and ov are
// sim990's: underflow 0 1, overflow or division by zero 1 1, else 0 0 for
// ADD SUB MUL DIV; out-of-range 1 1 for FIX16 and FIX32. The core applies
// the Asm Ref's rules on top (spec §6.8).
//
// Timing (Claude's design): one hexadecimal digit of shift per clock, one
// bit of multiply or divide per clock (56 clocks); at most about 90 clocks.


module fpu (
    input  wire        clk,
    input  wire        rst,
    input  wire        start,
    input  wire [3:0]  op,
    input  wire        dbl,
    input  wire [63:0] a,
    input  wire [63:0] b,
    output reg         done,            // one clock, with the result
    output reg  [63:0] r,
    output reg         lgt,
    output reg         agt,
    output reg         eq,
    output reg         c,
    output reg         ov
);

    localparam [3:0] OP_ADD = 4'd0, OP_SUB = 4'd1, OP_MUL = 4'd2, OP_DIV = 4'd3,
                     OP_FIX16 = 4'd4, OP_FIX32 = 4'd5, OP_FLT = 4'd6, OP_NEG = 4'd7,
                     OP_LOAD = 4'd8;          // 9: OP_STORE (the default)

    localparam [3:0] P_IDLE = 4'd0, P_ALN = 4'd1, P_ADD = 4'd2, P_NRM = 4'd3,
                     P_FIN = 4'd4, P_MUL = 4'd5, P_DIV = 4'd6, P_FIX = 4'd7,
                     P_FSH = 4'd8, P_FIX2 = 4'd9, P_FLT = 4'd10, P_MD = 4'd11;

    localparam [1:0] X_NONE = 2'd0, X_UNF = 2'd1, X_OVF = 2'd2;

    reg [3:0]  ps, pnext;
    reg [3:0]  o;
    reg        d;
    reg [31:0] a0;                      // a[47:16] as given (CRE, CDE out of range)
    reg        sa, sb;
    reg signed [9:0] xa, xb;
    reg [55:0] fa, fb;
    reg        nb;                      // P_NRM also normalizes fb
    reg [63:0] wa, wb;                  // add: carry digit, fraction, guard digit
    reg        alnb;                    // P_ALN shifts wb (else wa)
    reg [3:0]  dn;                      // digit count
    reg [5:0]  cnt;                     // multiply/divide step
    reg [56:0] hi;                      // multiply: high part
    reg [59:0] rr;                      // divide: remainder
    reg [59:0] dd;                      // divide: divisor (or divisor * 16)

    // single precision keeps the top 24 fraction bits
    wire [55:0] fmask = d ? {56{1'b1}} : {{24{1'b1}}, 32'h0};
    wire [63:0] wmask = d ? {64{1'b1}} : {{32{1'b1}}, 32'h0};

    // operand fractions as given
    wire [55:0] fa_in = dbl ? a[55:0] : {a[55:32], 32'h0};
    wire [55:0] fb_in = dbl ? b[55:0] : {b[55:32], 32'h0};

    // ---------------- result helpers ----------------
    // real result: {sign, exponent, fraction}, single in 63:32
    function [63:0] pack;
        input        s;
        input [6:0]  x;
        input [55:0] f;
        input        dp;
        begin
            pack = dp ? {s, x, f} : {s, x, f[55:32], 32'h0};
        end
    endfunction

    // the precision: dbl itself in P_IDLE, where d is still being loaded
    wire dq = (ps == P_IDLE) ? dbl : d;

    task fin_real;                      // status of a real result
        input [63:0] v;
        input [1:0]  ex;
        begin
            r    <= v;
            lgt  <= dq ? (v != 64'd0) : (v[63:32] != 32'd0);
            agt  <= !v[63] && (dq ? (v[55:0] != 56'd0) : (v[55:32] != 24'd0));
            eq   <= dq ? (v[55:0] == 56'd0) : (v[55:32] == 24'd0);
            c    <= (ex == X_OVF);
            ov   <= (ex != X_NONE);
            done <= 1'b1;
            ps   <= P_IDLE;
        end
    endtask

    // ---------------- add and subtract ----------------
    // digits to align by, at most 15 (more leaves nothing of the operand)
    wire [6:0]  ex_ab = a[62:56] - b[62:56];
    wire [6:0]  ex_ba = b[62:56] - a[62:56];
    wire [3:0]  dn_ab = (ex_ab[6:4] != 3'd0) ? 4'd15 : ex_ab[3:0];
    wire [3:0]  dn_ba = (ex_ba[6:4] != 3'd0) ? 4'd15 : ex_ba[3:0];
    // after alignment
    wire        a_same = (sa == sb);
    wire        a_gt   = (wa > wb);
    wire [63:0] a_sum  = wa + wb;
    wire [63:0] a_dif  = a_gt ? (wa - wb) : (wb - wa);
    wire [63:0] a_w    = a_same ? a_sum : a_dif;
    wire        a_s    = (a_same || a_gt) ? sa : sb;

    // ---------------- multiply step ----------------
    wire [56:0] m_sum = hi + (fb[0] ? {1'b0, fa} : 57'd0);

    // ---------------- divide step ----------------
    wire [60:0] d_r2 = {rr, 1'b0};
    wire        d_ge = (d_r2 >= {1'b0, dd});

    // ---------------- fix ----------------
    wire [31:0] fx_neg = 32'd0 - fa[31:0];
    wire [3:0]  fx_dn  = 4'd14 - xa[3:0];   // 78 - exponent: 5-13 when used

    always @(posedge clk) begin
        done <= 1'b0;
        if (rst) begin
            ps   <= P_IDLE;
            r    <= 64'd0;
            lgt  <= 1'b0;
            agt  <= 1'b0;
            eq   <= 1'b0;
            c    <= 1'b0;
            ov   <= 1'b0;
        end else begin
            case (ps)
            P_IDLE: if (start) begin
                o   <= op;
                d   <= dbl;
                a0  <= a[47:16];
                sa  <= a[63];
                sb  <= b[63] ^ (op == OP_SUB);
                xa  <= {3'b000, a[62:56]};
                xb  <= {3'b000, b[62:56]};
                fa  <= fa_in;
                fb  <= fb_in;
                nb  <= 1'b0;
                case (op)
                    OP_ADD, OP_SUB: begin
                        wa <= {4'h0, fa_in, 4'h0};
                        wb <= {4'h0, fb_in, 4'h0};
                        if (fb_in == 56'd0 && b[62:56] == 7'd0) begin
                            // b is zero: a normalized, or true zero
                            if (fa_in == 56'd0) begin
                                xa <= 10'sd0;  fa <= 56'd0;  sa <= 1'b0;
                                ps <= P_FIN;
                            end else begin
                                pnext <= P_FIN;
                                ps    <= P_NRM;
                            end
                        end else if (fa_in == 56'd0 && a[62:56] == 7'd0) begin
                            // a is zero: b copied
                            sa <= b[63] ^ (op == OP_SUB);
                            xa <= {3'b000, b[62:56]};
                            fa <= fb_in;
                            if (fb_in == 56'd0) begin
                                xa <= 10'sd0;  sa <= 1'b0;
                                ps <= P_FIN;
                            end else begin
                                pnext <= P_FIN;
                                ps    <= P_NRM;
                            end
                        end else if (a[62:56] == b[62:56]) begin
                            ps <= P_ADD;
                        end else if (a[62:56] > b[62:56]) begin
                            alnb <= 1'b1;
                            dn   <= dn_ab;
                            ps   <= P_ALN;
                        end else begin
                            alnb <= 1'b0;
                            dn   <= dn_ba;
                            xa   <= {3'b000, b[62:56]};
                            ps   <= P_ALN;
                        end
                    end
                    OP_MUL: begin
                        if (fa_in == 56'd0 || fb_in == 56'd0)
                            fin_real(64'd0, X_NONE);
                        else begin
                            nb    <= 1'b1;
                            pnext <= P_MD;
                            ps    <= P_NRM;
                        end
                    end
                    OP_DIV: begin
                        if (fb_in == 56'd0) begin
                            // division by zero: the FPA is left as it is
                            fin_real(dbl ? a : {a[63:32], 32'h0}, X_OVF);
                        end else if (fa_in == 56'd0)
                            fin_real(64'd0, X_NONE);
                        else begin
                            nb    <= 1'b1;
                            pnext <= P_MD;
                            ps    <= P_NRM;
                        end
                    end
                    OP_FIX16, OP_FIX32: begin
                        c  <= 1'b0;
                        ov <= 1'b0;
                        if (fa_in == 56'd0) begin
                            fa <= 56'd0;
                            ps <= P_FIX2;
                        end else begin
                            pnext <= P_FIX;
                            ps    <= P_NRM;
                        end
                    end
                    OP_FLT: begin
                        sa <= b[63];
                        xa <= 10'sd78;
                        fa <= {24'h0, b[63] ? (32'd0 - b[63:32]) : b[63:32]};
                        if (b[63:32] == 32'd0)
                            fin_real(64'd0, X_NONE);
                        else begin
                            pnext <= P_FLT;
                            ps    <= P_NRM;
                        end
                    end
                    OP_NEG: begin
                        if (dbl ? (a != 64'd0) : (a[63:32] != 32'd0))
                            fin_real(pack(!a[63], a[62:56], fa_in, dbl), X_NONE);
                        else
                            fin_real(64'd0, X_NONE);
                    end
                    OP_LOAD:  fin_real(dbl ? b : {b[63:32], 32'h0}, X_NONE);
                    default:  fin_real(dbl ? a : {a[63:32], 32'h0}, X_NONE);
                endcase
            end

            // Align: the operand with the smaller exponent moves right one
            // digit a clock, keeping one guard digit. If nothing of it is
            // left, the result is the other operand, normalized.
            P_ALN: begin
                if (dn != 4'd0) begin
                    if (alnb) wb <= (wb >> 4) & wmask;
                    else      wa <= (wa >> 4) & wmask;
                    dn <= dn - 4'd1;
                end else if ((alnb ? wb : wa) == 64'd0) begin
                    if (!alnb) begin
                        sa <= sb;
                        fa <= fb;
                    end
                    if ((alnb ? fa : fb) == 56'd0) begin
                        xa <= 10'sd0;  fa <= 56'd0;  sa <= 1'b0;
                        ps <= P_FIN;
                    end else begin
                        pnext <= P_FIN;
                        ps    <= P_NRM;
                    end
                end else
                    ps <= P_ADD;
            end

            P_ADD: begin
                sa <= a_s;
                if (!a_same && wa == wb) begin
                    xa <= 10'sd0;  fa <= 56'd0;  sa <= 1'b0;   // true zero
                    ps <= P_FIN;
                end else if (a_w[63:60] != 4'h0) begin
                    // carry out: one digit right
                    fa <= a_w[63:8] & fmask;
                    xa <= xa + 10'sd1;
                    if (xa == 10'sd127)
                        sa <= 1'b0;             // sim990: + on overflow
                    ps <= P_FIN;
                end else if (a_w == 64'd0) begin
                    xa <= 10'sd0;  fa <= 56'd0;  sa <= 1'b0;
                    ps <= P_FIN;
                end else if (a_w[59:56] != 4'h0) begin
                    fa <= a_w[59:4] & fmask;    // the guard digit dropped
                    ps <= P_FIN;
                end else begin
                    fa    <= a_w[55:0] & fmask; // the guard digit kept
                    xa    <= xa - 10'sd1;
                    pnext <= P_FIN;
                    ps    <= P_NRM;
                end
            end

            // Normalize fa (and fb when nb): one digit a clock.
            P_NRM: begin
                if (fa != 56'd0 && fa[55:52] == 4'h0) begin
                    fa <= {fa[51:0], 4'h0};
                    xa <= xa - 10'sd1;
                end
                if (nb && fb != 56'd0 && fb[55:52] == 4'h0) begin
                    fb <= {fb[51:0], 4'h0};
                    xb <= xb - 10'sd1;
                end
                if (!(fa != 56'd0 && fa[55:52] == 4'h0) &&
                    !(nb && fb != 56'd0 && fb[55:52] == 4'h0))
                    ps <= pnext;
            end

            // A real result in sa, xa, fa: exponent range.
            P_FIN: begin
                if (xa > 10'sd127)
                    fin_real(pack(sa, xa[6:0], fa, d), X_OVF);
                else if (xa < 10'sd0)
                    fin_real(pack(sa, xa[6:0], fa, d), X_UNF);
                else
                    fin_real(pack(sa, xa[6:0], fa, d), X_NONE);
            end

            // Multiply or divide, operands normalized.
            P_MD: begin
                cnt <= 6'd56;
                sa  <= sa ^ sb;
                if (o == OP_MUL) begin
                    hi <= 57'd0;
                    ps <= P_MUL;
                end else begin
                    rr <= {4'b0, fa};
                    if (fa < fb) begin
                        dd <= {4'h0, fb};
                        xa <= xa - xb + 10'sd64;
                    end else begin
                        dd <= {fb, 4'h0};
                        xa <= xa - xb + 10'sd65;
                    end
                    fb <= 56'd0;                // the quotient
                    ps <= P_DIV;
                end
            end

            // fa * fb: fb's bits from the low end; {hi, fb} becomes the
            // 112-bit product.
            P_MUL: begin
                if (cnt != 6'd0) begin
                    hi  <= {1'b0, m_sum[56:1]};
                    fb  <= {m_sum[0], fb[55:1]};
                    cnt <= cnt - 6'd1;
                end else begin
                    if (hi[55:52] != 4'h0) begin
                        fa <= hi[55:0] & fmask;
                        xa <= xa + xb - 10'sd64;
                    end else begin
                        fa <= {hi[51:0], fb[55:52]} & fmask;
                        xa <= xa + xb - 10'sd65;
                    end
                    ps <= P_FIN;
                end
            end

            // fa / dd, restoring, 56 quotient bits into fb.
            P_DIV: begin
                if (cnt != 6'd0) begin
                    rr  <= d_ge ? (d_r2[59:0] - dd) : d_r2[59:0];
                    fb  <= {fb[54:0], d_ge};
                    cnt <= cnt - 6'd1;
                end else begin
                    fa <= fb & fmask;
                    ps <= P_FIN;
                end
            end

            // Fix, a normalized: the integer is fa >> 4 * (78 - exponent).
            P_FIX: begin
                c  <= 1'b0;
                ov <= 1'b0;
                if (d ? (xa > 10'sd73) : (xa > 10'sd72)) begin
                    // out of range by exponent
                    if (o == OP_FIX32)
                        fa <= {24'h0, d ? a0 : {a0[31:16], 16'h0}};
                    else
                        fa <= 56'd0;
                    c  <= 1'b1;
                    ov <= 1'b1;
                    sa <= 1'b0;                 // returned as it is
                    ps <= P_FIX2;
                end else if (xa >= 10'sd65) begin
                    if (d && xa == 10'sd73) begin
                        c  <= 1'b1;
                        ov <= 1'b1;
                    end
                    dn <= fx_dn;
                    ps <= P_FSH;
                end else begin
                    fa <= 56'd0;
                    ps <= P_FIX2;
                end
            end
            P_FSH: begin
                if (dn != 4'd0) begin
                    fa <= fa >> 4;
                    dn <= dn - 4'd1;
                end else if (!d && xa >= 10'sd71 &&
                             (sa ? (fa[31:0] > 32'h80000000) : (fa[31:0] > 32'h7FFFFFFF))) begin
                    // single, out of range by value
                    fa <= {24'h0, sa ? 32'h80000000 : 32'h0};
                    sa <= 1'b0;
                    c  <= 1'b1;
                    ov <= 1'b1;
                    ps <= P_FIX2;
                end else begin
                    if (sa) fa <= {24'h0, fx_neg};
                    sa <= 1'b0;
                    ps <= P_FIX2;
                end
            end
            // the 32-bit integer in fa[31:0]
            P_FIX2: begin
                if (o == OP_FIX16) begin
                    r   <= {fa[15:0], 48'h0};
                    lgt <= (fa[15:0] != 16'd0);
                    agt <= !fa[15] && (fa[15:0] != 16'd0);
                    eq  <= (fa[15:0] == 16'd0);
                    if (fa[31:0] != {{17{fa[15]}}, fa[14:0]}) begin
                        c  <= 1'b1;
                        ov <= 1'b1;
                    end
                end else begin
                    r   <= {fa[31:0], 32'h0};
                    lgt <= (fa[31:0] != 32'd0);
                    agt <= !fa[31] && (fa[31:0] != 32'd0);
                    eq  <= (fa[31:0] == 32'd0);
                end
                done <= 1'b1;
                ps   <= P_IDLE;
            end

            // Float: fa normalized from exponent 78.
            P_FLT: fin_real(pack(sa, xa[6:0], fa, d), X_NONE);

            default: ps <= P_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
