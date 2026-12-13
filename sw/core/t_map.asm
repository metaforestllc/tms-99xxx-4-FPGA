	IDT	'TMAP'
* LMF into map files 0 and 1, mapping on, LDS and LDD with MOV, a symbolic
* and an autoincrement operand through map 2, a register operand (not
* mapped), and LDS chained into LDD. Physical memory stays under 256K
* (sim990's default size).
* DUMP >0200 64
	COPY	regs.inc
	AORG	>FC00
START	LI	R5,>0200
	LI	R1,MAP0
	LMF	R1,0
	LI	R1,MAP1
	LMF	R1,1
	LI	R12,>1FA0
	SBO	3			mapping on
	TB	3
	STST	R6
	MOV	R6,*R5+
* write a pattern at physical >10300 through map 2 (B1 = >0800)
	LI	R1,>CAFE
	LDD	@MAP2
	MOV	R1,@>0300
	LI	R2,>0300
	LI	R3,>BEEF
	LDD	@MAP2
	MOV	R3,*R2+			autoincrement register read through map 0
	MOV	R2,*R5+
* read back through map 2, and check logical >0300 under map 0 is untouched
	LDS	@MAP2
	MOV	@>0300,R4
	MOV	R4,*R5+
	MOV	@>0300,*R5+
	LDS	@MAP2
	MOV	R4,R7			register source: not mapped
	MOV	R7,*R5+
* LDS then LDD: copy physical >10300 to physical >10302 (LDD's own operand
* is read through map 2, which LDS just loaded: same contents)
	LDS	@MAP2
	LDD	@MAP2
	MOV	@>0300,@>0302
	LDS	@MAP2
	MOV	@>0302,*R5+
	SBZ	3			mapping off
	MOV	@>0300,*R5+
	LIMI	0
	IDLE
* map files: L1 B1 L2 B2 L3 B3 (limits are one's complements)
MAP0	DATA	>0000,>0000,>0000,>0000,>0000,>0000
MAP1	DATA	>EFFF,>0100,>0000,>188F,>0000,>0000
MAP2	DATA	>0000,>0800,>0000,>0000,>0000,>0000
	AORG	>FFFC
	DATA	>0100,START
	END
