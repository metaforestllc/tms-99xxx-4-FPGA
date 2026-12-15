	IDT	'TLDSC'
* LDS and LDD with their map block in RAM, where memsys caches map-file
* words (spec §9.1): the block is changed between loads by a word write, a
* byte write and a workspace register write, and each later load must see
* the change. Operand modes: symbolic, indirect, autoincrement, indexed and
* register (the map words are then R8-R13). Two pages of physical memory
* under map 2: B1 = >0800 (physical >10000) and >0808 (>10100). Physical
* memory stays under 256K (sim990's default size). The 990/12 had an LDS bug
* with its workspace cache (Asm Ref §3.75 note; docs/lds-ldd-hardware-
* design-note.md asks for this test).
* DUMP >0200 32
	COPY	regs.inc
	AORG	>FC00
START	LI	R5,>0200
	LI	R1,MAP0
	LMF	R1,0
* the map block in RAM at >0400: L1 B1 L2 B2 L3 B3, B1 = >0800
	LI	R1,>0400
	CLR	*R1+
	LI	R2,>0800
	MOV	R2,*R1+
	CLR	*R1+
	CLR	*R1+
	CLR	*R1+
	CLR	*R1+
	LI	R12,>1FA0
	SBO	3			mapping on
* >1111 to physical >10300 (symbolic operand)
	LI	R1,>1111
	LDD	@>0400
	MOV	R1,@>0300
* a word write changes B1 to >0808: >2222 to physical >10400
	LI	R2,>0808
	MOV	R2,@>0402
	LI	R1,>2222
	LDD	@>0400
	MOV	R1,@>0300
* read both back: indirect operand (B1 >0808), then a byte write puts B1
* back to >0800 and an autoincrement operand loads it
	LI	R8,>0400
	LDS	*R8
	MOV	@>0300,*R5+		>2222
	MOVB	@B00,@>0403		B1 = >0800
	LDS	*R8+
	MOV	@>0300,*R5+		>1111
	MOV	R8,*R5+			>0402
* indexed operand, after a byte write back to >0808
	MOVB	@B08,@>0403
	LI	R4,>0010
	LDS	@>03F0(R4)
	MOV	@>0300,*R5+		>2222
* register operand: R8-R13 are the map block (workspace >0100)
	CLR	R8
	LI	R9,>0800
	CLR	R10
	CLR	R11
	CLR	R12
	CLR	R13
	LDS	R8
	MOV	@>0300,*R5+		>1111
	LI	R9,>0808		a workspace write changes B1
	LDS	R8
	MOV	@>0300,*R5+		>2222
* the workspace's words by address: the same block, read as memory
	LDS	@>0110
	MOV	@>0300,*R5+		>2222
	LI	R1,>0800
	MOV	R1,@>0112		a memory write to R9
	MOV	R9,*R5+			>0800
	LDS	R8
	MOV	@>0300,*R5+		>1111
	LI	R12,>1FA0
	SBZ	3			mapping off
	LIMI	0
	IDLE
B00	BYTE	>00
B08	BYTE	>08
	EVEN
* map file 0: no limits, no bias
MAP0	DATA	>0000,>0000,>0000,>0000,>0000,>0000
	AORG	>FFFC
	DATA	>0100,START
	END
