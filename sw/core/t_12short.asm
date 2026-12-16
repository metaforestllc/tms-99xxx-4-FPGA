	IDT	'T12SHO'
* 990/12 short instructions (decision 66): STPC, LIM, MOVA, SRJ, ARJ,
* BLSK, TMB, TCMB, TSMB, and DINT/EINT holding off an illegal-opcode trap.
* Privileged, WP >0100; results from >0200 through R5.
* MODEL 12
* DUMP >0200 64
	COPY	regs.inc
STK	EQU	>0250			BLSK stack area
RAMB	EQU	>0260			bit string in RAM
HPC	EQU	>0270			handler: old PC
HERR	EQU	>0272			handler: error register
HCNT	EQU	>0274			handler: count
	AORG	>FC00
START	LI	R5,>0200
	CLR	@HCNT
* STPC: the address of the STPC itself
SP1	STPC	R7
	MOV	R7,*R5+			SP1
* LIM: the four low bits of the register
	LI	R1,>FFF3
	LIM	R1
	STST	R6
	MOV	R6,*R5+			mask 3
	CLR	R1
	LIM	R1
* MOVA: the source address to the destination, status from it
	LI	R2,6
	MOVA	@TABLE(R2),R7
	STST	R6
	MOV	R7,*R5+			TABLE+6
	MOV	R6,*R5+
	LI	R3,>1234
	MOVA	R3,R7			register: its workspace address
	MOV	R7,*R5+			>0106
	MOVA	@0,R7
	STST	R6
	MOV	R6,*R5+			EQ
	LI	R3,TABLE
	MOVA	*R3+,*R5+		TABLE, R3 += 2
	MOV	R3,*R5+
	LI	R3,>8000
	MOVA	@>0000(R3),R7
	STST	R6
	MOV	R6,*R5+			L> only
* SRJ: count 1, three times round
	CLR	R7
	LI	R6,3
SR1	INC	R7
	SRJ	SR1,1,R6
	MOV	R7,*R5+			3
	MOV	R6,*R5+			0
* SRJ: count from R0, through zero
	LI	R0,2
	CLR	R8
	LI	R6,5
SR2	INC	R8
	SRJ	SR2,0,R6
	MOV	R8,*R5+			3
	MOV	R6,*R5+			>FFFF
* SRJ from zero (sim990: jumps)
	CLR	R6
	SRJ	SR3,4,R6
	SETO	*R5+
SR3	MOV	R6,*R5+			>FFFC
* ARJ: to zero, and through zero
	CLR	R9
	LI	R6,>FFFC
AR1	INC	R9
	ARJ	AR1,2,R6
	MOV	R9,*R5+			2
	LI	R6,>FFFF
	ARJ	AR2,3,R6
	MOV	R6,*R5+			2, no jump
	LI	R6,>0010
	ARJ	AR2,15,R6
	SETO	*R5+
AR2	MOV	R6,*R5+			>001F
* BLSK: even stack pointer
	LI	R6,STK
	BLSK	R6,@SUB1
RET1	JMP	BK2
SUB1	MOV	R6,*R5+			STK-2
	MOV	*R6,*R5+		RET1
	B	@RET1
* BLSK: odd stack pointer, the bytes either side kept
BK2	LI	R1,>1111
	MOV	R1,@STK-6
	MOV	R1,@STK-4
	LI	R6,STK-3
	BLSK	R6,@SUB2
RET2	JMP	TM
SUB2	MOV	R6,*R5+			STK-5
	MOV	@STK-6,*R5+		>11xx
	MOV	@STK-4,*R5+		>xx11
	B	@RET2
* TMB, TCMB, TSMB
TM	TMB	@BITS,0
	STST	R6
	MOV	R6,*R5+			EQ
	TMB	@BITS,1
	STST	R6
	MOV	R6,*R5+			no EQ
	TMB	@BITS,15
	STST	R6
	MOV	R6,*R5+			EQ
	LI	R0,24
	TMB	@BITS
	STST	R6
	MOV	R6,*R5+			EQ: position from R0
	LI	R3,BITS
	TMB	*R3+,8
	MOV	R3,*R5+			BITS+1
	LI	R1,>4000
	TMB	R1,1
	STST	R6
	MOV	R6,*R5+			EQ
	LI	R1,>8421
	MOV	R1,@RAMB
	TSMB	@RAMB,2
	STST	R6
	MOV	R6,*R5+			no EQ
	TCMB	@RAMB,0
	STST	R6
	MOV	R6,*R5+			EQ
	TCMB	@RAMB,1
	TSMB	@RAMB,12
	MOV	@RAMB,*R5+		>2429
* DINT holds off the illegal-opcode trap; EINT lets it in after one
* more instruction
	LI	R1,>0180
	MOV	R1,@>0008
	LI	R1,HND
	MOV	R1,@>000A
	LIMI	2
	DINT
	DATA	>0000			illegal
	NOP
	MOV	@HCNT,*R5+		0
	EINT
	MOV	@HCNT,*R5+		0: one more instruction first
	MOV	@HCNT,*R5+		1
	MOV	@HPC,*R5+
	MOV	@HERR,*R5+
	LIMI	0
	IDLE
* level 2: record and clear the error register
HND	MOV	R14,@HPC
	LI	R12,>1FC0
	STCR	@HERR,0
	CLR	R1
	LDCR	R1,0
	INC	@HCNT
	RTWP
TABLE	DATA	1,2,3,4,5,6,7,8
BITS	DATA	>8421,>00FF
	AORG	>FFFC
	DATA	>0100,START
	END
