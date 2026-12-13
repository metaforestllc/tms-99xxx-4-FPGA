	IDT	'TCRU'
* CRU in privileged mode against the error register (>1FC0, reads >0002 on a
* 10A), the map control register (>1FA0, map enable off) and the panel
* (>1FE0, write only here). LDCR/STCR with byte and word fields, memory
* operands at even and odd addresses. Count 1 is avoided: sim990 treats it
* as a word transfer, the Asm Ref as a byte (spec §13.4).
* DUMP >0200 64
	COPY	regs.inc
	AORG	>FC00
START	LI	R5,>0200
	LI	R12,>1FC0
	STCR	R1,0			16 bits
	STCR	R2,8			byte into the left byte of R2
	STCR	R3,2
	STCR	R4,3
	MOV	R1,*R5+
	MOV	R2,*R5+
	MOV	R3,*R5+
	MOV	R4,*R5+
	SETO	@>0300
	STCR	@>0300,4		byte at even address
	STCR	@>0301,8		byte at odd address
	MOV	@>0300,*R5+
	STCR	*R5+,0
	TB	1			10A ID bit: EQ set
	STST	R6
	TB	0
	STST	R7
	TB	-1			R12 - 1 bit: not decoded, reads 0
	STST	R8
	MOV	R6,*R5+
	MOV	R7,*R5+
	MOV	R8,*R5+
	LI	R12,>1FA0
	TB	3			map enable: off
	STST	R6
	MOV	R6,*R5+
* panel: LDCR sets status from the operand
	LI	R12,>1FE0
	LI	R1,>8000
	LDCR	R1,0
	STST	R6
	LI	R1,>00FF
	LDCR	R1,8			left byte (>00): EQ
	STST	R7
	LDCR	@BYTES+1,8		odd byte >81: odd parity
	STST	R8
	SBO	11
	SBZ	11
	MOV	R6,*R5+
	MOV	R7,*R5+
	MOV	R8,*R5+
	LIMI	0
	IDLE
BYTES	DATA	>4281
	AORG	>FFFC
	DATA	>0100,START
	END
