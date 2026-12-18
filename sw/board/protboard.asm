	IDT	'PROTBRD'
*
* protboard.asm - the TIM99610's options on the board (decision 83, spec
* section 8.7): sw/rtl/t_99prot.asm as a 99115A boot image that prints
* its results. Boot it from a 99115A entry with MID 0 and mapper 1.
*
* D set: identity, page 3 at frame >013, page 4 at >014, page 5 not
* valid (>8005), page 6 write protected (>4006). I set (>9FA0): page 2
* at >002, page 3 at >014, the rest frame 0. It prints 34 words and OK if
* all match, FAIL otherwise (the expected words are in EXP below):
*   0005 0014       registers 5 and I 3, options off: bits 0-1 read 0
*   1200            >7F40 bits 0-6: mapper 1, PROT
*   8005 4006       PROT on: bits 0-1 read back
*   then four words per level-2 trap: the error register, the saved PC,
*   the fault address (>9FC0) and status (>9FC2):
*   0803 ....  5000 8000   user read of page 5 (not valid)
*   0803 ....  6002 6000   user write to page 6 (write protect), then
*   1234 6666              the word not written; its read allowed
*   0803 5002  5000 9000   user fetch from page 5
*   4003 3008  5000 9000   IDS: user code at >3000 from the I set, LIMI
*   CAFE                   its data at >3000 from the D set
*   CAFE C160 7777         LDS with LDI off (D set), on (I set); LDD
*                          with LDI wrote the I set's frame
*   4003 ....  5000 9000   options off: LIMI, no fault
*   5555 5555 5555         page 5 read, page 6 written, the end
*
* Make the image and a block-volume disk for the SD card:
*   tools/bootimg.py make sw/board/protboard.asm protboard.img
*   tools/bootimg.py disk protboard.img protboard.dsk
*
	AORG	>2000
HDR	DATA	>9915			magic
	DATA	HDR			load address
	DATA	(IEND-HDR)/2		length in words, header included
	DATA	>2E00			WP
	DATA	ENTRY			PC
*
RES	EQU	>2E80			the 34 results
NRES	EQU	34
LOGP	EQU	>2E60			log pointer
NEXT	EQU	>2E62			where level 2 goes on
UW1	EQU	>2E64			the user's stores
UW2	EQU	>2E66
*
ENTRY	LIMI	0
	LI	R0,>2E20		level 2: WP >2E20, PC L2
	MOV	R0,@>0008
	LI	R0,L2
	MOV	R0,@>000A
	LI	R9,RES
	LI	R1,>5555		physical memory the user reaches
	MOV	R1,@>5000
	LI	R1,>6666
	MOV	R1,@>6000
	LI	R1,>1234
	MOV	R1,@>6002
	LI	R12,>9F80		the D set
	LI	R1,DPAGES
	LI	R2,16
LP1	LDCR	*R1+,11
	DEC	R2
	JNE	LP1
	LI	R12,>9FA0		the I set
	LI	R1,IPAGES
	LI	R2,16
LP2	LDCR	*R1+,11
	DEC	R2
	JNE	LP2
	LI	R12,>1FA0
	SBO	3			mapping on
	LI	R1,>CAFE
	DATA	>07C0			LDD
	MOV	R1,@>3000		physical >013000
	LI	R1,>C160		MOV @>3000,R5
	DATA	>07C0
	MOV	R1,@>4000		physical >014000
	LI	R1,>3000
	DATA	>07C0
	MOV	R1,@>4002
	LI	R1,>0300		LIMI 0
	DATA	>07C0
	MOV	R1,@>4004
	CLR	R1
	DATA	>07C0
	MOV	R1,@>4006
* register readback, options off and PROT on
	LI	R12,>9F8A		register 5
	STCR	*R9+,0
	LI	R12,>9FA6		I register 3
	STCR	*R9+,0
	LI	R12,>7F40
	SBO	4			PROT
	CLR	R1
	STCR	R1,7			>7F40 bits 0-6 (a byte)
	MOV	R1,*R9+
	LI	R12,>9F8A
	STCR	*R9+,0
	LI	R12,>9F8C
	STCR	*R9+,0
	MOV	R9,@LOGP
* case 1: a user read of page 5
	LI	R0,C2
	MOV	R0,@NEXT
	LI	R14,U1
	JMP	USER
* case 2: a user read of page 6, then a write
C2	LI	R0,C3
	MOV	R0,@NEXT
	LI	R14,U2
	JMP	USER
* case 3: a user fetch from page 5
C3	MOV	@>6002,*R9+		not written
	MOV	@UW1,*R9+		the user's read of page 6
	MOV	R9,@LOGP
	LI	R0,C4
	MOV	R0,@NEXT
	LI	R14,U3
	JMP	USER
