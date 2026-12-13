	IDT	'TCTX'
* BLWP and RTWP (memory vector, register-direct vector, nested); XOP with
* several operand modes; X of one- and two-word instructions and of a jump.
* DUMP >0200 64
	COPY	regs.inc
	AORG	>FC00
START	LI	R5,>0200
* XOP vectors 1 and 15 in RAM
	LI	R1,>0180
	MOV	R1,@>0044
	LI	R1,XOPH
	MOV	R1,@>0046
	LI	R1,>01A0
	MOV	R1,@>007C
	LI	R1,XOPH
	MOV	R1,@>007E
	LI	R1,>1234
	LI	R2,>0203
	BLWP	@VEC1
	MOV	R1,*R5+
	LI	R8,>0160		register-direct vector in R8, R9
	LI	R9,SUB2
	BLWP	R8
	MOV	R1,*R5+
	XOP	@>0300,1
	XOP	*R5,15
	LI	R6,>0380
	XOP	*R6+,1
	XOP	R7,1
	MOV	R6,*R5+
* X
	X	@INC1			one-word instruction
	X	@LIR3			two-word: immediate follows the X
	DATA	>5A5A
	MOV	R3,*R5+
	X	@JMPI			jump through X: relative to the PC after the X
	DATA	0			skipped
	MOV	R1,*R5+
	LIMI	0
	IDLE
*
SUB1	MOV	@2(R13),R3		caller R1 (old WP + 2)
	INC	R3
	MOV	R3,@2(R13)
	BLWP	@VEC2			nested
	RTWP
SUB2	MOV	R13,R4
	MOV	R14,R5
	MOV	R15,R6
	RTWP
XOPH	MOV	R11,R1			operand address
	STST	R2			ST6 (X) set in the handler
	MOV	R15,R3
	RTWP
INC1	INC	R1
LIR3	LI	R3,0
JMPI	DATA	>1001			JMP over one word
VEC1	DATA	>0140,SUB1
VEC2	DATA	>0160,SUB2
	AORG	>FFFC
	DATA	>0100,START
	END
