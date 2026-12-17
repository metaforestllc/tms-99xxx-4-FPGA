	IDT	'MS99BRD'
*
* ms99board.asm - the Macrostore test of sw/rtl/t_99ms.asm (decision 77,
* spec §6.10) for the board. Built as the boot ROM by board/cmoda7/build.sh's
* m99 step (x12nf); a BIOS boot entry with personality 4, device 3 (boot
* ROM) and MID mode 1 hands over to it. If MID mode is 0 it sets it pending
* at >7F40 and waits for a restart (tb_core: +nmi_at). Each logged word is
* printed with its address, "ok" or "FAIL" and the expected value, then a
* summary line; the failure count is left at >03F0. The design is Claude's.
* Console: the 9902 at >1700, polled.
*
* MODEL 99115A
* PLUSARGS +nmi_at=150000
* DUMP >03F0 2
* EXPECT >03F0 >0000
* EXPECT >03F2 >600D
*
	COPY	../core/regs.inc
TTY	EQU	>1700
	AORG	>FC00
START	LIMI	0
	LWPI	>0100
	CLR	R0
	LST	R0
	LI	R10,>0400		stack
	BL	@TTYINI
	LI	R1,MBAN
	BL	@PUTS
	LI	R12,>7F40
	STCR	R0,3
	SRL	R0,8
	MOV	R0,R8
	BL	@PHEX
	BL	@CRLF
	LI	R1,>0200		clear the logs
CL1	CLR	*R1+
	CI	R1,>0400
	JL	CL1
* Macrostore: R6 (>000C) = >0300, >1000 = >AAAA, the table and code at >0800
	LI	R1,>000C
	LI	R2,>0300
	BL	@PUT
	LI	R1,>1000
	LI	R2,>AAAA
	BL	@PUT
	LI	R12,>7F00
	LI	R1,>0800
	LDCR	R1,0
	LI	R12,>7F20
	LI	R2,MSB
	LI	R3,MSE-MSB
	SRL	R3,1
LD1	LDCR	*R2+,0
	DEC	R3
	JNE	LD1
	SRL	R8,1			MID mode 1?
	JOC	GO
	LI	R12,>7F40		no: set it pending; the restart applies it
	SBO	0
	LIMI	1
	IDLE
	JMP	$
* one word R2 at Macrostore R1
PUT	LI	R12,>7F00
	LDCR	R1,0
	LI	R12,>7F20
	LDCR	R2,0
	B	*R11
*
GO	LI	R1,>0180		level 2: WP >0180, PC L2
	MOV	R1,@>0008
	LI	R1,L2
	MOV	R1,@>000A
	LI	R1,>01C0		XOP 1: WP >01C0, PC BACK
	MOV	R1,@>0044
	LI	R1,BACK
	MOV	R1,@>0046
	LI	R1,>0280		level 2's log pointer (its R7)
	MOV	R1,@>018E
	LI	R1,>BEEF
	MOV	R1,@>0380
	LI	R9,>0200
	LIMI	2
* the load port reads back: entry 0, entry 1 (0), then the address
	LI	R12,>7F00
	LI	R1,>0800
	LDCR	R1,0
	LI	R12,>7F20
	STCR	R2,0
	STCR	R3,0
	LI	R12,>7F00
	STCR	R4,0
	S	@EH0,R2
	MOV	R2,*R9+
	MOV	R3,*R9+
	MOV	R4,*R9+
* entry 0; the handler sets EQ in R15
	LI	R1,>5A5A
	DATA	>0000
B1	STST	R2
	MOV	R2,*R9+
* entry 1 has no routine: the baseline trap
	DATA	>0100
C2
* entry 2 exits with >0382
	DATA	>0210
C3
* entry 3 meets a MID inside Macrostore
	DATA	>0303
C4
* entry 6: an emulated move through EVAD (>0E00, then a format 1 field word)
	LI	R1,>1111
	CLR	R2
	DATA	>0E00,>0081		R1 -> R2
	MOV	R2,*R9+
	LI	R3,>0380
	LI	R4,>0010
	DATA	>0E00,>0933,>0390	*R3+ -> @>0390(R4)
	MOV	R3,*R9+
	MOV	@>03A0,*R9+
	LI	R5,>03B0
	DATA	>0E00,>0D60,>0380	@>0380 -> *R5+
	MOV	R5,*R9+
	MOV	@>03B0,*R9+
* entry 7 from user mode: SBO, SBZ, an STCR in the control block
	LI	R1,>0102
	LST	R1
	DATA	>0F00
	XOP	R0,1			back to supervisor (BACK)
BACK	LWPI	>0100
	LI	R1,>3333
	MOV	R1,*R9+
* a bad second word: AM with a byte count of 2; >2000 (COC R0,R0) then runs
	DATA	>002A
C8	DATA	>2000
* XOP with ST11 = 1
	STST	R1
	ORI	R1,>0010
	LST	R1
	XOP	R0,1
