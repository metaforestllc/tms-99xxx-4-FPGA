	IDT	'FPROBE'
* flashprobe.asm - read-only probe of the configuration flash through
* spiflash (CRU >7F80, spec 10.7), for a board bitstream built with this in
* place of the boot ROM. Prints on the 9902 console (polled):
*   FLASH ID xxxxxx SR xx
*   000000: 32 bytes of the bitstream's start (Vivado's FF padding)
*   000020: 16 bytes after it: the bus-width and sync words,
*           00 00 00 BB 11 22 00 44 FF FF FF FF FF FF FF FF; the sync word
*           AA 99 55 66 follows at 000030
*   3FF000: 16 bytes of the last sector
* then IDLEs; LOAD runs it again. It sends only RDID, RDSR and READ: it
* never writes, programs or erases the flash.
	COPY	../core/regs.inc
	AORG	>FC00
START	LI	R12,>1700		9902 set-up, as t_tty
	SBO	31
	LI	R0,>8300
	LDCR	R0,8
	SBZ	13
	LI	R0,>002B
	LDCR	R0,0
	SBO	16
	SBO	32
	LI	R4,MSGID
	BL	@PUTS
* RDID
	LI	R12,>7F80
FW	TB	9			start-up clocks
	JEQ	FW
	SBO	8
	LI	R0,>9F00
	BL	@XFER
	LI	R3,3
ID1	BL	@XFER
	BL	@PHEX
	DEC	R3
	JNE	ID1
	SBZ	8
	LI	R4,MSGSR
	BL	@PUTS
	LI	R12,>7F80
	SBO	8
	LI	R0,>0500
	BL	@XFER
	BL	@XFER
	SBZ	8
	BL	@PHEX
* the bitstream's start
	LI	R6,ADR0
	LI	R7,32
	BL	@DUMP
	LI	R6,ADR2
	LI	R7,16
	BL	@DUMP
	LI	R6,ADR1
	LI	R7,16
	BL	@DUMP
	LI	R4,MSGNL
	BL	@PUTS
	LIMI	0
	IDLE
* DUMP: print "\r\nAAAAAA:" then R7 bytes read from the 3-byte address at *R6
DUMP	MOV	R11,R9
	LI	R4,MSGNL
	BL	@PUTS
	LI	R12,>7F80
	MOVB	*R6,R0
	BL	@PHEX
	MOVB	@1(R6),R0
	BL	@PHEX
	MOVB	@2(R6),R0
	BL	@PHEX
	LI	R2,>3A00		':'
	BL	@PUTC
	LI	R12,>7F80
	SBO	8
	LI	R0,>0300
	BL	@XFER
	MOVB	*R6+,R0
	BL	@XFER
	MOVB	*R6+,R0
	BL	@XFER
	MOVB	*R6+,R0
	BL	@XFER
DL	BL	@XFER
	LI	R2,>2000
	BL	@PUTC
	BL	@PHEX
	DEC	R7
	JNE	DL
	LI	R12,>7F80
	SBZ	8
	B	*R9
* XFER: R12 = >7F80; send the left byte of R0, wait, R0 left byte = received
XFER	LI	R12,>7F80
	LDCR	R0,8
XW	TB	9
	JEQ	XW
	STCR	R0,8
	RT
* PHEX: print the left byte of R0 in hex; keeps R0, R12 = >7F80 after
PHEX	MOV	R11,R10
	MOV	R0,R5
	MOV	R0,R2
	SRL	R2,12
	MOVB	@HEX(R2),R2
	BL	@PUTC
	MOV	R5,R2
	SLA	R2,4
	SRL	R2,12
	MOVB	@HEX(R2),R2
	BL	@PUTC
	MOV	R5,R0
	LI	R12,>7F80
	B	*R10
* PUTS: print the zero-terminated string at R4
PUTS	MOV	R11,R8
P1	MOVB	*R4+,R2
	JEQ	P2
	BL	@PUTC
	JMP	P1
P2	B	*R8
* PUTC: send the left byte of R2 (9902 at >1700); R12 = >1700 after
PUTC	LI	R12,>1700
PW	TB	22
	JNE	PW
	LDCR	R2,8
	RT
HEX	TEXT	'0123456789ABCDEF'
MSGID	TEXT	'FLASH ID '
	BYTE	0
MSGSR	TEXT	' SR '
	BYTE	0
MSGNL	BYTE	>0D,>0A,0
ADR0	BYTE	>00,>00,>00
ADR1	BYTE	>3F,>F0,>00
ADR2	BYTE	>00,>00,>20
	EVEN
	AORG	>FFFC
	DATA	>0100,START
	END
