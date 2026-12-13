	IDT	'TTTY'
* TMS9902 console at CRU >1700, level 8 (spec §10.5), RTL only, programmed
* as V6 does (low.s, mch.s kputc, drv_tty9902.c): reset, control >83, skip
* the interval register, rate >002B, RTS, 10A latch DTR/ACA/interrupt
* enable; status after set-up; polled output; interrupt-driven input and
* output. The waits poll rather than IDLE: an interrupt just before an IDLE
* would leave nothing to wake it (IDLE wake-up is in t_rtc).
* CONIN abc
* PLUSARGS +conin_at=8000
* CONOUT HI\xc1\r\nabcOK\r\n
* DUMP >0200 16
* EXPECT >0200 >3CC0	status bits 16-31: XBRE XSRE RTS DSR CTS DSCH
* EXPECT >0202 >0000	FLAG clear: all register loads done
* EXPECT >0210 >0061	received by interrupt
* EXPECT >0212 >0062
* EXPECT >0214 >0063
* EXPECT >0204 >0001	interrupt-driven output finished
* EXPECT >0206 >3CC0	status at the end: no interrupt pending
	COPY	../core/regs.inc
	AORG	>FC00
START	LI	R1,>0180		level 8: WP >0180, PC TTYH
	MOV	R1,@>0020
	LI	R1,TTYH
	MOV	R1,@>0022
	LI	R1,>0210		handler R9: input buffer
	MOV	R1,@>0192
	LI	R1,>1700		handler R12
	MOV	R1,@>0198
* set-up, as low.s
	LI	R12,>1700
	SBO	31			reset
	LI	R0,>8300
	LDCR	R0,8			control: 8 bits, 1 stop, no parity
	SBZ	13			skip the interval register
	LI	R0,>002B
	LDCR	R0,0			rate registers
	SBO	16			RTS
	SBO	32			10A latch: DTR
	SBO	39			ACA enable
	LI	R12,>1720
	STCR	@>0200,0		status bits 16-31
	LI	R12,>1700
	TB	30			FLAG
	STST	R0
	ANDI	R0,>2000
	MOV	R0,@>0202
* polled output
	LI	R4,MSG1
	BL	@PUTS
* interrupt-driven input: three characters
	SBO	38			10A interrupt enable
	SBO	18			RIENB
	LIMI	15
W1	C	@>0192,@ENDIN
	JL	W1
* echo them, polled
	LIMI	0
	LI	R4,>0210
E1	MOV	*R4+,R2
	SWPB	R2
	BL	@PUTC
	CI	R4,>0216
	JL	E1
* interrupt-driven output
	LI	R1,MSG2
	MOV	R1,@>0190		handler R8: string
	LIMI	15
	SBO	19			XBIENB: XBRE is set, so it interrupts at once
W2	MOV	@>0204,R0
	JEQ	W2
	LIMI	0
	LI	R12,>1720
	STCR	@>0206,0
	IDLE
* PUTS: send the string at R4 (zero-terminated), polled
PUTS	MOV	R11,R10
P1	MOVB	*R4+,R2
	JEQ	P2
	BL	@PUTC
	JMP	P1
P2	B	*R10
* PUTC: send the left byte of R2 once the transmit buffer is empty (kputc)
PUTC	TB	22
	JNE	PUTC
	LDCR	R2,8
	B	*R11
* level-8 handler
TTYH	TB	16			RBINT
	JEQ	TRX
	TB	17			XBINT
	JEQ	TTX
	RTWP
TRX	STCR	R3,8
	SRL	R3,8
	MOV	R3,*R9+
	SBO	18			re-enable: clears RBRL
	RTWP
TTX	MOVB	*R8+,R3
	JEQ	TTXE
	LDCR	R3,8
	RTWP
TTXE	SBZ	19
	LI	R0,1
	MOV	R0,@>0204
	RTWP
ENDIN	DATA	>0216
MSG1	TEXT	'HI'
	BYTE	>C1,>0D,>0A,0		>C1: bit 7 set, the last bit of a character
MSG2	TEXT	'OK'
	BYTE	>0D,>0A,0
	AORG	>FFFC
	DATA	>0100,START
	END
