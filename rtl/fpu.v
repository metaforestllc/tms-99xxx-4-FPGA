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
//
// rom: the 99115A's AR SR MR DR CRI CRE LR STR NEGR CR give the results of
// the 99110A's Macrostore ROM, bit for bit, computed here in hardware
// (decisions 88, 90; spec §6.9); the ROM is never run. The reference is
// sim/fp99model.py, Claude's step-for-step reading of the ROM
// (docs/macrorom.txt), which sim/fp99rom.py --model checks against the ROM
// running on the core; ROM addresses in the comments. With rom, op is
//   0 AR, 1 SR, 2 MR, 3 DR, 4 CRI, 5 CRE, 6 LR STR (r = b), 7 NEGR,
//   8 CR (a the source, b the destination; only the status is used),
// a and b are single precision in bits 63:32, and r is R0-R1 in 63:32 (the
// core writes both words, CRI too: the ROM's exit at >09C6 stores both).
// The status is the ROM's: L> if r is not 0, A> if it is not 0 and bit 0
// is 0, EQ if it is 0; C and OV as the ROM sets them (overflow 1 1,
// underflow 0 1, out of range 1 1; LR STR NEGR leave them to the core).
// Where the ROM differs from the 990/12 (99110a-macrorom.md):
//   - add, subtract, compare: an operand 6 or more digits below the other
//     is dropped; an FPA of 0 returns the operand as it is, unnormalized;
//     one guard digit, the last digit shifted out of the aligned operand;
//   - multiply: the operands are not normalized first;
//   - divide: two 32/16 divides and a correction (>096C->09A4);
//   - overflow and underflow leave whatever the registers hold;
//   - LR STR NEGR: the status from both words, not the fraction.
// The ROM path shares the multiply step (P_MUL: MR's 24 steps, DR's
// correction 16), the divide step (P_DIV: DR's three 32/16 divides, 16
// steps each) and the fix shift (P_FSH: CRI CRE) with the 990/12's.


