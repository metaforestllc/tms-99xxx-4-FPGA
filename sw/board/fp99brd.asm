	IDT	'FP99BRD'
*
* fp99brd.asm - the 99115A's floating point (fpu.v, the 990/12's
* arithmetic, decision 89) against the 99110A's own Macrostore ROM, on
* the board: a report of where the two differ. A 99115A
* boot image for an entry with MID mode 1 and mapper 2 (none).
*
* It loads the ROM (docs/macrorom.bin, carried in the image) into
* Macrostore >0800->0BFF through the load port, a shim at >1100 and entry
* word >0804 (MID opcodes >02xx) to the shim, as sw/rtl/fp99rom.asm does.
* Then each case runs twice from the same state: natively (in hardware,
* fpu.v) and through the ROM (>0210 with the opcode in R4;
* the shim branches to the ROM's handler for it). The nine result words
* (R0 R1 ST, the source and destination buffers) are compared. It prints
* the first eight cases that differ and the counts (hex); OK if every
* case ran. Differences are expected (docs/99110a-macrorom.md); with
* sim/fp99brd.py's default cases there are >00DB.
* The design is Claude's.
*
* The cases come from sim/fp99brd.py (sw/board/fp99brd.inc). Make the
* image and a block-volume disk for the SD card:
*   python3 sim/fp99brd.py
*   tools/bootimg.py make sw/board/fp99brd.asm fp99brd.img
*   tools/bootimg.py disk fp99brd.img fp99brd.dsk
*
	AORG	>2000
HDR	DATA	>9915			magic
	DATA	HDR			load address
	DATA	(IEND-HDR)/2		length in words, header included
	DATA	MAINWP			WP
	DATA	ENTRY			PC
*
MAINWP	EQU	>0300
SRCB	EQU	>0F00			the operand buffers
DSTB	EQU	>0F10
SLOT	EQU	>0F20			opcode, second word, B *R11
SLOT2	EQU	>0F30			>0210, second word, B *R11
NATB	EQU	>0F40			results, 10 words each
ROMB	EQU	>0F60
TTY	EQU	>1700			9902
*
ENTRY	LIMI	0
	LI	R2,MHEAD
	BL	@PSTR
	LI	R12,>7F40		MID mode 1?
	CLR	R0
	STCR	R0,1
	MOVB	R0,R0
	JNE	LOADMS
	LI	R2,MNOMID
	BL	@PSTR
	B	@FAIL
* the ROM to Macrostore >0800
LOADMS	LI	R12,>7F00
	LI	R0,>0800
	LDCR	R0,0
	LI	R12,>7F20
	LI	R1,ROMIMG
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
*
	LI	R0,>0210		SLOT2: >0210 OP2 B *R11
	MOV	R0,@SLOT2
	LI	R0,>045B		B *R11
	MOV	R0,@SLOT+4
	MOV	R0,@SLOT2+4
	LI	R9,CASES
	MOV	@NCASE,R15
	CLR	R13			cases that differ
	CLR	R14			cases run
CASE	MOV	*R9,@SLOT
	MOV	@2(R9),@SLOT+2
	MOV	@2(R9),@SLOT2+2
	BL	@SETUP
	BL	@SLOT
	STST	R8
	LI	R10,NATB
	BL	@SAVE
	BL	@SETUP
	MOV	*R9,R4
	BL	@SLOT2
	STST	R8
	LI	R10,ROMB
	BL	@SAVE
	INC	R14
* compare the nine words
	LI	R2,NATB
	LI	R3,ROMB
	LI	R4,9
CMP1	C	*R2+,*R3+
	JNE	DIFF
	DEC	R4
	JNE	CMP1
	JMP	NEXT
DIFF	INC	R13
	CI	R13,8
	JH	NEXT
	BL	@PCASE
NEXT	AI	R9,20
	DEC	R15
	JNE	CASE
* the counts
	LI	R2,MCASES
	BL	@PSTR
	MOV	R14,R7
	BL	@PHEX
	LI	R2,MDIFF
	BL	@PSTR
	MOV	R13,R7
	BL	@PHEX
	LI	R2,MNL
	BL	@PSTR
	C	R14,@NCASE
	JNE	FAIL
	LI	R2,MALLOK
	JMP	DONE
FAIL	LI	R2,MFAIL
DONE	BL	@PSTR
	BL	@TXWAIT
	LIMI	0
	IDLE
	JMP	$-2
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
	B	*R11
*
* PCASE: one case that differs: opcode, ST, A, B, C; then native and ROM
* R0 R1 ST
PCASE	MOV	R11,R5
	LI	R2,MDCASE
	BL	@PSTR
	LI	R3,0
PC1	A	R3,R9			(R3: the byte offset into the case)
	MOV	*R9,R7
	S	R3,R9
	CI	R3,2
	JEQ	PC2			OP2 left out
	BL	@PHEX
PC2	INCT	R3
	CI	R3,18
	JL	PC1
	LI	R2,MNAT
	BL	@PSTR
	MOV	@NATB,R7
	BL	@PHEX
	MOV	@NATB+2,R7
	BL	@PHEX
	MOV	@NATB+4,R7
	BL	@PHEX
	LI	R2,MROM
	BL	@PSTR
	MOV	@ROMB,R7
	BL	@PHEX
	MOV	@ROMB+2,R7
	BL	@PHEX
	MOV	@ROMB+4,R7
	BL	@PHEX
	LI	R2,MNL
	BL	@PSTR
	B	*R5
*
* PSTR: print the bytes at R2 up to a zero byte
PSTR	LI	R12,TTY
PS1	MOVB	*R2+,R0
	JEQ	PSX
PW1	TB	22			XBRE: the transmit buffer is empty
	JNE	PW1
	LDCR	R0,8
	JMP	PS1
PSX	B	*R11
* TXWAIT: until the last character has gone
TXWAIT	LI	R12,TTY
TW1	TB	23			XSRE
	JNE	TW1
	B	*R11
* PHEX: print R7 as four hex digits and a space (uses R0 R1 R4 R12)
PHEX	LI	R12,TTY
	LI	R4,4
PH1	SRC	R7,12
	MOV	R7,R1
	ANDI	R1,>000F
	MOVB	@HEX(R1),R0
PW2	TB	22
	JNE	PW2
	LDCR	R0,8
	DEC	R4
	JNE	PH1
	LI	R0,>2000
PW3	TB	22
	JNE	PW3
	LDCR	R0,8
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
HEX	TEXT	'0123456789ABCDEF'
MHEAD	BYTE	>0D,>0A
	TEXT	'Floating point against the 99110A ROM'
	BYTE	>0D,>0A,0
MNOMID	TEXT	'MID mode 0: boot this image with MID mode 1'
	BYTE	>0D,>0A,0
MDCASE	TEXT	'differs: '
	BYTE	0
MNAT	TEXT	'/ hw '
	BYTE	0
MROM	TEXT	'/ ROM '
	BYTE	0
MCASES	TEXT	'cases '
	BYTE	0
MDIFF	TEXT	' differ '
	BYTE	0
MNL	BYTE	>0D,>0A,0
MALLOK	TEXT	'OK'
	BYTE	>0D,>0A,0
MFAIL	TEXT	'FAIL'
	BYTE	>0D,>0A,0
	EVEN
	COPY	fp99brd.inc
IEND	EQU	$
	END
