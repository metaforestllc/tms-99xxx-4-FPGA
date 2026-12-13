	IDT	'TSHIFT'
* SRA SRL SLA SRC: every count from R0 (0 = 16) and from the opcode, over a
* table of values.
* DUMP >0200 400
	COPY	regs.inc
	AORG	>FC00
START	LI	R5,>0200
	LI	R4,VALS
VL	MOV	*R4+,R6			value
	CLR	R0
CL	MOV	R6,R1
	SRA	R1,0
	MOV	R6,R2
	SRL	R2,0
	MOV	R6,R3
	SLA	R3,0
	STST	R9
	MOV	R6,R7
	SRC	R7,0
	STST	R10
	MOV	R3,*R5+
	MOV	R9,*R5+
	MOV	R7,*R5+
	INC	R0
	CI	R0,16
	JL	CL
	CI	R4,VEND
	JL	VL
* counts in the opcode
	LI	R1,>8421
	SRA	R1,1
	SRA	R1,15
	LI	R1,>8421
	SRL	R1,4
	SLA	R1,3
	LI	R1,>4000
	SLA	R1,1
	SRC	R1,8
	SRC	R1,15
* R0 count with high bits set: only the low four bits count
	LI	R0,>FFF3
	LI	R1,>00F0
	SRL	R1,0
	LIMI	0
	IDLE
VALS	DATA	>0000,>0001,>8000,>FFFF,>4000,>C000,>8421,>7FFF,>AAAA,>5555
VEND
	AORG	>FFFC
	DATA	>0100,START
	END
