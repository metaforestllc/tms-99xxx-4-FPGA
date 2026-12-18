	IDT	'FP99ROM'
* fp99rom.asm - the 99115A's floating point against the 99110A's own
* Macrostore ROM (docs/99110a-macrorom.md "Still to check";
* sim/fp99rom.py runs it). Not a t_ test: it needs the case table and the
* ROM image that fp99rom.py puts in RAM, and the runner compares.
*
* Pass 1 (MID mode 0): copy the ROM image (main >1000->13FF) into
* Macrostore >0800->0BFF through the load port, the shim to >1100, and
* entry word >0804 (MID opcodes >02xx, such as >0210) to >1100; set MID
* mode 1 pending and wait for the restart (+nmi_at).
* Pass 2 (MID mode 1): each case of the table at >1410 runs twice from the
* same state: natively (the opcode in SLOT, in hardware) and through the
* ROM (>0210 in SLOT2 with the opcode in R4: the shim loads it into R5,
* as a Macrostore entry would, and branches to the ROM's handler). The
* results of both go to the table at >8000. The design is Claude's.
*
* Case, 10 words: OP OP2 ST A0 A1 B0 B1 C0 C1 pad
*   OP     the opcode, the operand field *R6 (source) or, for CR and MM,
*          OP2 the second word (*R6 source, *R7 destination); otherwise
*          OP2 is >1000 (JMP $+2, a no-op)
*   ST     the status before (bits 0-4; the rest 0)
*   A0 A1  the FPA (R0 R1); B0 B1 at *R6 (>0F00); C0 C1 at *R7 (>0F10)
* Result, 20 words: native R0 R1 ST >0F00 >0F02 >0F10 >0F12 >0F14 >0F16
*   pad, then the same ten for the ROM.
* The count is at >1400.
*
	COPY	../core/regs.inc
NCASE	EQU	>1400
CASES	EQU	>1410
RESULT	EQU	>8000
SRCB	EQU	>0F00
DSTB	EQU	>0F10
SLOT	EQU	>0F20
SLOT2	EQU	>0F30
	AORG	>FC00
START	LI	R12,>7F40
	CLR	R0
	STCR	R0,1
	MOVB	R0,R0
	JEQ	PASS1
	B	@PASS2
* ROM image to Macrostore >0800
PASS1	LI	R12,>7F00
	LI	R0,>0800
	LDCR	R0,0
	LI	R12,>7F20
	LI	R1,>1000
	LI	R2,512
LD1	LDCR	*R1+,0
	DEC	R2
	JNE	LD1
* the shim to >1100
	LI	R12,>7F00
	LI	R0,>1100
	LDCR	R0,0
	LI	R12,>7F20
	LI	R1,SHIM
	LI	R2,(SHIME-SHIM)/2
LD2	LDCR	*R1+,0
	DEC	R2
	JNE	LD2
* entry 2 (>0804) to the shim
	LI	R12,>7F00
	LI	R0,>0804
	LDCR	R0,0
	LI	R12,>7F20
	LI	R0,>1100
	LDCR	R0,0
	LI	R12,>7F40
	SBO	0
	LIMI	1			(the runner stops at an IDLE with mask 0)
	IDLE
	JMP	$-2
*
PASS2	LIMI	0
	LI	R0,>0210		SLOT2: >0210 OP2 B *R11
	MOV	R0,@SLOT2
	LI	R0,>045B		B *R11
	MOV	R0,@SLOT+4
	MOV	R0,@SLOT2+4
	LI	R9,CASES
	LI	R10,RESULT
	MOV	@NCASE,R15
	JEQ	DONE
CASE	MOV	*R9,@SLOT
	MOV	@2(R9),@SLOT+2
	MOV	@2(R9),@SLOT2+2
	BL	@SETUP
	BL	@SLOT
	STST	R8
	BL	@SAVE
	BL	@SETUP
	MOV	*R9,R4
	BL	@SLOT2
	STST	R8
	BL	@SAVE
	AI	R9,20
	DEC	R15
	JNE	CASE
DONE	LIMI	0
	IDLE
*
* SETUP: the FPA, the buffers, R6 R7, then the status last
SETUP	MOV	@6(R9),R0
	MOV	@8(R9),R1
	MOV	@10(R9),@SRCB
	MOV	@12(R9),@SRCB+2
	MOV	@14(R9),@DSTB
	MOV	@16(R9),@DSTB+2
	CLR	@DSTB+4
	CLR	@DSTB+6
	LI	R6,SRCB
	LI	R7,DSTB
	MOV	@4(R9),R3
	LST	R3
	B	*R11
* SAVE: R0 R1 R8 (the status) and the buffers to *R10+
SAVE	MOV	R0,*R10+
	MOV	R1,*R10+
	MOV	R8,*R10+
	MOV	@SRCB,*R10+
	MOV	@SRCB+2,*R10+
	MOV	@DSTB,*R10+
	MOV	@DSTB+2,*R10+
	MOV	@DSTB+4,*R10+
	MOV	@DSTB+6,*R10+
	CLR	*R10+
	B	*R11
*
* The shim, run in Macrostore at >1100: R5 = the caller's R4 (the
* floating-point opcode), then the ROM's handler for its group.
SHIM	MOV	@8(R13),R5
	CI	R5,>0C40
	JHE	SH6
	CI	R5,>0C00
	JHE	SH7
	B	@>0B1C			CR, MM
SH7	B	@>0B6E			>0C00->0C3F
SH6	B	@>0B80			>0C40->0DFF
SHIME	EQU	$
*
	AORG	>FFFC
	DATA	>0100,START
	END
