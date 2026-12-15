	IDT	'TPERS'
* Personality field and device map (decision 63; spec 10.4, 10.6),
* RTL only. The testbench accepts codes 0-2. LREX enters START again with
* WP >0100, so START checks a marker at >01FC.
* Pass 1 (990/10A after hard reset): the metaregister field, the setup
* register's 10A defaults and the CPU ID; code 3 is refused; code 1
* (990/12) written with a 3-bit LDCR becomes pending only and loads the
* /12 defaults (EIA console, level 6); the pending disk level is edited;
* LREX.
* Pass 2 (990/12): the field, the map and the CPU ID follow; the 9902 is
* not decoded; the TTY/EIA interface at CRU >0000 sends a character polled,
* then interrupts on level 6 for a sent and a received character; LREX.
* Pass 3: a warm restart keeps the personality (decision 19); with the
* mask at 0 the line clock (level 5) and the EIA's WRQ (level 6) are both
* made pending, and LIMI 15 must take level 5 first (irqroute's priority):
* the clock handler's saved PC is then the main program (taken second, it
* would nest inside the EIA handler, whose trap leaves the mask at 5).
* CONIN z
* PLUSARGS +conin_at=20000
* CONOUT PQR
* DUMP >0200 19
* EXPECT >0200 >0000	pass 1: metaregister, code 0
* EXPECT >0202 >0D85	setup: code 0, 9902, disk 13, console 8, clock 5
* EXPECT >0204 >0002	error register: CPU ID 10A
* EXPECT >0206 >0D85	code 3 refused
* EXPECT >0208 >3D65	code 1 pending: EIA, disk 13, console 6, clock 5
* EXPECT >020A >0000	active code still 0
* EXPECT >020C >3C65	pending disk level edited to 12
* EXPECT >0210 >2000	pass 2: active code 1
* EXPECT >0212 >3C65	the map as edited
* EXPECT >0214 >0001	CPU ID 990/12
* EXPECT >0216 >0000	9902 at >1700 not decoded
* EXPECT >0218 >7A00	received by interrupt on level 6
* EXPECT >021A >0002	transmit interrupts (WRQ): Q in pass 2, R in pass 3
* EXPECT >021C >607A	EIA status at the end: DSR, DCD, last character
* EXPECT >0220 >2000	pass 3: still code 1 after a warm restart
* EXPECT >0222 >0001	one receive interrupt (RRQ)
* EXPECT >0224 AFTLI	pass 3: the clock interrupt came from the main program
	COPY	../core/regs.inc
	AORG	>FC00
START	MOV	@>01FC,R1
	CI	R1,>D001
	JEQ	PASS2
	CI	R1,>D002
	JEQ	PASS3
* pass 1: 990/10A
	LI	R12,>7FE0
	STCR	@>0200,0
	LI	R12,>7FA0
	STCR	@>0202,0
	LI	R12,>1FC0
	STCR	@>0204,0
	LI	R12,>7FFA		the field alone
	LI	R1,>0300		code 3: reserved
	LDCR	R1,3
	LI	R12,>7FA0
	STCR	@>0206,0
	LI	R12,>7FFA
	LI	R1,>0100		code 1: 990/12
	LDCR	R1,3
	LI	R12,>7FA0
	STCR	@>0208,0
	LI	R12,>7FE0
	STCR	@>020A,0
	LI	R12,>7FB0		pending disk level
	LI	R1,>0C00
	LDCR	R1,4
	LI	R12,>7FA0
	STCR	@>020C,0
	LI	R1,>D001
	MOV	R1,@>01FC
	LREX
P1END	JMP	P1END			not reached
* pass 2: 990/12
PASS2	LI	R12,>7FE0
	STCR	@>0210,0
	LI	R12,>7FA0
	STCR	@>0212,0
	LI	R12,>1FC0
	STCR	@>0214,0
	LI	R12,>1700
	STCR	@>0216,0
	LI	R1,>0180		level 6: WP >0180, PC EIAH
	MOV	R1,@>0018
	LI	R1,EIAH
	MOV	R1,@>001A
	CLR	R12			EIA, as V6 low.s
	SBO	9			DTR
	SBO	10			RTS
WT1	TB	8			polled output, as V6 kputc
	JEQ	WT1
	LI	R1,>5000		'P'
	LDCR	R1,8
WT2	TB	11
	JNE	WT2
	SBZ	11
	SBO	14			interrupt enable
	LIMI	6
	LI	R1,>5100		'Q', interrupt on WRQ
	LDCR	R1,8
WT3	MOV	@>021A,R1		wait for both interrupts
	JEQ	WT3
	MOV	@>0222,R1
	JEQ	WT3
	LIMI	0
	STCR	@>021C,0
	LI	R1,>D002
	MOV	R1,@>01FC
	LREX
P2END	JMP	P2END			not reached
* pass 3
PASS3	LI	R12,>7FE0
	STCR	@>0220,0
	LIMI	0
	LI	R1,>01A0		level 5: WP >01A0, PC CLKH
	MOV	R1,@>0014
	LI	R1,CLKH
	MOV	R1,@>0016
	CLR	R12
	LI	R1,>5200		'R' with the EIA interrupt still enabled
	LDCR	R1,8
WT4	TB	11			WRQ: level 6 pending, masked
	JNE	WT4
	CKON
	LI	R3,400			> one clock tick (RTC_DIV)
WT5	DEC	R3
	JNE	WT5
	LIMI	15			both pending: level 5 first
AFTLI	NOP
	LIMI	0
	IDLE
* level 5: the line clock
CLKH	MOV	R14,@>0224		saved PC
	CKOF
	RTWP
* level 6: the EIA interrupt, as V6 low.s
EIAH	CLR	R12
	TB	12
	JNE	EH1
	CLR	R1
	STCR	R1,8
	MOV	R1,@>0218
	SBZ	12
	INC	@>0222
	RTWP
EH1	TB	11
	JNE	EH2
	SBZ	11
	INC	@>021A
EH2	RTWP
	AORG	>FFFC
	DATA	>0100,START
	END
