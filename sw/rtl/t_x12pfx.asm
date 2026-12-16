	IDT	'TX12PF'
* 990/12 strings and list searches under an LDS or LDD prefix, broken off
* by an interrupt (spec §6.7), RTL only: the saved PC is the prefix, so the
* return runs LDS/LDD again and the instruction resumes from its
* checkpoint through map file 2 (as sim990 does for SLSL/SLSP; sim990
* never interrupts the format 12 strings).
* Map file 0 is the identity; map file 2 (block at >03E0) has B1 = >0800,
* so its logical >0000->FFFF is physical >10000->1FFFF. A resume without
* the prefix would put the rest of the string, or search the list, in
* map file 0 and the checks below would fail.
* The testbench raises level 5 a set number of clocks after SBO 5 at CRU
* >0C20 (delay by LDCR 16 at >0C40); the level-5 handler logs the saved
* PC from >0280.
* MODEL 12
* DUMP >0200 72
* EXPECT >0200 >2000	LDD MOVS 200 into map 2, read back by LDS CS: EQ
* EXPECT >0202 >0000	... nothing reached map 0's >0600-06C7
* EXPECT >0280 P1	handler: saved PC, the LDD
* EXPECT >0204 >2000	LDS MOVS 200 out of map 2 to >0700, CS: EQ
* EXPECT >0282 P2	handler: saved PC, the LDS
* EXPECT >0206 >2000	LDD SLSL over 60 blocks in map 2: EQ
* EXPECT >0208 >09DA	... the last block (59)
* EXPECT >020A >09D2	... and the one before
* EXPECT >0284 P3	handler: saved PC, the LDD
* EXPECT >0286 >0000	nothing more logged
	COPY	../core/regs.inc
	AORG	>FC00
START	LI	R1,>0180		level 5: WP >0180, PC H5
	MOV	R1,@>0014
	LI	R1,H5
	MOV	R1,@>0016
	LI	R1,>0280
	MOV	R1,@>018A		its R5: log pointer
	LI	R1,>0200		clear >0200->0FFF
CLR1	CLR	*R1+
	CI	R1,>1000
	JL	CLR1
	LI	R1,MAP0
	LMF	R1,0
	LI	R1,>0800		map file 2 block: B1 = >0800
	MOV	R1,@>03E2
	LI	R12,>1FA0
	SBO	3			mapping on
* 200 bytes 1, 2, 3 ... at >0500
	LI	R1,>0500
	LI	R2,>0100
MK1	MOVB	R2,*R1+
	AI	R2,>0100
	CI	R1,>0500+200
	JL	MK1
	LI	R5,>0200
	LIMI	5
* LDD MOVS: map 0 >0500 to map 2 >0600 (physical >10600)
	SETO	R8
	LI	R0,200
	LI	R1,400
	BL	@ARM
P1	LDD	@>03E0
	MOVS	@>0500,@>0600,,R8
	LI	R0,200
	SETO	R8
	LDS	@>03E0
	CS	@>0600,@>0500,,R8
	BL	@STAT			EQ
	LI	R1,>0600		map 0 >0600->06C7 untouched
	CLR	R2
OR1	SOC	*R1+,R2
	CI	R1,>06C8
	JL	OR1
	MOV	R2,*R5+			0
* LDS MOVS: map 2 >0600 back to map 0 >0700
	LI	R0,200
	SETO	R8
	LI	R1,400
	BL	@ARM
P2	LDS	@>03E0
	MOVS	@>0600,@>0700,,R8
	LI	R0,200
	SETO	R8
	CS	@>0700,@>0500,,R8
	BL	@STAT			EQ
* a list of 60 blocks at >0802 + 8i in map 0, copied into map 2 by LDD
* MOVS, then wiped in map 0; the pair is at >0300 in map 2
	LI	R1,>0802
	CLR	R2
MK2	MOV	R2,*R1
	MOV	R1,R3
	AI	R3,8
	MOV	R3,@-2(R1)
	AI	R1,8
	INC	R2
	CI	R2,60
	JL	MK2
	SETO	@-10(R1)		last link: terminal
	LI	R0,>0802		the pair, at >0300
	MOV	R0,@>0300
	SETO	@>0302
	LI	R0,480
	SETO	R8
	LDD	@>03E0
	MOVS	@>0800,@>0800,,R8
	LI	R0,4
	SETO	R8
	LDD	@>03E0
	MOVS	@>0300,@>0300,,R8
	LI	R1,>0800		wipe map 0's copy
CLR2	CLR	*R1+
	CI	R1,>0800+480
	JL	CLR2
	CLR	@>0300
	CLR	@>0302
	LI	R1,150
	BL	@ARM
P3	LDD	@>03E0
	SLSL	EQ,@LSCB1,@>0300
	BL	@STAT			EQ
	LDS	@>03E0
	MOV	@>0300,*R5+		>09DA
	LDS	@>03E0
	MOV	@>0302,*R5+		>09D2
	LIMI	0
	IDLE
* ARM: raise level 5 after R1 clocks
ARM	LI	R12,>0C40
	LDCR	R1,0
	LI	R12,>0C20
	SBO	5
	B	*R11
* STAT: log EQ
STAT	STST	R6
	ANDI	R6,>2000
	MOV	R6,*R5+
	B	*R11
* level 5: log the saved PC
H5	MOV	R14,*R5+
	LI	R12,>0C00
	SBZ	5
	RTWP
LSCB1	DATA	-2,0,59,>FFFF,-1
MAP0	DATA	>0000,>0000,>0000,>0000,>0000,>0000
	AORG	>FFFC
	DATA	>0100,START
	END