* case 4: IDS; the user runs at >3000 from the I set
C4	LI	R12,>7F40
	SBO	5			IDS
	LI	R0,C5
	MOV	R0,@NEXT
	LI	R14,>3000
	JMP	USER
* case 5: LDI, supervisor
C5	MOV	@>2E4A,*R9+		the user's R5
	DATA	>0780			LDS, LDI off: the D set
	MOV	@>3000,*R9+
	LI	R12,>7F40
	SBO	6			LDI
	DATA	>0780			LDS: the I set
	MOV	@>3000,*R9+
	LI	R1,>7777
	DATA	>07C0			LDD: the I set
	MOV	R1,@>3008
	SBZ	6
	DATA	>0780			LDS of D page 4: the same frame
	MOV	@>4008,*R9+
	MOV	R9,@LOGP
* case 6: options off, the plain 610
	SBZ	5
	SBZ	4
	LI	R0,C7
	MOV	R0,@NEXT
	LI	R14,U6
	JMP	USER
C7	MOV	@UW2,*R9+
	MOV	@>6000,*R9+
	LI	R1,>5555
	MOV	R1,*R9+
	LI	R12,>1FA0
	SBZ	3			mapping off
	JMP	PRINT
*
USER	LI	R13,>2E40		user mode, ST8 = 1, mask 2
	LI	R15,>0182
	RTWP
U1	MOV	@>5000,R5
U1X	JMP	$
U2	MOV	@>6000,R5
	MOV	R5,@UW1
	MOV	R5,@>6002
U2X	JMP	$
U3	B	@>5000
U6	MOV	@>5000,R5
	MOV	R5,@UW2
	MOV	R5,@>6000
	LIMI	0
U6X	JMP	$
*
L2	MOV	@LOGP,R9
	LI	R12,>1FC0
	STCR	*R9+,0			the error register
	MOV	R14,*R9+		the saved PC
	LI	R12,>9FC0
	STCR	*R9+,0			fault address
	LI	R12,>9FC2
	STCR	*R9+,0			fault status
	MOV	R9,@LOGP
	LI	R12,>1FC0
	CLR	R0
	LDCR	R0,0			clear the error bits
	LWPI	>2E00
	MOV	@LOGP,R9
	MOV	@NEXT,R0
	B	*R0
*
PRINT	LIMI	0
	LI	R12,>1700		9902
	LI	R2,MHEAD
	BL	@PSTR
	LI	R3,RES
	LI	R4,EXP
	LI	R5,NRES
	CLR	R6			mismatches
	LI	R10,8			words to the line
PL	MOV	*R3+,R7
	C	R7,*R4+
	JEQ	PL1
	INC	R6
PL1	BL	@PHEX
	DEC	R10
	JNE	PL2
	LI	R10,8
	LI	R2,MNL
	BL	@PSTR
PL2	DEC	R5
	JNE	PL
	LI	R2,MOK
	MOV	R6,R6
	JEQ	PE
	LI	R2,MBAD
PE	BL	@PSTR
DONE	TB	23			XSRE: the last character has gone
	JNE	DONE
	IDLE
*
* PSTR: print the bytes at R2 up to a zero byte
PSTR	MOVB	*R2+,R0
	JEQ	PSX
PW1	TB	22			XBRE: the transmit buffer is empty
	JNE	PW1
	LDCR	R0,8
	JMP	PSTR
PSX	B	*R11
*
* PHEX: print R7 as four hex digits and a space
PHEX	LI	R8,4
PH1	SRC	R7,12			the next digit to the bottom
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
DPAGES	DATA	>0000,>0001,>0002,>0013,>0014,>8005,>4006,>0007
	DATA	>0008,>0009,>000A,>000B,>000C,>000D,>000E,>000F
IPAGES	DATA	>0000,>0000,>0002,>0014,>0000,>0000,>0000,>0000
	DATA	>0000,>0000,>0000,>0000,>0000,>0000,>0000,>0000
EXP	DATA	>0005,>0014,>1200,>8005,>4006
	DATA	>0803,U1X,>5000,>8000
	DATA	>0803,U2X,>6002,>6000,>1234,>6666
	DATA	>0803,>5002,>5000,>9000
	DATA	>4003,>3008,>5000,>9000,>CAFE
	DATA	>CAFE,>C160,>7777
	DATA	>4003,U6X,>5000,>9000
	DATA	>5555,>5555,>5555
HEX	TEXT	'0123456789ABCDEF'
MHEAD	BYTE	>0D,>0A
	TEXT	'TIM99610 options:'
MNL	BYTE	>0D,>0A,0
MOK	TEXT	'OK'
	BYTE	>0D,>0A,0
MBAD	TEXT	'FAIL'
	BYTE	>0D,>0A,0
	EVEN
IEND	EQU	$
	END
