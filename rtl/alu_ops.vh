// alu_ops.vh - operation codes for alu.op.
// Included inside a module body (localparams are module-scoped, so no guard).

localparam [4:0]
    ALU_ADD  = 5'd0,   // d + s        A, AB, AI, INC (s=1), INCT (s=2)
    ALU_SUB  = 5'd1,   // d - s        S, SB, DEC (s=1), DECT (s=2)
    ALU_CMP  = 5'd2,   // s ? d        C, CB, CI (s = register, d = immediate)
    ALU_MOV  = 5'd3,   // s            MOV, MOVB, LI; flag test for LDCR/STCR
    ALU_SOC  = 5'd4,   // d | s        SOC, SOCB, ORI
    ALU_SZC  = 5'd5,   // d & ~s       SZC, SZCB
    ALU_AND  = 5'd6,   // d & s        ANDI
    ALU_XOR  = 5'd7,   // d ^ s        XOR
    ALU_COC  = 5'd8,   // EQ = (s & d) == s
    ALU_CZC  = 5'd9,   // EQ = (s & d) == 0
    ALU_NEG  = 5'd10,  // -s
    ALU_INV  = 5'd11,  // ~s
    ALU_ABS  = 5'd12,  // |s|, flags from the original s
    ALU_SWPB = 5'd13,  // bytes of s swapped, no flags
    ALU_CLR  = 5'd14,  // 0, no flags
    ALU_SETO = 5'd15,  // >FFFF, no flags
    ALU_SRA  = 5'd16,  // shifts operate on s by cnt (0 = 16)
    ALU_SRL  = 5'd17,
    ALU_SLA  = 5'd18,
    ALU_SRC  = 5'd19;
