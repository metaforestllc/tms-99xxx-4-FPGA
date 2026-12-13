`timescale 1ns / 1ps
`default_nettype none
// alu.v - 16-bit ALU, shifter and status-flag logic (RTL 1, docs/rtl1-core-spec.md).
//
// Purely combinational. The core picks the operation, feeds the operands and
// writes back r and the flags selected by fmask.
//
// Bit numbering: Verilog [15:0], so Verilog bit 15 is TI bit 0 (the MSB).
//
// Flag vectors f and fmask are ST0-ST5 in order, i.e. they map onto ST[15:10]:
//   [5] L> (ST0)  [4] A> (ST1)  [3] EQ (ST2)  [2] C (ST3)  [1] OV (ST4)  [0] OP (ST5)
// fmask says which flags the operation writes; f bits outside fmask are 0.
//
// Byte operations (bop = 1; ADD, SUB, CMP, MOV, SOC, SZC only): the byte
// operands are in bits 15:8 (the left byte, TI bits 0-7). The low bytes of s
// and d are ignored and r[7:0] is 0; the core merges the byte into the word.
// Other operations ignore bop.
//
// Flag rules follow the 990/10-12 Assembly Language Reference per
// instruction, cross-checked against sim990 3.6.0 (simops.c): carry on
// subtraction means "no borrow" (d >= s); C and CB compare the source with the
// destination; CB sets OP from the source byte; NEG sets C when the result is
// 0; ABS sets L>/A>/EQ from the original operand, clears C and sets OV for
// >8000; SLA sets OV if the MSB changes at any step of the shift.

module alu (
    input  wire [4:0]  op,
    input  wire        bop,     // byte operation
    input  wire [15:0] s,       // source operand (shifts: the register value)
    input  wire [15:0] d,       // destination operand
    input  wire [3:0]  cnt,     // shift count, 0 = 16 (the core resolves the R0 case)
    output reg  [15:0] r,
    output reg  [5:0]  f,
    output reg  [5:0]  fmask
);

`include "alu_ops.vh"

    localparam FL = 5, FA = 4, FE = 3, FC = 2, FO = 1, FP = 0;

    // L>, A>, EQ of a value compared with zero.
    function [2:0] lae;
        input [15:0] v;
        begin
            lae = {|v, ~v[15] & |v, ~|v};
        end
    endfunction

    // Byte mode: work on the left byte with the right byte forced to 0, so the
    // word datapath produces byte carry (out of bit 15), byte overflow and
    // byte L>/A>/EQ directly.
    wire [15:0] sx = bop ? {s[15:8], 8'h00} : s;
    wire [15:0] dx = bop ? {d[15:8], 8'h00} : d;

    wire [16:0] sum  = {1'b0, dx} + {1'b0, sx};
    wire [16:0] diff = {1'b0, dx} - {1'b0, sx};   // diff[16] = borrow
    wire [16:0] negv = 17'd0 - {1'b0, s};         // negv[16] = 1 unless s = 0

    wire add_ov = (dx[15] == sx[15]) && (sum[15]  != dx[15]);
    wire sub_ov = (dx[15] != sx[15]) && (diff[15] != dx[15]);

    // Shifts. n = 1..16. The extra bit next to the value catches the last
    // bit shifted out (the carry).
    wire [4:0]         n     = (cnt == 4'd0) ? 5'd16 : {1'b0, cnt};
    wire signed [16:0] sra_t = $signed({s, 1'b0}) >>> n;   // [16:1] result, [0] carry
    wire [16:0]        srl_t = {s, 1'b0} >> n;             // [16:1] result, [0] carry
    wire [16:0]        sla_t = {1'b0, s} << n;             // [15:0] result, [16] carry
    wire [15:0]        src_t = (s >> n) | (s << (5'd16 - n));
    // SLA overflow: the MSB takes the values s[15], s[14], ..., s[15-n] (a 0
    // shifted in after s[0]); OV if they are not all equal.
    wire [16:0]        sla_m = 17'h1FFFF << (5'd16 - n);
    wire [16:0]        sla_w = {s, 1'b0} & sla_m;
    wire               sla_ov = (sla_w != 17'd0) && (sla_w != sla_m);

    always @(*) begin
        r     = 16'h0000;
        f     = 6'b000000;
        fmask = 6'b000000;
        case (op)
            ALU_ADD: begin
                r = sum[15:0];
                f[FC] = sum[16];
                f[FO] = add_ov;
                fmask = 6'b111110;
            end
            ALU_SUB: begin
                r = diff[15:0];
                f[FC] = ~diff[16];
                f[FO] = sub_ov;
                fmask = 6'b111110;
            end
            ALU_CMP: begin
                // r unused (0)
                f[FL] = sx > dx;
                f[FA] = $signed(sx) > $signed(dx);
                f[FE] = sx == dx;
                f[FP] = bop & ^sx[15:8];
                fmask = {5'b11100, bop};
            end
            ALU_MOV: begin
                r = sx;
                fmask = 6'b111000;
            end
            ALU_SOC: begin
                r = dx | sx;
                fmask = 6'b111000;
            end
            ALU_SZC: begin
                r = dx & ~sx;
                fmask = 6'b111000;
            end
            ALU_AND: begin
                r = d & s;
                fmask = 6'b111000;
            end
            ALU_XOR: begin
                r = d ^ s;
                fmask = 6'b111000;
            end
            ALU_COC: begin
                f[FE] = (s & d) == s;
                fmask = 6'b001000;
            end
            ALU_CZC: begin
                f[FE] = (s & d) == 16'h0000;
                fmask = 6'b001000;
            end
            ALU_NEG: begin
                r = negv[15:0];
                f[FC] = ~negv[16];
                f[FO] = s == 16'h8000;
                fmask = 6'b111110;
            end
            ALU_INV: begin
                r = ~s;
                fmask = 6'b111000;
            end
            ALU_ABS: begin
                r = s[15] ? negv[15:0] : s;
                f[FO] = s == 16'h8000;
                fmask = 6'b111110;          // C written as 0
            end
            ALU_SWPB: r = {s[7:0], s[15:8]};
            ALU_CLR:  r = 16'h0000;
            ALU_SETO: r = 16'hFFFF;
            ALU_SRA: begin
                r = sra_t[16:1];
                f[FC] = sra_t[0];
                fmask = 6'b111100;
            end
            ALU_SRL: begin
                r = srl_t[16:1];
                f[FC] = srl_t[0];
                fmask = 6'b111100;
            end
            ALU_SLA: begin
                r = sla_t[15:0];
                f[FC] = sla_t[16];
                f[FO] = sla_ov;
                fmask = 6'b111110;
            end
            ALU_SRC: begin
                r = src_t;
                f[FC] = src_t[15];          // the last bit rotated out lands in the MSB
                fmask = 6'b111100;
            end
            default: ;
        endcase

        // L> A> EQ: from the result, except CMP and COC/CZC (set above) and
        // ABS (from the original operand).
        if (op == ALU_ABS)
            f[FL:FE] = lae(s);
        else if (fmask[FL] && op != ALU_CMP)
            f[FL:FE] = lae(r);

        // Odd parity of the byte result for the byte forms.
        if (bop && (op == ALU_ADD || op == ALU_SUB || op == ALU_MOV ||
                    op == ALU_SOC || op == ALU_SZC)) begin
            f[FP] = ^r[15:8];
            fmask[FP] = 1'b1;
        end
    end

endmodule

`default_nettype wire
