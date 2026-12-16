	IDT	'T12LST'
* 990/12 list searches (format 20, decision 66): SLSL and SLSP.
* The Asm Ref SLSL example (match at the second block), the conditions,
* end of the list, a match on the first block, a register pair, autoincrement,
* odd displacements, and SLSP over biases (physical = bias * >20).
* Avoided (spec §13.4): an empty list (sim990 still tests the first block),
* the reserved conditions 10-15 (the manual traps; sim990 searches on),
* SLSP with ST8 = 1 (sim990 then searches logical addresses), interrupts.
* Lists are built in RAM from a table of address, value pairs.
* Results through R5 from >0200.
* MODEL 12
* DUMP >0200 64
	COPY	regs.inc
	AORG	>FC00
START	LI	R1,INIT
INI1	MOV	*R1+,R2
	MOV	*R1+,*R2
	CI	R1,INITE
	JL	INI1
	LI	R5,>0200
* the Asm Ref example: bit 15 set, found at the second block
	LI	R0,>0402
	MOV	R0,@>0300
	SETO	@>0302
	SLSL	EQ,@LSCB1,@>0300
	STST	R6
	MOV	R6,*R5+			EQ
	MOV	@>0300,*R5+		>0412
	MOV	@>0302,*R5+		>0402
* match on the first block: pair unchanged, EQ set
	LI	R0,>0402
	MOV	R0,@>0300
	SETO	@>0302
	C	R0,R0			EQ set first ...
	SLSL	NE,@LSCB0,@>0300	... A (>2000) is NE 0
	STST	R6
	MOV	R6,*R5+
	MOV	@>0300,*R5+		>0402
	MOV	@>0302,*R5+		-1
* end of the list: no block has bit 1; EQ reset
	LI	R0,>0402
	MOV	R0,@>0300
	SETO	@>0302
	SLSL	EQ,@LSCB2,@>0300
	STST	R6
	MOV	R6,*R5+			not EQ
	MOV	@>0300,*R5+		-1 (terminal)
	MOV	@>0302,*R5+		>0432 (last block)
* every condition, value >0801 under mask >FFFF, from A, into R2,R3
* (A >2000, B >0801, C >8005, D >0040)
	LI	R2,>0402
	SETO	R3
	SLSL	EQ,@LSCBC,R2
	STST	R6
	MOV	R6,*R5+
	MOV	R2,*R5+
	MOV	R3,*R5+
	LI	R2,>0402
	SETO	R3
	SLSL	NE,@LSCBC,R2
	STST	R6
	MOV	R6,*R5+
	MOV	R2,*R5+
	MOV	R3,*R5+
	LI	R2,>0402
	SETO	R3
	SLSL	HE,@LSCBC,R2
	STST	R6
	MOV	R6,*R5+
	MOV	R2,*R5+
	MOV	R3,*R5+
	LI	R2,>0402
	SETO	R3
	SLSL	L,@LSCBC,R2
	STST	R6
	MOV	R6,*R5+
	MOV	R2,*R5+
	MOV	R3,*R5+
	LI	R2,>0402
	SETO	R3
	SLSL	GE,@LSCBC,R2
	STST	R6
	MOV	R6,*R5+
	MOV	R2,*R5+
	MOV	R3,*R5+
	LI	R2,>0402
	SETO	R3
	SLSL	LT,@LSCBC,R2
	STST	R6
	MOV	R6,*R5+
	MOV	R2,*R5+
	MOV	R3,*R5+
	LI	R2,>0402
	SETO	R3
	SLSL	LE,@LSCBC,R2
	STST	R6
	MOV	R6,*R5+
	MOV	R2,*R5+
	MOV	R3,*R5+
	LI	R2,>0402
	SETO	R3
	SLSL	H,@LSCBC,R2
	STST	R6
	MOV	R6,*R5+
	MOV	R2,*R5+
	MOV	R3,*R5+
	LI	R2,>0402
	SETO	R3
	SLSL	LTE,@LSCBC,R2
	STST	R6
	MOV	R6,*R5+
	MOV	R2,*R5+
	MOV	R3,*R5+
	LI	R2,>0402
	SETO	R3
	SLSL	GT,@LSCBC,R2
	STST	R6
	MOV	R6,*R5+
	MOV	R2,*R5+
	MOV	R3,*R5+
* autoincrement: source +10, destination +4
	LI	R0,>0402
	MOV	R0,@>0300
	SETO	@>0302
	LI	R7,LSCB1
	LI	R9,>0300
	SLSL	EQ,*R7+,*R9+
	AI	R7,-LSCB1
	MOV	R7,*R5+			10
	AI	R9,->0300
	MOV	R9,*R5+			4
	MOV	@>0300,*R5+		>0412
* odd displacements (the LSB is ignored): link -1, compare 3
	LI	R2,>0402
	SETO	R3
	SLSL	EQ,@LSCB3,R2		compare word at node+2
	STST	R6
	MOV	R6,*R5+
	MOV	R2,*R5+			>0422 (its +2 holds >0055)
	MOV	R3,*R5+			>0412
* SLSP, as the Asm Ref example: NE on bit 15, the second block
	LI	R0,>0024
	MOV	R0,@>0304
	SETO	@>0306
	SLSP	NE,@LSCB4,@>0304
	STST	R6
	MOV	R6,*R5+			EQ
	MOV	@>0304,*R5+		>0026
	MOV	@>0306,*R5+		>0024
* SLSP to the end of the list
	LI	R0,>0024
	MOV	R0,@>0304
	SETO	@>0306
	SLSP	LT,@LSCB5,@>0304	none below >8000 signed
	STST	R6
	MOV	R6,*R5+
	MOV	@>0304,*R5+		-1
	MOV	@>0306,*R5+		>0028
* SLSP, mode 3 both, compare displacement +2
	LI	R2,>0024
	SETO	R3
	LI	R7,LSCB6
	LI	R9,R2*2+>0100
	SLSP	HE,*R7+,*R9+
	STST	R6
	MOV	R6,*R5+
	MOV	R2,*R5+			>0028 (+2 holds >7777)
	MOV	R3,*R5+			>0026
	AI	R7,-LSCB6
	MOV	R7,*R5+			10
	AI	R9,-(R2*2+>0100)
	MOV	R9,*R5+			4
	LIMI	0
	IDLE
* control blocks: link disp, compare disp, value, mask, terminal
LSCB1	DATA	-2,0,1,1,-1
LSCB0	DATA	-2,0,0,>FFFF,-1
LSCB2	DATA	-2,0,2,2,-1
LSCBC	DATA	-2,0,>0801,>FFFF,-1
LSCB3	DATA	-1,3,>0055,>00FF,-1
LSCB4	DATA	-2,0,1,1,-1
LSCB5	DATA	-2,0,>8000,>FFFF,-1
LSCB6	DATA	-2,2,>7000,>F000,-1
* the lists: SLSL blocks A >0402, B >0412, C >0422, D >0432 (link at -2);
* SLSP blocks at biases >0024, >0026, >0028 (>0480, >04C0, >0500)
INIT	DATA	>0400,>0412,>0402,>2000,>0404,>1111
	DATA	>0410,>0422,>0412,>0801,>0414,>2222
	DATA	>0420,>0432,>0422,>8005,>0424,>0055
	DATA	>0430,>FFFF,>0432,>0040,>0434,>4444
	DATA	>047E,>0026,>0480,>0801,>0482,>3333
	DATA	>04BE,>0028,>04C0,>0800,>04C2,>6666
	DATA	>04FE,>FFFF,>0500,>8000,>0502,>7777
INITE
	AORG	>FFFC
	DATA	>0100,START
	END
