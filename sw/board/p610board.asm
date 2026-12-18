	IDT	'P610BRD'
*
* p610board.asm - the TIM99610 mapper on the board (decision 81, spec
* section 8.7): sw/rtl/t_99p610.asm as a 99115A boot image that prints
* its results. Boot it from a 99115A entry with mapper 1 (99000-style).
*
* The 16 page registers (CRU >9F80->9F9E) are loaded with the identity,
* except pages 6 and 7, which both map to frame >013 (physical >013000).
* Page 6's word is written with bits 0-3 set; page 0's as >F000.
* It prints nine words and OK if all match, FAIL otherwise:
*   0000  register 0 read back (bits 0-3 read 0)
*   0013  register 6
*   0013  register 7
*   1111  supervisor >6000 with mapping on: not mapped (ST8 = 0)
*   CAFE  LDS read of >7000 after an LDD write to >6000 (both >013000)
*   2222  mapping off: the LDD write lands at logical >6000
*   CAFE  user mode (ST8 = 1): >6000 through register 6
*   8182  the user's ST, saved at level 2 when LIMI traps (PRIVOP)
*   5555  the level-2 handler ran
* With mapper 0 or 2 the register reads and the mapped words differ.
*
* Make the image and a block-volume disk for the SD card:
*   tools/bootimg.py make sw/board/p610board.asm p610board.img
*   tools/bootimg.py disk p610board.img p610board.dsk
*
	AORG	>2000
HDR	DATA	>9915			magic
	DATA	HDR			load address
	DATA	(IEND-HDR)/2		length in words, header included
	DATA	>2E00			WP
	DATA	ENTRY			PC
*
RES	EQU	>2E80			the nine results
*
ENTRY	LIMI	0
	LI	R0,>2E20		level 2: WP >2E20, PC L2
	MOV	R0,@>0008
	LI	R0,L2
	MOV	R0,@>000A
	LI	R12,>9F80		the 16 page registers
	LI	R1,PAGES
	LI	R2,16
LP	LDCR	*R1+,11
	DEC	R2
	JNE	LP
	LI	R12,>9F80
	STCR	@RES,0
	LI	R12,>9F8C
	STCR	@RES+2,0
	LI	R12,>9F8E
	STCR	@RES+4,0
	LI	R12,>1FA0
	SBO	3			mapping on
	LI	R1,>1111
	MOV	R1,@>6000		ST8 = 0: physical >6000
	LI	R1,>CAFE
	DATA	>07C0			LDD
	MOV	R1,@>6000		physical >013000
	MOV	@>6000,@RES+6
	DATA	>0780			LDS
	MOV	@>7000,@RES+8		physical >013000 too
	SBZ	3			mapping off
	LI	R1,>2222
	DATA	>07C0			LDD: nothing to map
	MOV	R1,@>6000
	MOV	@>6000,@RES+10
	SBO	3			mapping on
	LI	R13,>2E40		user mode, ST8 = 1, mask 2
	LI	R14,USR
	LI	R15,>0182
	RTWP
USR	MOV	@>6000,@RES+12
	LIMI	0			privileged: level 2
	JMP	$
*
L2	MOV	R15,@RES+14
	LI	R1,>5555
	MOV	R1,@RES+16
	LIMI	0
	LI	R12,>1FA0
	SBZ	3			mapping off
	LI	R12,>1700		9902
	LI	R2,MHEAD
	BL	@PSTR
	LI	R3,RES
	LI	R4,EXP
	LI	R5,9
	CLR	R6			mismatches
PL	MOV	*R3+,R7
	C	R7,*R4+
	JEQ	PL1
	INC	R6
PL1	BL	@PHEX
	DEC	R5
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
PAGES	DATA	>F000,>0001,>0002,>0003,>0004,>0005,>F013,>0013
	DATA	>0008,>0009,>000A,>000B,>000C,>000D,>000E,>000F
EXP	DATA	>0000,>0013,>0013,>1111,>CAFE,>2222,>CAFE,>8182,>5555
HEX	TEXT	'0123456789ABCDEF'
MHEAD	BYTE	>0D,>0A
	TEXT	'TIM99610: '
	BYTE	0
MOK	TEXT	'OK'
	BYTE	>0D,>0A,0
MBAD	TEXT	'FAIL'
	BYTE	>0D,>0A,0
	EVEN
IEND	EQU	$
	END
