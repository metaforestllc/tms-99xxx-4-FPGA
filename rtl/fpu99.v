`timescale 1ns / 1ps
`default_nettype none
// fpu99.v - the 99115A's AR SR MR DR CRI CRE LR STR NEGR CR, bit for bit as the 99110A's
// Macrostore ROM computes them (decision 88, spec §6.9).
//
// The reference is sim/fp99model.py, Claude's step-for-step reading of the
// ROM (docs/macrorom.txt), which sim/fp99rom.py --model checks against the
// ROM itself running on the core. Addresses in the comments are the ROM's.
// The other floating-point instructions of the 99115A (CIR CER) give
// the ROM's results in fpu.v, and MM is the core's.
//
// Operands: a is the FPA (R0-R1), b the operand. r is R0-R1 after the
// instruction; the core writes both words (CRI too: the ROM's common exit
// at >09C6 stores R0 and R1). The status is the ROM's: L> if r is not 0,
// A> if it is not 0 and bit 0 is 0, EQ if it is 0; C and OV as the ROM
// sets them (overflow 1 1, underflow 0 1, out of range 1 1).
//
// What the ROM does differently from fpu.v (99110a-macrorom.md):
//   - add and subtract: an operand 6 or more digits below the other is
//     dropped; an FPA of 0 returns the operand as it is, unnormalized;
//     one guard digit, the last digit shifted out of the aligned operand;
//   - multiply: the operands are not normalized first;
//   - divide: two 32/16 divides and a correction (>096C-SA4), not a long
//     division;
//   - overflow and underflow leave whatever the registers hold;
//   - LR STR NEGR: the status from both words, not the fraction (a word
//     with a zero fraction but a sign or exponent is not EQ); NEGR of a
//     zero high word clears R1. C and OV are left to the core, which keeps
//     them for these three.
//
// op: 0 AR, 1 SR, 2 MR, 3 DR, 4 CRI, 5 CRE, 6 LR STR (r = b), 7 NEGR,
// 8 CR (a the source, b the destination: r is the aligned difference,
// not normalized, and only the status is used; >0830 to >088A).
// Timing (Claude's design): one digit of shift, one bit of multiply or
// divide per clock; at most about 140 clocks (an underflowing normalize).

