	IDT	'TRXBUF'
* Console input pacing (decision 54), RTL only. The testbench offers the next
* character only when the 9902's rx_ready is high: RBRL clear and the last
* character taken, i.e. read (a CRU read covering RBR bits 0-7) and then
* acknowledged (a RIENB write after the read). +rxgap=0: no gap.
* 1. Five characters in V6's order (low.s tty0int, drv_tty9902.c acarint):
*    SBZ RIENB first, which clears RBRL; a delay; STCR; a delay; SBO RIENB.
*    Paced by RBRL alone, the next character would overwrite RBR during the
*    first delay. Released at the read, it would arrive during the second
*    and SBO RIENB would clear its RBRL. Either way characters are lost.
*    Status reads before the SBZ (the bit just below the 9902, and ROVER)
*    must not count as reading RBR, and SBO 16 between the read and the
*    SBO RIENB must not count as the acknowledge.
* 2. Two characters in the data manual's order: STCR, a delay, SBZ RIENB.
* 3. RBRL cleared without reading RBR: the character counts as taken after
*    RX_HOLD clocks (100,000 in tb_core), so the next one still comes.
* +maxcycles=400000 fails a design that waits RX_HOLD for every character
* in parts 1 and 2 (7 x 100,000).
* RIENB is set in part 1, but the 10A latch's interrupt enable (bit 38)
* stays clear, so no interrupt is requested.
* CONIN VWXYZAB12
* PLUSARGS +rxgap=0 +conin_at=2000 +maxcycles=400000
* DUMP >0200 16
* EXPECT >0210 >0056	part 1: all five, in order
* EXPECT >0212 >0057
* EXPECT >0214 >0058
* EXPECT >0216 >0059
* EXPECT >0218 >005A
* EXPECT >021A >0041	part 2: both, in order
* EXPECT >021C >0042
* EXPECT >021E >0032	part 3: '1' discarded, '2' received
* EXPECT >0200 >0000	ROVER never set
* EXPECT >0202 >0001	done
	COPY	../core/regs.inc
	AORG	>FC00
START	LWPI	>0100
	LI	R9,>0210		input buffer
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
	CLR	R6			ROVER seen
* part 1: five characters, V6's order
	LI	R7,5
C1	TB	21			RBRL
	JNE	C1
	TB	-1			one bit below the 9902: not a read of RBR
	TB	11			ROVER: not a read of RBR either
	JNE	C2
	INC	R6
C2	SBZ	18			as tty0int: clears RBRL before the read
	LI	R5,200			as the dispatch to acarint: a delay
D1	DEC	R5
	JNE	D1
	STCR	R3,8			as acarint
	SRL	R3,8
	MOV	R3,*R9+
	LI	R5,200			a delay before re-enabling
D2	DEC	R5
	JNE	D2
	SBO	16			RTS (already on): a write, but not to RIENB
	SBO	18			as acarint: RIENB again (clears RBRL)
	DEC	R7
	JNE	C1
* part 2: two characters, the data manual's order
	LI	R7,2
C5	TB	21
	JNE	C5
	TB	11
	JNE	C6
	INC	R6
C6	STCR	R3,8			read first
	SRL	R3,8
	MOV	R3,*R9+
	LI	R5,200
D3	DEC	R5
	JNE	D3
	SBZ	18			then clear RBRL
	DEC	R7
	JNE	C5
* part 3: discard one character without reading it
C3	TB	21
	JNE	C3
	SBZ	18			clear RBRL, no read
C4	TB	21			the next one comes after RX_HOLD
	JNE	C4
	STCR	R3,8
	SRL	R3,8
	MOV	R3,*R9+
	SBZ	18
	MOV	R6,@>0200
	LI	R0,1
	MOV	R0,@>0202
	IDLE
	AORG	>FFFC
	DATA	>0100,START
	END
