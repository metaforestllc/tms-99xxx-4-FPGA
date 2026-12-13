`timescale 1ns / 1ps
`default_nettype none
// jcond.v - jump condition evaluation for the Format II jumps (RTL 1).
//
// cc is the opcode's condition field, inst[11:8] (TI bits 4-7): >1000 + cc<<8.
// st is ST0-ST5 in the same order as the ALU flag vector:
//   [5] L>  [4] A>  [3] EQ  [2] C  [1] OV  [0] OP
// Codes 13-15 are SBO, SBZ and TB, not jumps; they report not taken.
// Conditions per the 990/10-12 Assembly Language Reference jump table,
// cross-checked against sim990 3.6.0 (proc2op).

module jcond (
    input  wire [3:0] cc,
    input  wire [5:0] st,
    output reg        taken
);

    wire lgt = st[5];
    wire agt = st[4];
    wire eq  = st[3];
    wire c   = st[2];
    wire ov  = st[1];
    wire op  = st[0];

    always @(*) begin
        case (cc)
            4'h0: taken = 1'b1;             // JMP
            4'h1: taken = ~agt & ~eq;       // JLT
            4'h2: taken = ~lgt | eq;        // JLE
            4'h3: taken = eq;               // JEQ
            4'h4: taken = lgt | eq;         // JHE
            4'h5: taken = agt;              // JGT
            4'h6: taken = ~eq;              // JNE
            4'h7: taken = ~c;               // JNC
            4'h8: taken = c;                // JOC
            4'h9: taken = ~ov;              // JNO
            4'hA: taken = ~lgt & ~eq;       // JL
            4'hB: taken = lgt & ~eq;        // JH
            4'hC: taken = op;               // JOP
            default: taken = 1'b0;          // SBO, SBZ, TB
        endcase
    end

endmodule

`default_nettype wire
