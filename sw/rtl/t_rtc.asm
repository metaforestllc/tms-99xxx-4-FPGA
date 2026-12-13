	IDT	'TRTC'
* Real-time clock on level 5 (spec §11.1), RTL only. The handler counts
* ticks at >0200 and re-arms with CKOF, CKON as V6 does.
* Ticks wake IDLE and return to the instruction after it; a tick waits while
* the mask is below 5 and is taken when it is raised; CKOF and RSET clear a
* waiting tick and stop the clock. Delay loops are longer than one tick
* (RTC_DIV = 2000 clocks) at either SRAM speed.
* Last, the handler stops re-arming (flag at >01FA): the request must be
* cleared by taking it, or the handler would be entered again at once.
* DUMP >0200 16
* EXPECT >0200 >0005	final tick count
* EXPECT >0202 >0003	three IDLEs, three ticks
* EXPECT >0210 I3	saved PC of the third tick: after the third IDLE
* EXPECT >0206 >0003	mask 4: the tick waits
* EXPECT >0208 >0004	LIMI 5: taken at once
* EXPECT >020A >0004	CKOF cleared the waiting tick
* EXPECT >020C >0004	RSET cleared it and stopped the clock
* EXPECT >020E >0004	no ticks after RSET at mask 5
* EXPECT >0212 >0005	handler without CKOF/CKON: taking the tick cleared it
* EXPECT >0214 >0005	... and it isn't taken again
	COPY	../core/regs.inc
	AORG	>FC00
START	LI	R1,>0180		level 5: WP >0180, PC CLKH
	MOV	R1,@>0014
	LI	R1,CLKH
	MOV	R1,@>0016
	LIMI	5
	CKON
	IDLE
	IDLE
	IDLE
I3	MOV	@>0200,@>0202
	MOV	@>0204,@>0210
* a tick waits while the mask is 4
	LIMI	4
	BL	@WAIT
	MOV	@>0200,@>0206
	LIMI	5
	MOV	@>0200,@>0208
* CKOF clears a waiting tick
	LIMI	4
	BL	@WAIT
	CKOF
	LIMI	5
	MOV	@>0200,@>020A
* RSET clears a waiting tick and stops the clock
	CKON
	LIMI	4
	BL	@WAIT
	RSET
	LIMI	5
	MOV	@>0200,@>020C
	BL	@WAIT
	MOV	@>0200,@>020E
* taking the tick clears it
	SETO	@>01FA			handler: no CKOF/CKON
	CKON
	MOV	@>0200,R3
	LIMI	5
P1	C	@>0200,R3
	JEQ	P1
	MOV	@>0200,@>0212
	MOV	@>0200,@>0214
	LIMI	0
	CKOF
	IDLE
WAIT	LI	R1,400
W1	DEC	R1
	JNE	W1
	B	*R11
CLKH	INC	@>0200
	MOV	R14,@>0204
	MOV	@>01FA,R0
	JNE	CLKX
	CKOF
	CKON
CLKX	RTWP
	AORG	>FFFC
	DATA	>0100,START
	END
