	IDT	'MIDDEV'
*
* middev.asm - the MID development exercise (decisions 77, 83, 85, 87;
* docs/mid-development.md). A 99115A boot image that develops a new
* instruction, CRC16 (opcode >0040), the way decision 87 describes, and
* then checks the decision 85 modes. Boot it from a 99115A entry with
* MID 0 and mapper 1 (no options: the image sets them).
*
* CRC16: user R0 = CRC-16/CCITT of the R2 bytes at R1, starting from R0;
* R1 ends past the buffer, R2 at 0. The body, CRCM, uses only the entry
* contract of Macrostore (R13-R15 the caller's WP PC ST, main memory
* through the base registers R6 and R13) and no absolute address, so the
* same words run in both places:
*   pass 1, MID mode 0: the opcode takes the level-2 ILLOP trap; the
*     handler checks the opcode, clears the error and branches to CRCM in
*     main memory, which returns with RTWP;
*   the image loads CRCM into Macrostore at >1000 through the load port
*     (>7F00 address, >7F20 data), reads it back, puts >1000 in the entry
*     table word >0800, sets MID mode 1 pending, points the LOAD vector at
*     itself and waits for LOAD (the board's button 1; tb_core +nmi_at):
*     a restart applies the pending mode, and LREX doesn't restart a
*     99115A (conflict 10);
*   pass 2, MID mode 1: the same opcode enters CRCM in Macrostore, from
*     the supervisor and from a user program whose buffer is on a page
*     the TIM99610 maps elsewhere (Macrostore reaches it through the
*     caller's map). Then decision 85: a user MOV *R1+,*R2+ to a
*     write-protected page restarts at the MOV with R1 and R2 as before
*     the handler unprotects the page, and runs again; the mapped
*     supervisor reads >9000 through frame 5.
* It prints one line a check (value, ok or FAIL, what it is) and OK or
* FAIL. Results at >0400, the pass count at >03F4. The design is Claude's.
*
* Make the image and a block-volume disk for the SD card:
*   tools/bootimg.py make sw/board/middev.asm middev.img
*   tools/bootimg.py disk middev.img middev.dsk
*
	AORG	>2000
HDR	DATA	>9915			magic
	DATA	HDR			load address
	DATA	(IEND-HDR)/2		length in words, header included
	DATA	MAINWP			WP
	DATA	ENTRY			PC
*
CRC16	EQU	>0040			the new opcode (MID, entry word >0800)
MSADR	EQU	>1000			CRCM's place in Macrostore
MAINWP	EQU	>0300			workspaces (page 0: identity in every map)
L2WP	EQU	>0380
USERWP	EQU	>0340
LOGP	EQU	>03F0			result pointer
NEXT	EQU	>03F2			where level 2 goes on after a PRIVOP
NTRAP	EQU	>03F4			level-2 entries for CRC16
RES	EQU	>0400			results
TTY	EQU	>1700			9902
*
ENTRY	LIMI	0
	LI	R0,L2WP			level 2: WP >0380, PC L2
	MOV	R0,@>0008
	LI	R0,L2
	MOV	R0,@>000A
	LI	R12,>7F40		MID mode (bit 0)
	CLR	R0
	STCR	R0,1
	MOVB	R0,R0
	JEQ	PASS1
	B	@PASS2
*
* ---------------------------------------------------------------- pass 1
PASS1	LI	R2,MP1
	BL	@PSTR
	LI	R0,RES
	MOV	R0,@LOGP
	CLR	@NTRAP
* the reference: a plain subroutine
	SETO	R0
	LI	R1,STR
	LI	R2,9
	BL	@CRCREF
	BL	@LOG
* the instruction, MID mode 0: through the level-2 handler
	SETO	R0
	LI	R1,STR
	LI	R2,9
	LIMI	2
	DATA	CRC16
	LIMI	0
	BL	@LOG3
	MOV	@NTRAP,R0
	BL	@LOG
* load CRCM into Macrostore at >1000 and read it back
	LI	R12,>7F00
	LI	R0,MSADR
	LDCR	R0,0
	LI	R12,>7F20
	LI	R1,CRCM
	LI	R3,(CRCE-CRCM)/2
LD1	LDCR	*R1+,0
	DEC	R3
	JNE	LD1
	LI	R12,>7F00
	LI	R0,MSADR
	LDCR	R0,0
	LI	R12,>7F20
	LI	R1,CRCM
	LI	R3,(CRCE-CRCM)/2
	CLR	R4			words that read back wrong
LD2	STCR	R0,0
	C	R0,*R1+
	JEQ	LD3
	INC	R4
LD3	DEC	R3
	JNE	LD2
	MOV	R4,R0
	BL	@LOG
* the entry table word for >0040, MID mode 1 pending, restart
	LI	R12,>7F00
	LI	R0,>0800
	LDCR	R0,0
	LI	R12,>7F20
	LI	R0,MSADR
	LDCR	R0,0
	LI	R12,>7F40
	SBO	0
	LI	R0,MAINWP		the restart vector
	MOV	R0,@>FFFC
	LI	R0,ENTRY
	MOV	R0,@>FFFE
	LI	R2,MRST
	BL	@PSTR
	BL	@TXWAIT
	LIMI	1			(mask 1: no device interrupts at level 1)
WLOAD	IDLE
	JMP	WLOAD
*
* ---------------------------------------------------------------- pass 2
PASS2	LI	R2,MP2
	BL	@PSTR
* the instruction, MID mode 1: from Macrostore
	SETO	R0
	LI	R1,STR
	LI	R2,9
	DATA	CRC16
	BL	@LOG3
	MOV	@NTRAP,R0
	BL	@LOG
* maps: the TIM99610's D set and supervisor set; memory the tests reach
	LI	R12,>9F80
	LI	R1,DPAGES
	LI	R2,16
LP1	LDCR	*R1+,11
	DEC	R2
	JNE	LP1
	LI	R12,>9FE0
	LI	R1,SPAGES
	LI	R2,16
LP2	LDCR	*R1+,11
	DEC	R2
	JNE	LP2
	LI	R0,>1111
	MOV	R0,@>6000
	LI	R0,>5555
	MOV	R0,@>5000
	LI	R0,>9999
	MOV	R0,@>9000
	LI	R12,>1FA0
	SBO	3			mapping on
	LI	R1,STR			the string at user >3000 (frame >013)
	LI	R2,>3000
	LI	R3,10
LP3	DATA	>07C0			LDD
	MOVB	*R1+,*R2+
	DEC	R3
	JNE	LP3
	LI	R12,>7F40
	SBO	4			PROT
	SBO	8			restartable faults
* a user program calls CRC16 on its own page 3
	LI	R0,P2B
	MOV	R0,@NEXT
	LI	R14,UCRC
	JMP	USER
P2B	MOV	@USERWP,R0
	BL	@LOG
	MOV	@USERWP+2,R0
	BL	@LOG
* a restartable fault: MOV *R1+,*R2+ to write-protected page 6
	LI	R0,P2C
	MOV	R0,@NEXT
	LI	R0,>3000
	MOV	R0,@USERWP+2
	LI	R0,>6000
	MOV	R0,@USERWP+4
	LI	R14,UMOV
	JMP	USER
P2C	MOV	@>6000,R0
	BL	@LOG
	MOV	@USERWP+4,R0
	BL	@LOG
* the mapped supervisor
	LI	R12,>7F40
	SBO	7
	MOV	@>9000,R0
	BL	@LOG
	SBZ	7
	MOV	@>9000,R0
	BL	@LOG
	B	@PRINT
*
USER	LI	R13,USERWP		user mode, map file 1, mask 2
	LI	R15,>0182
	RTWP
UCRC	SETO	R0
	LI	R1,>3000
	LI	R2,9
	DATA	CRC16
	LIMI	0
UMOV	MOV	*R1+,*R2+
	LIMI	0
*
* ---------------------------------------------------------------- CRCM
* The body of CRC16: position independent, the Macrostore entry contract.
* Its workspace is the level-2 handler's in pass 1, Macrostore's >0000 in
* pass 2.
CRCM	MOV	*R13,R0			the caller's R0: the CRC so far
	MOV	@2(R13),R6		R1: the buffer
	MOV	@4(R13),R2		R2: the count
	JEQ	CRX
	LI	R4,>1021		the polynomial
CRL	MOVB	*R6+,R1
	ANDI	R1,>FF00
	XOR	R1,R0
	LI	R3,8
CRB	SLA	R0,1
	JNC	CRN
	XOR	R4,R0
CRN	DEC	R3
	JNE	CRB
	DEC	R2
	JNE	CRL
CRX	MOV	R0,*R13
	MOV	R6,@2(R13)
	CLR	@4(R13)
	RTWP
CRCE	EQU	$
*
* CRCREF: the same CRC as an ordinary subroutine (R0 R1 R2 as CRC16)
CRCREF	MOV	R2,R2
	JEQ	CRFX
CRF1	MOVB	*R1+,R3
	ANDI	R3,>FF00
	XOR	R3,R0
	LI	R4,8
CRF2	SLA	R0,1
	JNC	CRF3
	LI	R3,>1021
	XOR	R3,R0
CRF3	DEC	R4
	JNE	CRF2
	DEC	R2
	JNE	CRF1
CRFX	B	*R11
*
* ---------------------------------------------------------------- level 2
* ILLOP from CRC16 (pass 1): run CRCM. A mapping error: log the error, the
* saved PC and the caller's R1 R2, clear NV and WP in the faulting page's
* register, return to run the instruction again. PRIVOP: go on at NEXT.
L2	LI	R12,>1FC0
	CLR	R1
	STCR	R1,0			the error register
	CLR	R0
	LDCR	R0,0			cleared
	MOV	R1,R2
	ANDI	R2,>2000		ILLOP
	JEQ	L2M
	MOV	@-2(R14),R5		the opcode, as Macrostore's R5
	CI	R5,CRC16
	JNE	L2BAD
	INC	@NTRAP
	B	@CRCM
L2M	MOV	R1,R2
	ANDI	R2,>0800		mapping error
	JEQ	L2P
	MOV	R1,R0
	BL	@LOG
	MOV	R14,R0
	BL	@LOG
	MOV	@2(R13),R0
	BL	@LOG
	MOV	@4(R13),R0
	BL	@LOG
	LI	R12,>9FC0		the fault address: its page
	STCR	R3,0
	SRL	R3,12
	SLA	R3,1
	MOV	@DPAGES(R3),R4
	ANDI	R4,>0FFF
	AI	R3,>9F80
	MOV	R3,R12
	LDCR	R4,0
	RTWP
L2P	MOV	R1,R2
	ANDI	R2,>4000		PRIVOP: the user program is done
	JEQ	L2BAD
	LWPI	MAINWP
	MOV	@NEXT,R0
	B	*R0
L2BAD	MOV	R1,R0			anything else: log it and stop
	BL	@LOG
	LWPI	MAINWP
	B	@PRINT
*
* LOG: R0 to the results; LOG3: R0 R1 R2
LOG3	MOV	R11,R7
	BL	@LOG
	MOV	R1,R0
	BL	@LOG
	MOV	R2,R0
	BL	@LOG
	B	*R7
LOG	MOV	@LOGP,R8
	MOV	R0,*R8+
	MOV	R8,@LOGP
	B	*R11
*
* ---------------------------------------------------------------- print
PRINT	LIMI	0
	LI	R12,TTY
	LI	R2,MHEAD
	BL	@PSTR
	LI	R3,RES
	LI	R4,CHECKS
	CLR	R6			mismatches
PR1	MOV	*R4+,R5			the label
	JEQ	PR4
	MOV	*R3+,R7
	BL	@PHEX
	LI	R2,MOK
	C	R7,*R4+
	JEQ	PR2
	INC	R6
	MOV	@-2(R4),R7
	LI	R2,MBAD
	BL	@PSTR
	BL	@PHEX
	LI	R2,MBAD2
PR2	BL	@PSTR
	MOV	R5,R2
	BL	@PSTR
	LI	R2,MNL
	BL	@PSTR
	JMP	PR1
PR4	C	R3,@LOGP		as many results as checks
	JEQ	PR5
	INC	R6
PR5	LI	R2,MALLOK
	MOV	R6,R6
	JEQ	PR6
	LI	R2,MFAIL
PR6	BL	@PSTR
	BL	@TXWAIT
	IDLE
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
* PHEX: print R7 as four hex digits and a space
PHEX	LI	R8,4
PH1	SRC	R7,12
	MOV	R7,R9
	ANDI	R9,>000F
	MOVB	@HEX(R9),R0
PW2	TB	22
	JNE	PW2
	LDCR	R0,8
	DEC	R8
	JNE	PH1
	LI	R0,>2000
PW3	TB	22
	JNE	PW3
	LDCR	R0,8
	B	*R11
*
* ---------------------------------------------------------------- data
DPAGES	DATA	>0000,>0001,>0002,>0013,>0004,>0005,>4006,>0007
	DATA	>0008,>0009,>000A,>000B,>000C,>000D,>000E,>000F
SPAGES	DATA	>0000,>0001,>0002,>0003,>0004,>0005,>0006,>0007
	DATA	>0008,>0005,>000A,>000B,>000C,>000D,>000E,>000F
STR	TEXT	'123456789'
	BYTE	0
* the checks: label, expected value (in the order the results are logged)
CHECKS	DATA	C1,>29B1
	DATA	C2,>29B1,C3,STR+9,C4,0,C5,1
	DATA	C6,0
	DATA	C7,>29B1,C3,STR+9,C4,0,C8,1
	DATA	C9,>29B1,C10,>3009
	DATA	C11,>0803,C12,UMOV,C13,>3000,C14,>6000
	DATA	C15,>3132,C16,>6002
	DATA	C17,>5555,C18,>9999
	DATA	0
C1	TEXT	'reference subroutine: CRC of "123456789"'
	BYTE	0
C2	TEXT	'CRC16, MID mode 0 (level-2 handler)'
	BYTE	0
C3	TEXT	'  R1 past the buffer'
	BYTE	0
C4	TEXT	'  R2'
	BYTE	0
C5	TEXT	'  level-2 entries'
	BYTE	0
C6	TEXT	'Macrostore load: words read back wrong'
	BYTE	0
C7	TEXT	'CRC16, MID mode 1 (Macrostore)'
	BYTE	0
C8	TEXT	'  level-2 entries, unchanged'
	BYTE	0
C9	TEXT	'CRC16 from a user program, its buffer at >3000 = frame >013'
	BYTE	0
C10	TEXT	'  its R1'
	BYTE	0
C11	TEXT	'restartable fault: the error register'
	BYTE	0
C12	TEXT	'  saved PC: the MOV'
	BYTE	0
C13	TEXT	'  R1 as before the MOV'
	BYTE	0
C14	TEXT	'  R2 as before the MOV'
	BYTE	0
C15	TEXT	'  run again: the word moved'
	BYTE	0
C16	TEXT	'  R2 after it'
	BYTE	0
C17	TEXT	'mapped supervisor: >9000 through frame 5'
	BYTE	0
C18	TEXT	'  mapped supervisor off: >9000'
	BYTE	0
HEX	TEXT	'0123456789ABCDEF'
MP1	BYTE	>0D,>0A
	TEXT	'MID development exercise, pass 1: MID mode 0'
	BYTE	>0D,>0A,0
MRST	TEXT	'CRC16 loaded into Macrostore, MID mode 1 pending: press LOAD'
	BYTE	>0D,>0A,0
MP2	TEXT	'pass 2: MID mode 1'
	BYTE	>0D,>0A,0
MHEAD	BYTE	>0D,>0A,0
MOK	TEXT	'ok   '
	BYTE	0
MBAD	TEXT	'FAIL, expected '
	BYTE	0
MBAD2	TEXT	': '
	BYTE	0
MNL	BYTE	>0D,>0A,0
MALLOK	TEXT	'OK'
	BYTE	>0D,>0A,0
MFAIL	TEXT	'FAIL'
	BYTE	>0D,>0A,0
	EVEN
IEND	EQU	$
	END