module fpu (
    input  wire        clk,
    input  wire        rst,
    input  wire        start_i,
    input  wire [3:0]  op_i,
    input  wire        rom_i,           // the 99115A: the 99110A's results
    input  wire        dbl_i,
    input  wire [63:0] a_i,
    input  wire [63:0] b_i,
    output reg         done,            // one clock, with the result
    output reg  [63:0] r,
    output reg         lgt,
    output reg         agt,
    output reg         eq,
    output reg         c,
    output reg         ov
);

    // Launch stage (Claude's design, for 100 MHz): the core's operands and
    // op are taken into these registers with start, and the operation
    // begins on the next clock. One clock more per instruction; the core's
    // decode no longer reaches the first state's arithmetic.
    reg        start;
    reg  [3:0] op;
    reg        rom;
    reg        dbl;
    reg [63:0] a, b;
    always @(posedge clk) begin
        start <= start_i && !rst;
        if (start_i) begin
            op  <= op_i;
            rom <= rom_i;
            dbl <= dbl_i;
            a   <= a_i;
            b   <= b_i;
        end
    end

    localparam [3:0] OP_ADD = 4'd0, OP_SUB = 4'd1, OP_MUL = 4'd2, OP_DIV = 4'd3,
                     OP_FIX16 = 4'd4, OP_FIX32 = 4'd5, OP_FLT = 4'd6, OP_NEG = 4'd7,
                     OP_LOAD = 4'd8;          // 9: OP_STORE (the default)

    localparam [4:0] P_IDLE = 5'd0, P_ALN = 5'd1, P_ADD = 5'd2, P_NRM = 5'd3,
                     P_FIN = 5'd4, P_MUL = 5'd5, P_DIV = 5'd6, P_FIX = 5'd7,
                     P_FSH = 5'd8, P_FIX2 = 5'd9, P_FLT = 5'd10, P_MD = 5'd11,
                     P_ADD2 = 5'd24;
    // the ROM path
    localparam [4:0] R_ALN = 5'd12, R_ADD = 5'd13, R_NRM = 5'd14, R_MULX = 5'd15,
                     R_DV1 = 5'd16, R_DV1X = 5'd17, R_DV2 = 5'd18, R_DV2X = 5'd19,
                     R_DV3 = 5'd20, R_DV3X = 5'd21, R_DMULX = 5'd22, R_FIX2 = 5'd23;

    localparam [1:0] X_NONE = 2'd0, X_UNF = 2'd1, X_OVF = 2'd2;

    reg [4:0]  ps, pnext;
    reg [3:0]  o;
    reg        d;
    reg [31:0] a0;                      // a[47:16] as given (CRE, CDE out of range)
    reg        sa, sb;
    reg signed [9:0] xa, xb;
    reg [55:0] fa, fb;
    reg        nb;                      // P_NRM also normalizes fb
    reg [63:0] wa, wb;                  // add: carry digit, fraction, guard digit
    reg        alnb;                    // P_ALN shifts wb (else wa)
    reg [63:0] aw;                      // P_ADD2: the sum or difference
    reg        aws;                     // P_ADD2: its sign
    reg        awz;                     // P_ADD2: equal magnitudes, opposite signs
    reg [3:0]  dn;                      // digit count
    reg [5:0]  cnt;                     // multiply/divide step
    reg [56:0] hi;                      // multiply: high part
    reg [59:0] rr;                      // divide: remainder
    reg [59:0] dd;                      // divide: divisor (or divisor * 16)
    // the ROM path (the ROM's registers in the comments)
    reg        rm;                      // this operation is the ROM path's
    reg        neg;                     // the FPA's sign (CRI CRE)
    reg [31:0] rv0;                     // R0-R1: the FPA's fraction, the sum
    reg [31:0] w;                       // R4-R5: the operand's fraction
    reg [3:0]  g;                       // the guard digit (R2 bits 0-3)
    reg [7:0]  rx;                      // R3 or R6: sign and exponent
    reg [3:0]  k;                       // digits to align by
    reg        alnw;                    // R_ALN shifts w (else rv0)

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

    // ---------------- the ROM path ----------------
    task fin99;                         // a result and the ROM's status
        input [31:0] rv;
        input        cv;
        input        ovv;
        begin
            r    <= {rv, 32'h0};
            lgt  <= (rv != 32'd0);
            agt  <= !rv[31] && (rv != 32'd0);
            eq   <= (rv == 32'd0);
            c    <= cv;
            ov   <= ovv;
            done <= 1'b1;
            ps   <= P_IDLE;
        end
    endtask

    wire [31:0] ra   = a[63:32];
    wire [31:0] rb   = b[63:32];
    wire        r_cr = (op == 4'd8);
    wire        r_sb = (op == 4'd1) || r_cr;            // SR CR: the operand negated
    wire [15:0] rbs  = {rb[31] ^ r_sb, rb[30:16]};
    wire [31:0] raf  = {8'h00, ra[23:0]};
    wire [31:0] rbf  = {8'h00, rb[23:0]};
    wire [31:0] sraf = ra[31] ? (32'd0 - raf) : raf;    // two's complement fractions
    wire [31:0] srbf = rbs[15] ? (32'd0 - rbf) : rbf;
    wire [7:0]  ed   = {1'b0, rbs[14:8]} - {1'b0, ra[30:24]};   // eb - ea
    // MR: ea + eb - 64; DR: ea - eb + 64; out of 0-127: overflow or underflow
    wire [8:0]  emd9 = (op == 4'd2) ? ({2'b0, ra[30:24]} + {2'b0, rb[30:24]} - 9'd64)
                                    : ({2'b0, ra[30:24]} - {2'b0, rb[30:24]} + 9'd64);
    wire        md_ov = !emd9[8] && emd9[7];            // 128..255
    wire        md_un = emd9[8];                        // below 0
    wire [7:0]  md_x  = {ra[31] ^ rb[31], emd9[6:0]};
    wire [6:0]  fxd   = 7'd74 - ra[30:24];              // CRI CRE: digits right
    wire [3:0]  fxk   = (ra[30:24] >= 7'd74) ? 4'd0 : fxd[3:0];
    wire [31:0] rs    = rv0 + w;                          // the sum
    wire [35:0] rsn   = 36'd0 - {rs, g};                // >0AE6 on R0 R1 R2
    wire        n_lo  = (rv0[31:20] == 12'd0);            // R0 at most >000F
    wire [15:0] rdv   = dd[31:16];                      // DR: the divisor, R4
    // DR's correction: R0 * Q3 (16 steps: {hi[15:0], fb[55:40]}), SLAM 4, >> 16
    wire [31:0] ddif  = rv0 - {12'h000, hi[15:0], fb[55:52]};
    wire [31:0] dsh1  = (ddif[31:28] != 4'h0) ? {{4{ddif[31]}}, ddif[31:4]} : ddif;
    wire [31:0] dsh2  = {{4{dsh1[31]}}, dsh1[31:4]};
    // CRI CRE: R0 R1 R2 in fa[47:0]
    wire [15:0] fx0 = fa[47:32], fx1 = fa[31:16], fx2 = fa[15:0];
    wire [15:0] cri_x = neg ? (16'd0 - fx2) : fx2;
    wire [31:0] cre_x = neg ? (32'd0 - {fx1, fx2}) : {fx1, fx2};

    /* verilator lint_off UNUSEDSIGNAL */
    wire r_unused = &{1'b0, fxd[6:4], dsh2[31:24], dsh1[3:0]};
    /* verilator lint_on UNUSEDSIGNAL */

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
            P_IDLE: if (start && rom) begin
                rm  <= 1'b1;
                o   <= op;
                d   <= 1'b0;
                neg <= ra[31];
                g   <= 4'h0;
                case (op)
                    4'd0, 4'd1, 4'd8: begin                 // AR >081E, SR >0814, CR
                        if (rb[31:16] == 16'd0 && !r_cr)
                            fin99(ra, 1'b0, 1'b0);          // >08F2: the FPA as it is
                        else if (ra[31:16] == 16'd0 && !r_cr)
                            fin99({rbs, rb[15:0]}, 1'b0, 1'b0);  // >0822: the operand
                        else begin
                            rx <= {1'b0, ra[30:24]};
                            rv0 <= sraf;
                            w <= srbf;
                            if (!ed[7] && ed >= 8'd6) begin         // >0858: FPA dropped
                                rx  <= {1'b0, rbs[14:8]};
                                rv0  <= 32'd0;
                                ps <= R_ADD;
                            end else if (ed[7] && ed <= 8'hFA) begin // operand dropped
                                w  <= 32'd0;
                                ps <= R_ADD;
                            end else if (ed == 8'd0) begin
                                ps <= R_ADD;
                            end else if (ed[7]) begin                // >0866: the operand right
                                alnw <= 1'b1;
                                k    <= 4'd0 - ed[3:0];
                                ps   <= R_ALN;
                            end else begin                           // >0AD4: the FPA right
                                alnw <= 1'b0;
                                k    <= ed[3:0];
                                rx    <= {1'b0, rbs[14:8]};
                                ps   <= R_ALN;
                            end
                        end
                    end
                    4'd2, 4'd3: begin                       // MR >08F4, DR >0946
                        if (rb[31:16] == 16'd0) begin
                            if (op == 4'd2)
                                fin99(32'd0, 1'b0, 1'b0);
                            else
                                fin99(ra, 1'b1, 1'b1);      // >097C: the FPA as it is
                        end else if (ra[31:16] == 16'd0)
                            fin99(32'd0, 1'b0, 1'b0);       // >0A4C: zero
                        else if (md_ov)
                            fin99(raf, 1'b1, 1'b1);         // >0A22
                        else if (md_un)
                            fin99(raf, 1'b0, 1'b1);         // >09B0
                        else if (op == 4'd2) begin          // 24 rx 24 in P_MUL
                            rx     <= md_x;
                            fa    <= {32'h0, ra[23:0]};
                            fb    <= {32'h0, rb[23:0]};
                            hi    <= 57'd0;
                            cnt   <= 6'd24;
                            pnext <= R_MULX;
                            ps    <= P_MUL;
                        end else begin
                            rv0  <= {raf[27:0], 4'h0};
                            w  <= {rbf[23:0], 8'h00};
                            dd <= {28'h0, rb[23:8], 16'h0};
                            rx  <= (raf >= rbf) ? md_x + 8'd1 : md_x;
                            if (raf >= rbf && md_x[6:0] == 7'h7F)
                                fin99(raf, 1'b1, 1'b1);     // >097C
                            else
                                ps <= R_DV1;
                        end
                    end
                    4'd6: fin99(rb, 1'b0, 1'b0);            // LR >08D2, STR >08D8
                    4'd7:                                   // NEGR >08E4
                        if (ra[31:16] == 16'd0)
                            fin99(32'd0, 1'b0, 1'b0);       // >09A6
                        else
                            fin99({~ra[31], ra[30:0]}, 1'b0, 1'b0);
                    default: begin                          // CRI >09CE, CRE >09D2
                        if (ra[31:16] == 16'd0 || ra[30:24] < 7'd65)
                            fin99(32'd0, 1'b0, 1'b0);
                        else begin                          // R0 R1 R2 right in P_FSH
                            fa <= {8'h00, 8'h00, ra[23:0], 16'h0000};
                            dn <= fxk;
                            ps <= P_FSH;
                        end
                    end
                endcase
            end else if (start) begin
                rm  <= 1'b0;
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

            // Add or subtract the aligned fractions (registered for 100 MHz;
            // P_ADD2 normalizes).
            P_ADD: begin
                aw  <= a_w;
                aws <= a_s;
                awz <= !a_same && (wa == wb);
                ps  <= P_ADD2;
            end
            P_ADD2: begin
                sa <= aws;
                if (awz) begin
                    xa <= 10'sd0;  fa <= 56'd0;  sa <= 1'b0;   // true zero
                    ps <= P_FIN;
                end else if (aw[63:60] != 4'h0) begin
                    // carry out: one digit right
                    fa <= aw[63:8] & fmask;
                    xa <= xa + 10'sd1;
                    if (xa == 10'sd127)
                        sa <= 1'b0;             // sim990: + on overflow
                    ps <= P_FIN;
                end else if (aw == 64'd0) begin
                    xa <= 10'sd0;  fa <= 56'd0;  sa <= 1'b0;
                    ps <= P_FIN;
                end else if (aw[59:56] != 4'h0) begin
                    fa <= aw[59:4] & fmask;    // the guard digit dropped
                    ps <= P_FIN;
                end else begin
                    fa    <= aw[55:0] & fmask; // the guard digit kept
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
                end else if (rm) begin
                    ps <= pnext;                // the product in {hi, fb} (ROM path)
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
                end else if (rm) begin
                    ps <= pnext;                // quotient fb, remainder rr (ROM path)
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
                end else if (rm) begin
                    ps <= R_FIX2;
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

            // ---------------- the ROM path ----------------
            // Align: one digit a clock, arithmetic; the digit shifted out
            // last is the guard digit.
            R_ALN: begin
                if (k != 4'd0) begin
                    if (alnw) begin
                        g <= w[3:0];
                        w <= {{4{w[31]}}, w[31:4]};
                    end else begin
                        g <= rv0[3:0];
                        rv0 <= {{4{rv0[31]}}, rv0[31:4]};
                    end
                    k <= k - 4'd1;
                end else
                    ps <= R_ADD;
            end

            // >089C: the sum; negative: negated, the sign into the exponent;
            // a carry digit: one digit right (>0AD4).
            R_ADD: begin
                if (o == 4'd8)
                    fin99(rs, 1'b0, 1'b0);              // CR: >088A, the status only
                else if (rs == 32'd0)
                    fin99(32'd0, 1'b0, 1'b0);
                else if (rs[31]) begin
                    rx[7] <= 1'b1;
                    if (rsn[35:28] != 8'h00) begin
                        g      <= rsn[7:4];
                        rv0      <= {4'h0, rsn[35:8]};
                        rx[6:0] <= rx[6:0] + 7'd1;
                        if (rx[6:0] == 7'h7F)
                            fin99({4'h0, rsn[35:8]}, 1'b1, 1'b1);
                        else
                            ps <= R_NRM;
                    end else begin
                        g  <= rsn[3:0];
                        rv0  <= rsn[35:4];
                        ps <= R_NRM;
                    end
                end else if (rs[31:24] != 8'h00) begin
                    g      <= rs[3:0];
                    rv0      <= {4'h0, rs[31:4]};
                    rx[6:0] <= rx[6:0] + 7'd1;
                    if (rx[6:0] == 7'h7F)
                        fin99({4'h0, rs[31:4]}, 1'b1, 1'b1);
                    else
                        ps <= R_NRM;
                end else begin
                    rv0  <= rs;
                    ps <= R_NRM;
                end
            end

            // >08B4: one digit left a clock, the guard digit first, then 0.
            R_NRM: begin
                if (n_lo) begin
                    if (rx[6:0] == 7'd0)
                        fin99(rv0, 1'b0, 1'b1);       // >09B0
                    else begin
                        rx[6:0] <= rx[6:0] - 7'd1;
                        rv0 <= {rv0[27:0], g};
                        g <= 4'h0;
                    end
                end else
                    fin99({rx, rv0[23:0]}, 1'b0, 1'b0);    // >08CC, >09B4
            end

            // MR: after 24 steps the product is {hi[23:0], fb[55:32]}
            R_MULX: begin
                rv0  <= {8'h00, hi[23:0]};
                g  <= fb[55:52];
                ps <= R_NRM;
            end

            // DR >096C: DIV R4,R0 (R0 R1 / R4); on overflow R0 R1 stay.
            // Each divide: P_DIV, 16 steps, {dh, dl} in rr, R4 * 65536 in dd.
            R_DV1: begin
                rr    <= {28'h0, rv0};
                cnt   <= 6'd16;
                pnext <= R_DV1X;
                ps    <= (rdv > rv0[31:16]) ? P_DIV : R_DV2;
            end
            R_DV1X: begin
                rv0  <= {fb[15:0], rr[31:16]};        // R0 quotient, R1 remainder
                ps <= R_DV2;
            end
            // DIV R4,R1 (R1 0 / R4): R1 R2
            R_DV2: begin
                rr    <= {28'h0, rv0[15:0], 16'h0};
                cnt   <= 6'd16;
                pnext <= R_DV2X;
                ps    <= (rdv > rv0[15:0]) ? P_DIV : R_DV3;
            end
            R_DV2X: begin
                rv0[15:0] <= fb[15:0];                // R1 quotient
                ps      <= R_DV3;
            end
            // DIV R4,R9 (R5 >> 4, 0 / R4); overflow ends the instruction
            R_DV3: begin
                rr    <= {28'h0, 4'h0, w[15:4], 16'h0};
                cnt   <= 6'd16;
                pnext <= R_DV3X;
                if (rdv > {4'h0, w[15:4]})
                    ps <= P_DIV;
                else
                    fin99(rv0, 1'b1, 1'b1);           // >097C
            end
            // MPY R0,R9: 16 rx 16 in P_MUL
            R_DV3X: begin
                fa    <= {40'h0, rv0[31:16]};
                fb    <= {40'h0, fb[15:0]};
                hi    <= 57'd0;
                cnt   <= 6'd16;
                pnext <= R_DMULX;
                ps    <= P_MUL;
            end
            // the correction, then one or two digits right
            R_DMULX: fin99({rx, dsh2[23:0]}, 1'b0, 1'b0);

            // CRI >0A0A, CRE >0A24: R0 R1 R2 shifted, in fa[47:0]
            R_FIX2: begin
                if (o == 4'd4) begin
                    if (fx2[15] && fx2 != 16'h8000)
                        fin99({cri_x, fx1}, 1'b1, 1'b1);
                    else if (fx0 == 16'd0 && fx1 == 16'd0)
                        fin99({cri_x, fx2}, 1'b0, 1'b0);     // >0A48
                    else
                        fin99({cri_x, 16'h0000}, 1'b1, 1'b1); // >0A20
                end else begin
                    if (fx1[15] && fx1 != 16'h8000)
                        fin99(cre_x, 1'b1, 1'b1);            // >0A40
                    else
                        fin99(cre_x, fx0 != 16'd0, fx0 != 16'd0);
                end
            end

            default: ps <= P_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
