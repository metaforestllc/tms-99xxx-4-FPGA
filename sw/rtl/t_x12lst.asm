	IDT	'TX12LS'
* 990/12 list searches where sim990 cannot check the spec (spec §6.7,
* §13.4), RTL only:
*  - an empty list (the pair holds the terminal link): pair unchanged,
*    EQ reset (sim990 still tests the first block);
*  - an interrupt between blocks: the pair holds the checkpoint, the
*    saved PC is the instruction, and it finishes after the interrupt;
*    the mode-3 increments happen once. The testbench raises level 5 a
*    set number of clocks after SBO 5 at CRU >0C20; the handler logs
*    from >0280 whether the checkpoint was inside the list, and the
*    saved PC;
*  - a reserved condition (10-15): illegal opcode, nothing written
*    (sim990 searches to the end);
*  - SLSP in user mode: privileged violation;
*  - SLSP above 64K: blocks in the boot ROM, physical >1FFF00 and
*    >1FFF40 (biases >FFF8, >FFFA), link after the compare word.
* STAT logs EQ only (SLSL and SLSP change no other status bit).
* The level-2 handler logs the saved PC and the error register from
* >02C0 and clears it.
* MODEL 12
* DUMP >0200 104
* EXPECT >0200 >0000	empty list: EQ reset
* EXPECT >0202 >FFFF	... pair unchanged
* EXPECT >0204 >1234
* EXPECT >0206 >2000	interrupted search: EQ
* EXPECT >0208 >05DA	... the last block (59)
* EXPECT >020A >05D2	... and the one before
* EXPECT >020C >000A	... source +10 once
* EXPECT >020E >0004	... destination +4 once
* EXPECT >0280 >0001	handler: checkpoint inside the list
* EXPECT >0282 LS1	handler: saved PC, the SLSL
* EXPECT >0210 >0402	reserved condition: pair unchanged
* EXPECT >0212 >FFFF
* EXPECT >02C0 RV1	level 2: saved PC after the SLSL
* EXPECT >02C2 >2001	... illegal opcode, CPU ID 1
* EXPECT >0214 >2000	SLSP into the boot ROM: EQ
* EXPECT >0216 >FFFA	... the second block
* EXPECT >0218 >FFF8	... the first
* EXPECT >02C4 PV1	level 2: saved PC after the SLSP in user mode
* EXPECT >02C6 >4001	... privileged violation, CPU ID 1
* EXPECT >021A >0024	... pair unchanged
* EXPECT >021C >0000	nothing more logged
* EXPECT >0284 >0000	by level 5
* EXPECT >02C8 >0000	nor by level 2
	COPY	../core/regs.inc
	AORG	>FC00
START	LI	R1,>0180		level 5: WP >0180, PC H5
	MOV	R1,@>0014
	LI	R1,H5
	MOV	R1,@>0016
	LI	R1,>0280
	MOV	R1,@>018A		its R5: log pointer
	LI	R1,>01A0		level 2: WP >01A0, PC H2
	MOV	R1,@>0008
	LI	R1,H2
	MOV	R1,@>000A
	LI	R1,>02C0
	MOV	R1,@>01B4		its R10: log pointer
	LI	R1,>01C0		XOP 1: WP >01C0, PC DONE
	MOV	R1,@>0044
	LI	R1,DONE
	MOV	R1,@>0046
	LI	R1,>0200		clear >0200->07FF
CLR1	CLR	*R1+
	CI	R1,>0800
	JL	CLR1
* a list of 60 blocks at >0402 + 8i, link at -2, compare word i
	LI	R1,>0402
	CLR	R2
MK1	MOV	R2,*R1			compare word
	MOV	R1,R3
	AI	R3,8
	MOV	R3,@-2(R1)		link to the next block
	AI	R1,8
	INC	R2
	CI	R2,60
	JL	MK1
	SETO	@-10(R1)		last link: terminal
	LI	R5,>0200
	LIMI	5
* empty list
	LI	R0,>FFFF
	MOV	R0,@>0300
	LI	R0,>1234
	MOV	R0,@>0302
	C	R0,R0
	SLSL	EQ,@LSCB1,@>0300
	BL	@STAT			000
	MOV	@>0300,*R5+		>FFFF
	MOV	@>0302,*R5+		>1234
* interrupted search for 59, mode 3 both
	LI	R0,>0402
	MOV	R0,@>0300
	SETO	@>0302
	LI	R7,LSCB1
	LI	R9,>0300
	LI	R1,150
	BL	@ARM
LS1	SLSL	EQ,*R7+,*R9+
	BL	@STAT			EQ
	MOV	@>0300,*R5+		>05DA
	MOV	@>0302,*R5+		>05D2
	AI	R7,-LSCB1
	MOV	R7,*R5+			10
	AI	R9,->0300
	MOV	R9,*R5+			4
* reserved condition 10
	LI	R0,>0402
	MOV	R0,@>0300
	SETO	@>0302
	DATA	>0021,>A820,LSCB1,>0300	SLSL 10,@LSCB1,@>0300
RV1	MOV	@>0300,*R5+		>0402
	MOV	@>0302,*R5+		>FFFF
* SLSP into the boot ROM (physical >1FFF00, >1FFF40)
	LI	R0,>FFF8
	MOV	R0,@>0304
	SETO	@>0306
	SLSP	EQ,@LSCB2,@>0304
	BL	@STAT			EQ
	MOV	@>0304,*R5+		>FFFA
	MOV	@>0306,*R5+		>FFF8
* SLSP in user mode: privileged violation, then XOP 1 back
	LI	R0,>0024
	MOV	R0,@>0304
	LIMI	0
	LI	R0,USR
	MOV	R0,R14
	LI	R0,>0102		user mode (ST7), mask 2
	MOV	R0,R15
	LI	R0,>0100
	MOV	R0,R13
	RTWP
USR	SLSP	EQ,@LSCB1,@>0304
PV1	MOV	@>0304,*R5+		>0024
	XOP	R0,1
DONE	LIMI	0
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
* level 5: log whether the checkpoint was inside the list, the saved PC
H5	MOV	@>0300,R1
	CLR	R2
	CI	R1,>0402
	JLE	H5A
	CI	R1,>05DA
	JHE	H5A
	INC	R2
H5A	MOV	R2,*R5+
	MOV	R14,*R5+
	LI	R12,>0C00
	SBZ	5
	RTWP
* level 2: log the saved PC and the error register, clear it
H2	MOV	R14,*R10+
	LI	R12,>1FC0
	STCR	*R10+,0
	CLR	R1
	LDCR	R1,0
	RTWP
* control blocks: link disp, compare disp, value, mask, terminal
LSCB1	DATA	-2,0,59,>FFFF,-1
LSCB2	DATA	2,0,>2222,>FFFF,-1
* SLSP blocks in the ROM: compare word, then the link
	AORG	>FF00
	DATA	>1111,>FFFA
	AORG	>FF40
	DATA	>2222,>FFFF
	AORG	>FFFC
	DATA	>0100,START
	END
