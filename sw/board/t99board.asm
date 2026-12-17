	IDT	'T99BRD'
*
* t99board.asm - a 99115A test program for the board (decision 69; spec
* §6.9). Built as the boot ROM by board/cmoda7/build.sh's t99 step, in
* place of boot10a: a BIOS boot entry with personality 4 hands over to it
* through the LOAD vector, as it would to boot10a. Also runs on tb_core
* (sim: rtl_expect.py with +pers=4). The design is Claude's.
*
* Each test leaves a word in RES; then every word is printed with its
* name, "ok" or "FAIL" and the expected value, and a summary line.
* The expected value of the LDD test follows the mapper setting at CRU
* >7F40 (decision 73): >CAFE with no mapper (the write lands at logical
* >0300), >0000 with the 10A mapper (it goes to physical >10300).
* Console: the 9902 at >1700, polled. Ends in IDLE with the mask at 0.
*
* MODEL 99115A
* DUMP >0200 24
* EXPECT >0222 >0000	no failures
*
	COPY	../core/regs.inc
*
RES	EQU	>0200		results, NT words
TRST	EQU	>0240		level-2 handler: its own ST
TRPC	EQU	>0242		saved PC
TRSV	EQU	>0244		saved ST
TRER	EQU	>0246		error register
XST	EQU	>0248		XOP routine: its ST
SETV	EQU	>024A		the setup field at >7F40
EXPR	EQU	>0260		expected values, copied from EXPT
MMD	EQU	>02C0		MM destination, 4 words
LDDA	EQU	>0300		LDD target
NT	EQU	17		number of tests
TTY	EQU	>1700
*
	AORG	>FC00
START	LIMI	0
	LWPI	>0100
	LI	R10,>0400		stack
	LI	R0,>0180		level 2: WP >0180, PC ERRH
	MOV	R0,@>0008
	LI	R0,ERRH
	MOV	R0,@>000A
	LI	R0,>01C0		XOP 1: WP >01C0, PC XOPH
	MOV	R0,@>0044
	LI	R0,XOPH
	MOV	R0,@>0046
	LI	R0,EXPT			expected values to RAM
	LI	R1,EXPR
	LI	R2,NT
CP1	MOV	*R0+,*R1+
	DEC	R2
	JNE	CP1
	BL	@TTYINI
	LI	R1,MBAN
	BL	@PUTS
	LI	R12,>7F40		the setup field
	STCR	R0,3
	SRL	R0,8
	MOV	R0,@SETV
	BL	@PHEX
	BL	@CRLF
	MOV	@SETV,R0		mapper none: LDD lands at logical >0300
	ANDI	R0,6
	CI	R0,4
	JNE	S1
	LI	R0,>CAFE
	MOV	R0,@EXPR+32
S1	LI	R5,RES
* 1, 2: metaregister (code 4 in bits 13-15) and error register (no CPU ID)
	LI	R12,>7FE0
	STCR	*R5+,0
	LI	R12,>1FC0
	STCR	*R5+,0
* 3, 4: LMF is a MID: level-2 trap, saved PC after the opcode, ILLOP
M1	DATA	>0320			LMF R0,0
	MOV	@TRPC,R0
	LI	R1,M1
	S	R1,R0
	MOV	R0,*R5+
	MOV	@TRER,*R5+
* 5, 6, 7: XOP with ST11 = 1 is a MID; the handler keeps ST6, clears ST9
	LI	R0,>0252
	LST	R0
X1	XOP	R3,1
	LIMI	0
	MOV	@TRPC,R0
	LI	R1,X1
	S	R1,R0
	MOV	R0,*R5+
	MOV	@TRST,*R5+
	MOV	@TRSV,*R5+
* 8: XOP with ST11 = 0 runs: ST6 set, ST7-ST11 cleared (ST9, ST10 set here)
	LI	R0,>0060
	LST	R0
	XOP	R3,1
	LIMI	0
	MOV	@XST,*R5+
* 9, 10: AM >0001FFFF + >00000001
	LI	R6,>0001
	LI	R7,>FFFF
	CLR	R8
	LI	R9,>0001
	AM	R6,R8,4
	MOV	R8,*R5+
	MOV	R9,*R5+
* 11-14: MM >FFFFFFFF squared
	SETO	@MMD
	SETO	@MMD+2
	DATA	>0302,>0820,ALL1,MMD
	LI	R0,MMD
	MOV	*R0+,*R5+
	MOV	*R0+,*R5+
	MOV	*R0+,*R5+
	MOV	*R0+,*R5+
* 15: CIR 5, AR 3.0, CRI: 8
	CIR	@FIVE
	AR	@F3
	CRI
	MOV	R0,*R5+
* 16: CR 1.0 against 2.0: L> only
	DATA	>0301,>0820,F1,F2
	STST	R0
	ANDI	R0,>F800
	MOV	R0,*R5+
* 17: map files 0 and 1 through the map-chip registers; LDD with mapping on
	LI	R1,MAPS
	LI	R12,>9F80
	LI	R2,6
