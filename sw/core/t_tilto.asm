	IDT	'TTILTO'
* TILINE timeout on physical memory that isn't there (spec §9; both sides
* have 512 KB, physical >000000->07FFFF).
* Part A, mask 0, as V6's clearimg sizes memory: write through map 2 with
* LDD to the last SRAM page (no error) and just past it (timeout), polling
* the error register with STCR 16 and clearing it with LDCR as V6 does.
* Part B, mask 15: a read of missing memory gives 0, and the level-2 trap
* is taken at the next instruction boundary.
* Reads of missing memory with mask < 2 are avoided: sim990 then reads the
* logical address instead.
* DUMP >0200 32
	COPY	regs.inc
	AORG	>FC00
START	LI	R1,>0180		level-2 vector: WP >0180, PC ERRH
	MOV	R1,@>0008
	LI	R1,ERRH
	MOV	R1,@>000A
	LI	R5,>0200
	LI	R1,MAP0
	LMF	R1,0
	LI	R12,>1FA0
	SBO	3			mapping on
	LI	R12,>1FC0
	LI	R1,>1234
* Part A
	LDD	@INMEM
	MOV	R1,@>0010		physical >7FFF0: exists
	STCR	R6,0
	MOV	R6,*R5+
	LDS	@INMEM
	MOV	@>0010,*R5+		read back through map 2
	LDD	@NOMEM
	MOV	R1,@>0010		physical >80010: missing
	STCR	R6,0			bit 15 (TILINE timeout) is the sign bit
	MOV	R6,*R5+
	JLT	A1
	SETO	*R5+			not reached
A1	CLR	R6
	LDCR	R6,0			clear the error register
	STCR	R6,0
	MOV	R6,*R5+
* Part B
	LIMI	15
	CLR	R4
	DEC	R4
	LDS	@NOMEM
	MOV	@>0010,R4		missing: reads 0, then the trap
	MOV	R4,*R5+			after the handler returns
	MOV	@>0200+28,*R5+		the handler's saved return PC
	LIMI	0
	IDLE
* level-2 handler: record the error register and the return PC, clear
* bit 15, return
ERRH	LI	R12,>1FC0
	STCR	R6,0
	MOV	R6,@>0200+26
	MOV	R14,@>0200+28
	SBZ	15
	RTWP
* map files: L1 B1 L2 B2 L3 B3
MAP0	DATA	>0000,>0000,>0000,>0000,>0000,>0000
INMEM	DATA	>0000,>3FFF,>0000,>0000,>0000,>0000	la + >7FFE0
NOMEM	DATA	>0000,>4000,>0000,>0000,>0000,>0000	la + >80000
	AORG	>FFFC
	DATA	>0100,START
	END
