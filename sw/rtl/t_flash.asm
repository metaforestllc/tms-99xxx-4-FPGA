	IDT	'TFLASH'
* RTL-only checks of spiflash (spec 10.7) on the flash model, run by
* sim/rtl_expect.py: the idle register, RDID, write enable, a sector erase
* polled to its end, a page program and a read back, as software drives
* the flash: CS by SBO/SBZ 8, a byte by LDCR 8, BUSY by TB 9, the byte
* received by STCR 8.
* DUMP >0200 8
* EXPECT >0200 >80FF	idle: present, not busy, CS off; >FF from the start-up clocks
* EXPECT >0202 >C220	RDID: manufacturer, memory type
* EXPECT >0204 >1600	... capacity
* EXPECT >0206 >0002	RDSR after WREN: WEL
* EXPECT >0208 >0001	the erase was busy for at least one poll
* EXPECT >020A >1234	read back after the page program
* EXPECT >020C >5678
* EXPECT >020E >FFFF	past the programmed bytes: erased
	COPY	../core/regs.inc
	AORG	>FC00
START	LI	R12,>7F80
	LI	R5,>0200
	STCR	*R5+,0
* RDID
	SBO	8
	LI	R0,>9F00
	BL	@XFER
	BL	@XFER
	MOVB	R0,*R5+
	BL	@XFER
	MOVB	R0,*R5+
	BL	@XFER
	MOVB	R0,*R5+
	SBZ	8
	INC	R5
* WREN, then RDSR
	LI	R0,>0600
	BL	@CMD1
	SBO	8
	LI	R0,>0500
	BL	@XFER
	BL	@XFER
	SBZ	8
	SRL	R0,8
	MOV	R0,*R5+
* sector erase at >001000, polled
	SBO	8
	LI	R1,SEADR
	LI	R2,4
	BL	@SEND
	SBZ	8
	BL	@WAIT
	MOV	R3,*R5+
* page program at >001000: 12 34 56 78
	LI	R0,>0600
	BL	@CMD1
	SBO	8
	LI	R1,PPCMD
	LI	R2,8
	BL	@SEND
	SBZ	8
	BL	@WAIT
* read back 6 bytes
	SBO	8
	LI	R1,RDCMD
	LI	R2,4
	BL	@SEND
	LI	R2,6
RDLP	BL	@XFER
	MOVB	R0,*R5+
	DEC	R2
	JNE	RDLP
	SBZ	8
	LIMI	0
	IDLE
* XFER: send the left byte of R0, wait, R0 left byte = the byte received
XFER	LDCR	R0,8
XFW	TB	9
	JEQ	XFW
	STCR	R0,8
	RT
* CMD1: a one-byte command (left byte of R0)
CMD1	MOV	R11,R10
	SBO	8
	BL	@XFER
	SBZ	8
	B	*R10
* SEND: R2 bytes from *R1
SEND	MOV	R11,R10
SNDL	MOVB	*R1+,R0
	BL	@XFER
	DEC	R2
	JNE	SNDL
	B	*R10
* WAIT: poll RDSR until WIP clears; R3 = 1 if it was ever set
WAIT	MOV	R11,R9
	CLR	R3
WTL	SBO	8
	LI	R0,>0500
	BL	@XFER
	BL	@XFER
	SBZ	8
	SRL	R0,9
	JNC	WTD
	LI	R3,1
	JMP	WTL
WTD	B	*R9
SEADR	BYTE	>20,>00,>10,>00
PPCMD	BYTE	>02,>00,>10,>00,>12,>34,>56,>78
RDCMD	BYTE	>03,>00,>10,>00
	AORG	>FFFC
	DATA	>0100,START
	END
