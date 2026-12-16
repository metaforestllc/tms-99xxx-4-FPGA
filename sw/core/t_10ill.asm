	IDT	'T10ILL'
* The 990/10 personality (code 2): the set-B instructions of Asm Ref
* §3.5.3, BIND, DIVS, MPYS, LST and LWP, take the illegal-opcode error,
* as do the 990/12 opcodes (STPC, LIM). The level-2 handler records the
* saved PC and the error register (>2000, CPU ID >0000) and clears it.
* Set-A instructions around them run as usual: MPY, DIV, STST, STWP and
* the context switch.
* MODEL 10
* DUMP >0200 32
	COPY	regs.inc
	AORG	>FC00
START	LI	R1,>0180		level 2 vector: WP >0180, PC ERRH
	MOV	R1,@>0008
	LI	R1,ERRH
	MOV	R1,@>000A
	LI	R1,>0200
	MOV	R1,@>018A		handler R5: result pointer
	LIMI	2
	LI	R2,>1234
	LI	R3,>0003
	LI	R4,>0400
	DATA	>0141			BIND R1
	DATA	>0182			DIVS R2
	DATA	>01C2			MPYS R2
	DATA	>0083			LST R3
	DATA	>0094			LWP R4
	DATA	>0031			STPC R1
	DATA	>0071			LIM R1
	STST	R7			mask 2: LST R3 (mask 3) didn't run
	LIMI	0
	MOV	@>0180+10,R5		the handler's result pointer
	STWP	R6			still >0100: LWP didn't run
	MOV	R6,*R5+
	ANDI	R7,>000F
	MOV	R7,*R5+
	MOV	R2,R8			set A: MPY and DIV
	MPY	R3,R8			>0003 * >1234 = >0000369C
	MOV	R8,*R5+
	MOV	R9,*R5+
	DIV	R3,R8			back to >1234, remainder 0
	MOV	R8,*R5+
	MOV	R9,*R5+
	IDLE
*
ERRH	MOV	R14,*R5+
	LI	R12,>1FC0
	STCR	*R5+,0
	CLR	R1
	LDCR	R1,0
	RTWP
	AORG	>FFFC
	DATA	>0100,START
	END