module fpu99 (
    input  wire        clk,
    input  wire        rst,
    input  wire        start,
    input  wire [3:0]  op,
    input  wire [31:0] a,
    input  wire [31:0] b,
    output reg         done,            // one clock, with the result
    output reg  [31:0] r,
    output reg         lgt,
    output reg         agt,
    output reg         eq,
    output reg         c,
    output reg         ov
);

    localparam [3:0] P_IDLE = 4'd0, P_ALN = 4'd1, P_ADD = 4'd2, P_NRM = 4'd3,
                     P_MUL = 4'd4, P_DV1 = 4'd5, P_DV2 = 4'd6, P_DV3 = 4'd7,
                     P_DMUL = 4'd8, P_DFIN = 4'd9, P_FIX = 4'd10, P_FIX2 = 4'd11,
                     P_DIV = 4'd12;
    // P_ALN to P_FIX2 are used; 13-15 are not

    reg [3:0]  ps;
    reg [3:0]  o;
    reg        neg;                     // the FPA's sign (CRI CRE)
    reg [31:0] v;                       // R0-R1: the FPA's fraction, the sum
    reg [31:0] w;                       // R4-R5: the operand's fraction
    reg [3:0]  g;                       // the guard digit (R2 bits 0-3)
    reg [7:0]  x;                       // R3 or R6: sign and exponent
    reg [3:0]  k;                       // digits to shift
    reg        alnw;                    // P_ALN shifts w (else v)
    // multiply: mp = {product high, multiplier}
    reg [23:0] mc;                      // multiplicand
    reg [47:0] mp;
    reg [4:0]  cnt;
    // divide: {dh, dl} / dv, dh < dv
    reg [15:0] dv, dh, dl;
    reg [15:0] q3;                      // DR: the third quotient
    reg [1:0]  dstep;                   // DR: which divide (1-3)
    reg [47:0] fx;                      // CRI CRE: R0 R1 R2

    // status of a result r
    task fin;
        input [31:0] rv;
        input        cv;
        input        ovv;
        begin
            r    <= rv;
            lgt  <= (rv != 32'd0);
            agt  <= !rv[31] && (rv != 32'd0);
            eq   <= (rv == 32'd0);
            c    <= cv;
            ov   <= ovv;
            done <= 1'b1;
            ps   <= P_IDLE;
        end
    endtask

    // ---------------- set up ----------------
    wire        sub  = (op == 4'd1) || (op == 4'd8);
    wire        cr   = (op == 4'd8);
    wire [15:0] bs   = {b[31] ^ sub, b[30:16]};     // SR: the operand negated
    wire [31:0] fa   = {8'h00, a[23:0]};
    wire [31:0] fb   = {8'h00, b[23:0]};
    wire [31:0] sfa  = a[31] ? (32'd0 - fa) : fa;   // two's complement fractions
    wire [31:0] sfb  = bs[15] ? (32'd0 - fb) : fb;
    wire [7:0]  ed   = {1'b0, bs[14:8]} - {1'b0, a[30:24]};  // eb - ea
    // MR: ea + eb - 64; DR: ea - eb + 64; out of 0-127: overflow or underflow
    wire [8:0]  emd9 = (op == 4'd2) ? ({2'b0, a[30:24]} + {2'b0, b[30:24]} - 9'd64)
                                    : ({2'b0, a[30:24]} - {2'b0, b[30:24]} + 9'd64);
    wire        md_ov = !emd9[8] && emd9[7];        // 128..255
    wire        md_un = emd9[8];                    // below 0
    wire [7:0]  md_x  = {a[31] ^ b[31], emd9[6:0]};
    wire [6:0]  fxd   = 7'd74 - a[30:24];           // CRI CRE: digits right
    wire [3:0]  fxk   = (a[30:24] >= 7'd74) ? 4'd0 : fxd[3:0];

    // ---------------- add ----------------
    wire [31:0] s    = v + w;
    wire [35:0] sn   = 36'd0 - {s, g};              // >0AE6 on R0 R1 R2

    // ---------------- normalize ----------------
    wire        n_lo = (v[31:20] == 12'd0);         // R0 at most >000F

    // ---------------- multiply step ----------------
    wire [24:0] m_sum = {1'b0, mp[47:24]} + (mp[0] ? {1'b0, mc} : 25'd0);

    // ---------------- divide step ----------------
    wire [16:0] d_r2 = {dh, dl[15]};
    wire        d_ge = (d_r2 >= {1'b0, dv});
    wire [16:0] d_rn = d_ge ? (d_r2 - {1'b0, dv}) : d_r2;

    // ---------------- DR's correction ----------------
    wire [31:0] dcor = {12'h000, mp[31:12]};        // R0 * Q3, SLAM 4, >> 16
    wire [31:0] ddif = v - dcor;
    wire [31:0] dsh1 = (ddif[31:28] != 4'h0) ? {{4{ddif[31]}}, ddif[31:4]} : ddif;
    wire [31:0] dsh2 = {{4{dsh1[31]}}, dsh1[31:4]};

    // ---------------- CRI CRE ----------------
    wire [15:0] fx0 = fx[47:32], fx1 = fx[31:16], fx2 = fx[15:0];
    wire [15:0] cri_x = neg ? (16'd0 - fx2) : fx2;
    wire [31:0] cre_x = neg ? (32'd0 - {fx1, fx2}) : {fx1, fx2};

    /* verilator lint_off UNUSEDSIGNAL */
    wire unused = &{1'b0, fxd[6:4], mp[47:32], dsh2[31:24], d_rn[16], dsh1[3:0]};
    /* verilator lint_on UNUSEDSIGNAL */

    always @(posedge clk) begin
        done <= 1'b0;
        if (rst) begin
            ps  <= P_IDLE;
            r   <= 32'd0;
            lgt <= 1'b0;
            agt <= 1'b0;
            eq  <= 1'b0;
            c   <= 1'b0;
            ov  <= 1'b0;
        end else begin
            case (ps)
            P_IDLE: if (start) begin
                o   <= op;
                neg <= a[31];
                g   <= 4'h0;
                case (op)
                    4'd0, 4'd1, 4'd8: begin                 // AR >081E, SR >0814, CR
                        if (b[31:16] == 16'd0 && !cr)
                            fin(a, 1'b0, 1'b0);             // >08F2: the FPA as it is
                        else if (a[31:16] == 16'd0 && !cr)
                            fin({bs, b[15:0]}, 1'b0, 1'b0); // >0822: the operand as it is
                        else begin
                            x <= {1'b0, a[30:24]};
                            v <= sfa;
                            w <= sfb;
                            if (!ed[7] && ed >= 8'd6) begin         // >0858: FPA dropped
                                x <= {1'b0, bs[14:8]};
                                v <= 32'd0;
                                ps <= P_ADD;
                            end else if (ed[7] && ed <= 8'hFA) begin // operand dropped
                                w <= 32'd0;
                                ps <= P_ADD;
                            end else if (ed == 8'd0) begin
                                ps <= P_ADD;
                            end else if (ed[7]) begin                // >0866: the operand right
                                alnw <= 1'b1;
                                k    <= 4'd0 - ed[3:0];
                                ps   <= P_ALN;
                            end else begin                           // >0AD4: the FPA right
                                alnw <= 1'b0;
                                k    <= ed[3:0];
                                x    <= {1'b0, bs[14:8]};
                                ps   <= P_ALN;
                            end
                        end
                    end
                    4'd2, 4'd3: begin                       // MR >08F4, DR >0946
                        if (b[31:16] == 16'd0) begin
                            if (op == 4'd2)
                                fin(32'd0, 1'b0, 1'b0);
                            else
                                fin(a, 1'b1, 1'b1);         // >097C: the FPA as it is
                        end else if (a[31:16] == 16'd0)
                            fin(32'd0, 1'b0, 1'b0);         // >0A4C: zero
                        else if (md_ov)
                            fin(fa, 1'b1, 1'b1);            // >0A22
                        else if (md_un)
                            fin(fa, 1'b0, 1'b1);            // >09B0
                        else if (op == 4'd2) begin
                            x   <= md_x;
                            mc  <= a[23:0];
                            mp  <= {24'h0, b[23:0]};
                            cnt <= 5'd24;
                            ps  <= P_MUL;
                        end else begin
                            // >0952: FPA >= operand, the exponent one up
                            v  <= {fa[27:0], 4'h0};
                            w  <= {fb[23:0], 8'h00};
                            dv <= b[23:8];
                            x  <= (fa >= fb) ? md_x + 8'd1 : md_x;
                            if (fa >= fb && md_x[6:0] == 7'h7F)
                                fin(fa, 1'b1, 1'b1);        // >097C
                            else
                                ps <= P_DV1;
                        end
                    end
                    4'd6: fin(b, 1'b0, 1'b0);               // LR >08D2, STR >08D8
                    4'd7:                                   // NEGR >08E4
                        if (a[31:16] == 16'd0)
                            fin(32'd0, 1'b0, 1'b0);         // >09A6
                        else
                            fin({~a[31], a[30:0]}, 1'b0, 1'b0);
                    default: begin                          // CRI >09CE, CRE >09D2
                        if (a[31:16] == 16'd0 || a[30:24] < 7'd65)
                            fin(32'd0, 1'b0, 1'b0);
                        else begin
                            fx <= {8'h00, a[23:0], 16'h0000};
                            k  <= fxk;
                            ps <= P_FIX;
                        end
                    end
                endcase
            end

            // Align: one digit a clock, arithmetic; the digit shifted out
            // last is the guard digit.
            P_ALN: begin
                if (k != 4'd0) begin
                    if (alnw) begin
                        g <= w[3:0];
                        w <= {{4{w[31]}}, w[31:4]};
                    end else begin
                        g <= v[3:0];
                        v <= {{4{v[31]}}, v[31:4]};
                    end
                    k <= k - 4'd1;
                end else
                    ps <= P_ADD;
            end

            // >089C: the sum; negative: negated, the sign into the exponent;
            // a carry digit: one digit right (>0AD4).
            P_ADD: begin
                if (o == 4'd8)
                    fin(s, 1'b0, 1'b0);                 // CR: >088A, the status only
                else if (s == 32'd0)
                    fin(32'd0, 1'b0, 1'b0);
                else begin
                    if (s[31]) begin
                        x[7] <= 1'b1;
                        if (sn[35:28] != 8'h00) begin
                            g <= sn[7:4];
                            v <= {4'h0, sn[35:8]};
                            x[6:0] <= x[6:0] + 7'd1;
                            if (x[6:0] == 7'h7F)
                                fin({4'h0, sn[35:8]}, 1'b1, 1'b1);
                            else
                                ps <= P_NRM;
                        end else begin
                            g  <= sn[3:0];
                            v  <= sn[35:4];
                            ps <= P_NRM;
                        end
                    end else if (s[31:24] != 8'h00) begin
                        g <= s[3:0];
                        v <= {4'h0, s[31:4]};
                        x[6:0] <= x[6:0] + 7'd1;
                        if (x[6:0] == 7'h7F)
                            fin({4'h0, s[31:4]}, 1'b1, 1'b1);
                        else
                            ps <= P_NRM;
                    end else begin
                        v  <= s;
                        ps <= P_NRM;
                    end
                end
            end

            // >08B4: one digit left a clock, the guard digit first, then 0.
            P_NRM: begin
                if (n_lo) begin
                    if (x[6:0] == 7'd0)
                        fin(v, 1'b0, 1'b1);         // >09B0
                    else begin
                        x[6:0] <= x[6:0] - 7'd1;
                        v <= {v[27:0], g};
                        g <= 4'h0;
                    end
                end else
                    fin({x, v[23:0]}, 1'b0, 1'b0);  // >08CC, >09B4
            end

            // mc * mp[23:0], low bit first; also DR's R0 * Q3.
            P_MUL: begin
                if (cnt != 5'd0) begin
                    mp  <= {m_sum, mp[23:1]};
                    cnt <= cnt - 5'd1;
                end else if (o == 4'd2) begin
                    v  <= {8'h00, mp[47:24]};
                    g  <= mp[23:20];
                    ps <= P_NRM;
                end else
                    ps <= P_DFIN;
            end

            // DR >096C: DIV R4,R0 (R0 R1 / R4); on overflow R0 R1 stay.
            P_DV1: begin
                dstep <= 2'd1;
                dh    <= v[31:16];
                dl    <= v[15:0];
                cnt   <= 5'd16;
                ps    <= (dv > v[31:16]) ? P_DIV : P_DV2;
            end
            // DIV R4,R1 (R1 0 / R4): R1 R2
            P_DV2: begin
                dstep <= 2'd2;
                dh    <= v[15:0];
                dl    <= 16'h0000;
                cnt   <= 5'd16;
                ps    <= (dv > v[15:0]) ? P_DIV : P_DV3;
            end
            // DIV R4,R9 (R5 >> 4, 0 / R4); overflow ends the instruction
            P_DV3: begin
                dstep <= 2'd3;
                dh    <= {4'h0, w[15:4]};
                dl    <= 16'h0000;
                cnt   <= 5'd16;
                if (dv > {4'h0, w[15:4]})
                    ps <= P_DIV;
                else
                    fin(v, 1'b1, 1'b1);             // >097C
            end

            P_DMUL: begin
                mc  <= {8'h00, v[31:16]};
                mp  <= {24'h0, 8'h00, q3};
                cnt <= 5'd24;
                ps  <= P_MUL;
            end
            // the correction, then one or two digits right
            P_DFIN: fin({x, dsh2[23:0]}, 1'b0, 1'b0);

            // {dh, dl} / dv, restoring: the quotient into dl, the
            // remainder into dh.
            P_DIV: begin
                if (cnt != 5'd0) begin
                    dh  <= d_rn[15:0];
                    dl  <= {dl[14:0], d_ge};
                    cnt <= cnt - 5'd1;
                end else if (dstep == 2'd1) begin
                    v  <= {dl, dh};                 // R0 quotient, R1 remainder
                    ps <= P_DV2;
                end else if (dstep == 2'd2) begin
                    v[15:0] <= dl;                  // R1 quotient
                    ps <= P_DV3;
                end else begin
                    q3 <= dl;
                    ps <= P_DMUL;
                end
            end

            // Fix: R0 R1 R2 right a digit a clock.
            P_FIX: begin
                if (k != 4'd0) begin
                    fx <= {4'h0, fx[47:4]};
                    k  <= k - 4'd1;
                end else
                    ps <= P_FIX2;
            end
            P_FIX2: begin
                if (o == 4'd4) begin                        // CRI >0A0A
                    if (fx2[15] && fx2 != 16'h8000)
                        fin({cri_x, fx1}, 1'b1, 1'b1);
                    else if (fx0 == 16'd0 && fx1 == 16'd0)
                        fin({cri_x, fx2}, 1'b0, 1'b0);      // >0A48
                    else
                        fin({cri_x, 16'h0000}, 1'b1, 1'b1); // >0A20
                end else begin                              // CRE >0A24
                    if (fx1[15] && fx1 != 16'h8000)
                        fin(cre_x, 1'b1, 1'b1);             // >0A40
                    else
                        fin(cre_x, fx0 != 16'd0, fx0 != 16'd0);
                end
            end

            default: ps <= P_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