C9	STST	R1
	ANDI	R1,>FFEF
	LST	R1
* LDS, then LDS LDD, before a MID (entry 4)
	DATA	>0780
D1	DATA	>0C01
	DATA	>0780
D2	DATA	>07C0
	DATA	>0C01
	LI	R1,>4444
	MOV	R1,*R9+
	LI	R1,>7777
	MOV	R1,*R9+
* ---------------- report
	LIMI	0
	LI	R4,GRPS
	LI	R6,EXPT
	CLR	R8			failures
RP0	MOV	*R4+,R5
	JEQ	RP4
	MOV	*R4+,R7
RP1	MOV	R5,R0
	BL	@PHEX
	LI	R1,MGT
	BL	@PUTS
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
	DEC	R7
	JNE	RP1
	JMP	RP0
RP4	MOV	R8,@>03F0
	LI	R0,>600D
	MOV	R0,@>03F2
	LI	R1,MPASS
	MOV	R8,R8
	JEQ	RP5
	LI	R1,MFAIL
RP5	BL	@PUTS
	IDLE
*
* level 2: saved PC, error register; clear it; return
L2	MOV	R14,*R7+
	LI	R12,>1FC0
	STCR	R1,0
	MOV	R1,*R7+
	CLR	R1
	LDCR	R1,0
	RTWP
*
EH0	DATA	H0-MSB+>0800
*
* ---------------- Macrostore image, loaded at >0800 ----------------
MSB	DATA	H0-MSB+>0800		0: >0000->00FF
	DATA	0			1: none
	DATA	H2-MSB+>0800		2
	DATA	H3-MSB+>0800		3
	DATA	H4-MSB+>0800		4
	DATA	0			5
	DATA	H6-MSB+>0800		6
	DATA	H7-MSB+>0800		7
	DATA	H8-MSB+>0800		8: bad second word
	DATA	H9-MSB+>0800		9: XOP with ST11 = 1
H0	MOV	R5,*R6+
	MOV	R13,*R6+
	MOV	R14,*R6+
	MOV	R15,*R6+
	MOV	R3,*R6+
	STST	R4
	MOV	R4,*R6+
	MOV	@>1000,*R6+		symbolic: Macrostore
	MOV	@2(R13),*R6+		the user's R1
	ORI	R15,>2000
	RTWP
H2	DATA	>0382
H3	DATA	>0F00
H4	MOV	R3,*R6+
	MOV	R2,*R6+
	LI	R1,>1000
	MOV	*R1,*R6+		R1 as a base register: Macrostore
	RTWP
H6	MOV	*R14+,R1		the field word
	DATA	>0101			EVAD R1
	STST	R0
	ANDI	R0,>A000
	MOV	*R8,*R7
	MOV	R0,R4
	ANDI	R4,>2000
	JEQ	H6A
	INCT	*R10
H6A	MOV	R0,R4
	ANDI	R4,>8000
	JNE	H6B
	INCT	*R9
H6B	MOV	R0,*R6+
	MOV	R7,*R6+
	MOV	R8,*R6+
	RTWP
H7	CLR	R1
	DATA	>1D01			SBO: no interrupt, no jump
	INC	R1
	CI	R1,>7777
	DATA	>1E01			SBZ: EQ 0, no interrupt: jump
	INCT	R1
	C	R1,R1
	DATA	>1E01			SBZ: EQ 1: no jump
	AI	R1,>0100
	MOV	R1,*R6+
	LI	R12,>7F00
	STCR	R2,0			privileged, from a user program
	MOV	R2,*R6+
	RTWP
H8	MOV	R5,*R6+
	MOV	R3,*R6+
	MOV	R14,*R6+
	RTWP
H9	MOV	R5,*R6+
	MOV	R14,*R6+
	RTWP
MSE
*
*
* ---------------- console (from t99board.asm)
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
* ---------------- data: the logs of t_99ms.asm and their expected values
GRPS	DATA	>0200,12,>0280,7,>0300,31,0
EXPT
	DATA	>0000,>0000,>0804,>F002,>1111,>0382,>BEEF,>03B2
	DATA	>BEEF,>3333,>4444,>7777,C2,>2000,C3,>2000
	DATA	C4,>2000,>0000,>0000,>0100,B1,>D002,>E000
	DATA	>9002,>AAAA,>5A5A,>8000,>0104,>0102,>A000,>03A0
	DATA	>0380,>0000,>03B0,>0380,>0101,>0804,>2000,>E022
	DATA	C8,>2C40,C9,>C000,D1,>AAAA,>0000,D2
	DATA	>AAAA,>0000
HEXD	TEXT	'0123456789ABCDEF'
MBAN	BYTE	>0D,>0A
	TEXT	'Macrostore board test, setup >'
	BYTE	0
MGT	TEXT	' >'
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
