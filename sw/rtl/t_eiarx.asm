	IDT	'TEIARX'
* TTY/EIA console input pacing (decision 54), RTL only, personality 1
* (the EIA at CRU >0000). The testbench offers the next character only
* when the EIA's rx_ready is high: RRQ clear and the character read (a
* CRU read covering bits 0-7, not TB 0).
* 1. Five characters in V6's order (low.s tty0int, drv_ttyeia.c acarint):
*    SBZ 12 clears RRQ first; a delay; then STCR 8. Paced by RRQ alone,
*    the next character would overwrite the first during the delay.
*    Status reads before the SBZ (TB 0, the break line, and STCR 8 of
*    bits 8-15) must not count as reading the character.
* 2. Two characters read first, then SBZ 12.
* 3. RRQ cleared without reading: the character counts as read after
*    RX_HOLD clocks (100,000 in tb_core), so the next one still comes.
* +maxcycles=400000 fails a design that waits RX_HOLD for every character
* in parts 1 and 2 (7 x 100,000). Interrupts stay disabled (bit 14 clear).
* MODEL 12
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
* EXPECT >0200 >0000	status reads all as expected
* EXPECT >0202 >0001	done
	COPY	../core/regs.inc
	AORG	>FC00
START	LWPI	>0100
	LI	R9,>0210		input buffer
	CLR	R6			status errors
	CLR	R12			EIA at CRU >0000
	SBO	9			DTR
	SBO	10			RTS
* part 1: five characters, V6's order
	LI	R7,5
C1	TB	12			RRQ
	JNE	C1
	TB	0			break line: reads 1, not a read of the character
	JEQ	C2
	INC	R6
C2	LI	R12,>0010
	STCR	R4,8			status bits 8-15: not a read of the character
	CLR	R12
	ANDI	R4,>1000		RRQ (bit 12: field bit 4, the first bit is the LSB)
	JNE	C2A
	INC	R6
C2A	SBZ	12			as tty0int: clears RRQ before the read
	LI	R5,200			as the dispatch to acarint: a delay
D1	DEC	R5
	JNE	D1
	STCR	R3,8			as acarint
	SRL	R3,8
	MOV	R3,*R9+
	DEC	R7
	JNE	C1
* part 2: two characters, read first
	LI	R7,2
C5	TB	12
	JNE	C5
	STCR	R3,8
	SRL	R3,8
	MOV	R3,*R9+
	LI	R5,200
D3	DEC	R5
	JNE	D3
	SBZ	12			then clear RRQ
	DEC	R7
	JNE	C5
* part 3: discard one character without reading it
C3	TB	12
	JNE	C3
	SBZ	12			clear RRQ, no read
C4	TB	12			the next one comes after RX_HOLD
	JNE	C4
	STCR	R3,8
	SRL	R3,8
	MOV	R3,*R9+
	SBZ	12
	MOV	R6,@>0200
	LI	R0,1
	MOV	R0,@>0202
	IDLE
	AORG	>FFFC
	DATA	>0100,START
	END
