	IDT	'TX12DC'
* 990/12 personality decode (spec §6.7), RTL only: format VII opcodes
* are taken only at their exact codes (sim990 ignores bits 12-15), and
* LCS (>00A0) and EMD (>002D), which sim990 executes, take the
* illegal-opcode trap: there is no writable control store or
* microdiagnostic. The level-2 handler logs the saved PC and the error
* register (illegal opcode >2000, CPU ID 1) and clears it.
* MODEL 12
* DUMP >0200 24
* EXPECT >0200 X0	IDLE + 1: saved PC
* EXPECT >0202 >2001
* EXPECT >0204 X1	IDLE + >10 (sim990 also traps): saved PC
* EXPECT >0206 >2001
* EXPECT >0208 X2	RSET + 1: saved PC
* EXPECT >020A >2001
* EXPECT >020C X3	RTWP + 1: saved PC
* EXPECT >020E >2001
* EXPECT >0210 X4	CKON + 1: saved PC
* EXPECT >0212 >2001
* EXPECT >0214 X5	CKOF + 1: saved PC
* EXPECT >0216 >2001
* EXPECT >0218 X6	LREX + 1: saved PC
* EXPECT >021A >2001
* EXPECT >021C X7	LCS R1: saved PC
* EXPECT >021E >2001
* EXPECT >0220 X8	EMD: saved PC
* EXPECT >0222 >2001
* EXPECT >0224 >0000	nothing more
	COPY	../core/regs.inc
	AORG	>FC00
START	LI	R1,>0180		level 2 vector: WP >0180, PC ERRH
	MOV	R1,@>0008
	LI	R1,ERRH
	MOV	R1,@>000A
	LI	R1,>0200
	MOV	R1,@>018A		handler R5: log pointer
	LIMI	2
	DATA	>0341			IDLE + 1
X0	NOP
	DATA	>0350			IDLE + >10 (sim990 also traps)
X1	NOP
	DATA	>0361			RSET + 1
X2	NOP
	DATA	>0381			RTWP + 1
X3	NOP
	DATA	>03A1			CKON + 1
X4	NOP
	DATA	>03C1			CKOF + 1
X5	NOP
	DATA	>03E1			LREX + 1
X6	NOP
	DATA	>00A1			LCS R1
X7	NOP
	DATA	>002D			EMD
X8	NOP
	LIMI	0
	IDLE
ERRH	MOV	R14,*R5+
	LI	R12,>1FC0
	STCR	*R5+,0
	CLR	R1
	LDCR	R1,0
	RTWP
	AORG	>FFFC
	DATA	>0100,START
	END
