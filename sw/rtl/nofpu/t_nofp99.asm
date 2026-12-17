	IDT	'TNOFP99'
* The core built with FPU = 0 (the T20 image option; spec §17.35), RTL
* only, run by `make rtl-nofpu` on tb_core with FPU = 0. Under the
* 99115A personality the floating-point opcodes take the illegal-opcode
* trap, the saved PC at the word after the opcode: AR R1, LR R1, STR R1,
* CRI, and CR (>0301), whose second word then runs as an instruction.
* On a 99105A these are MID opcodes too.
* XIT, which needs no FPU, stays a no-op, and AM, a 990/12 instruction
* that is not floating point, still runs. The level-2 handler logs the
* saved PC and the error register (illegal opcode >2000)
* and clears it.
* MODEL 99115A
* DUMP >0200 26
* EXPECT >0200 X0	AR R1
* EXPECT >0202 >2000
* EXPECT >0204 X1	LR R1
* EXPECT >0206 >2000
* EXPECT >0208 X2	STR R1
* EXPECT >020A >2000
* EXPECT >020C X3	CRI
* EXPECT >020E >2000
* EXPECT >0210 X5	CR
* EXPECT >0212 >2000
* EXPECT >0214 >0000	nothing more: XIT ran
* EXPECT >0230 >0002	AM: >0001FFFF + >00000001
* EXPECT >0232 >0000
	COPY	../../core/regs.inc
	AORG	>FC00
START	LI	R1,>0180		level 2 vector: WP >0180, PC ERRH
	MOV	R1,@>0008
	LI	R1,ERRH
	MOV	R1,@>000A
	LI	R1,>0200
	MOV	R1,@>018A		handler R5: log pointer
	LIMI	2
	DATA	>0C41			AR R1
X0	DATA	>0D81			LR R1
X1	DATA	>0DC1			STR R1
X2	DATA	>0C00			CRI
X3	DATA	>0C0E			XIT: a no-op
	DATA	>0301			CR
X5	DATA	>1000			its second word: JMP $+2
	LI	R6,>0001
	LI	R7,>FFFF
	CLR	R8
	LI	R9,>0001
	AM	R6,R8,4
	MOV	R8,@>0230
	MOV	R9,@>0232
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