MP1	LDCR	*R1+,11
	DEC	R2
	JNE	MP1
	LI	R12,>9F90
	LI	R2,6
MP2	LDCR	*R1+,11
	DEC	R2
	JNE	MP2
	CLR	@LDDA
	LI	R12,>1FA0
	SBO	3			mapping on
	LI	R1,>CAFE
	DATA	>07C0			LDD
	MOV	R1,@LDDA
	SBZ	3
	MOV	@LDDA,*R5+
* ---------------- report
	LI	R5,RES
	LI	R6,EXPR
	LI	R7,NAMES
	CLR	R8			failures
RP1	MOV	R7,R1
	BL	@PUTS
	AI	R7,6
	LI	R0,>3E00		'>'
	BL	@PUTC
	MOV	*R5,R0
	BL	@PHEX
	C	*R5+,*R6+
	JNE	RP2
	LI	R1,MOK
	BL	@PUTS
	JMP	RP3
RP2	INC	R8
	LI	R1,MBAD
	BL	@PUTS
	MOV	@-2(R6),R0
	BL	@PHEX
RP3	BL	@CRLF
	CI	R5,RES+NT+NT
	JL	RP1
	MOV	R8,*R5			the count, after the results
	LI	R1,MPASS
	MOV	R8,R8
	JEQ	RP4
	LI	R1,MFAIL
RP4	BL	@PUTS
	LIMI	0
	IDLE
*
* level 2: record and clear the error register
ERRH	STST	R2
	MOV	R2,@TRST
	MOV	R14,@TRPC
	MOV	R15,@TRSV
	LI	R12,>1FC0
	STCR	@TRER,0
	CLR	R1
	LDCR	R1,0
	RTWP
* XOP 1
XOPH	STST	R2
	MOV	R2,@XST
	RTWP
*
* ---------------- console (from bios.asm)
TTYINI	LI	R12,TTY
	SBO	31
	LI	R0,>8300
	LDCR	R0,8
	SBZ	13
	LI	R0,>002B
	LDCR	R0,0
	SBO	16
	SBO	32
	RT
PUTC	LI	R12,TTY
PC1	TB	22
	JNE	PC1
	LDCR	R0,8
	RT
PUTS	DECT	R10
	MOV	R11,*R10
PS1	MOVB	*R1+,R0
	JEQ	PS2
	BL	@PUTC
	JMP	PS1
PS2	MOV	*R10+,R11
	RT
CRLF	LI	R1,MCRLF
	B	@PUTS
PHEX	DECT	R10
	MOV	R11,*R10
	MOV	R0,R2
	LI	R3,4
PH1	MOV	R2,R1
	SRL	R1,12
	MOVB	@HEXD(R1),R0
	BL	@PUTC
	SLA	R2,4
	DEC	R3
	JNE	PH1
	MOV	*R10+,R11
	RT
*
* ---------------- data
FIVE	DATA	5
F3	DATA	>4130,>0000		3.0
F1	DATA	>4110,>0000		1.0
F2	DATA	>4120,>0000		2.0
ALL1	DATA	>FFFF,>FFFF
* map files 0 and 1: L1 B1 L2 B2 L3 B3; file 1 segment 1 is logical
* >0000->0FFF at physical >10000
MAPS	DATA	>0000,>0000,>0000,>0000,>0000,>0000
	DATA	>F001,>0800,>0000,>0000,>0000,>0000
EXPT	DATA	>8000,>0000,>0002,>2000,>0002,>0201,>0252,>0200
	DATA	>0002,>0000,>FFFF,>FFFE,>0000,>0001,>0008,>8000,>0000
NAMES	TEXT	' meta'
	BYTE	0
	TEXT	' err '
	BYTE	0
	TEXT	' MIDp'
	BYTE	0
	TEXT	' MIDe'
	BYTE	0
	TEXT	' X1p '
	BYTE	0
	TEXT	' X1st'
	BYTE	0
	TEXT	' X1sv'
	BYTE	0
	TEXT	' X0st'
	BYTE	0
	TEXT	' AMhi'
	BYTE	0
	TEXT	' AMlo'
	BYTE	0
	TEXT	' MM0 '
	BYTE	0
	TEXT	' MM1 '
	BYTE	0
	TEXT	' MM2 '
	BYTE	0
	TEXT	' MM3 '
	BYTE	0
	TEXT	' FP  '
	BYTE	0
	TEXT	' CR  '
	BYTE	0
	TEXT	' LDD '
	BYTE	0
HEXD	TEXT	'0123456789ABCDEF'
MBAN	BYTE	>0D,>0A
	TEXT	'99115A board test, setup >'
	BYTE	0
MOK	TEXT	' ok'
	BYTE	0
MBAD	TEXT	' FAIL, want >'
	BYTE	0
MPASS	TEXT	'PASS'
	BYTE	>0D,>0A,0
MFAIL	TEXT	'FAIL'
	BYTE	>0D,>0A,0
MCRLF	BYTE	>0D,>0A,0
*
	AORG	>FFFC
	DATA	>0100,START
	END
