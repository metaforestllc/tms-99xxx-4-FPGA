	IDT	'TTRAP'
* Level-2 error traps with the mask at 15: user-mode privileged instruction
* (CKON, no operand words), user-mode CRU output and input at >1FC0/>1FE0,
* illegal opcode, arithmetic fault (ST10 set by a user-mode LST). The
* handler records the saved PC, saved ST and the error register, clears the
* error bits and returns. XOP 1 ends the user code (back to privileged).
* Avoids privileged instructions with operand words: sim990 stops those
* after the opcode (spec §13.4).
* DUMP >0200 64
	COPY	regs.inc
	AORG	>FC00
START	LI	R1,>0180		level 2 vector: WP >0180, PC ERRH
	MOV	R1,@>0008
	LI	R1,ERRH
	MOV	R1,@>000A
	LI	R1,>01A0		XOP 1 vector
	MOV	R1,@>0044
	LI	R1,FINISH
	MOV	R1,@>0046
	LI	R1,>0200
	MOV	R1,@>018A		handler R5: result pointer
* enter user mode at WP >0100, mask 15
	LWPI	>01C0
	LI	R13,>0100
	LI	R14,USER
	LI	R15,>010F		ST7 = 1 (user), mask 15
	RTWP
*
USER	CKON				privileged: violation
	LI	R12,>1FE0
	SBO	0			privileged CRU output: violation
	LI	R12,>1FC0
	TB	1			privileged CRU input (10A): violation, EQ kept
	DATA	>0000			illegal opcode
	LI	R1,>0420		ST10 + C... user LST loads ST0-5 and ST10
	LST	R1
	LI	R2,>7FFF
	INC	R2			overflow with ST10: arithmetic fault
	STST	R3
	XOP	@>0300,1		back to privileged mode
*
ERRH	MOV	R14,*R5+
	MOV	R15,*R5+
	LI	R12,>1FC0
	STCR	*R5+,0
	SBZ	4
	SBZ	11
	SBZ	13
	SBZ	14
	RTWP
*
FINISH	MOV	@>0106,@>0220		user R3 (ST after the fault)
	LIMI	0
	IDLE
	AORG	>FFFC
	DATA	>0100,START
	END
