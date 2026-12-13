	IDT	'TFMT1'
* Format I: SZC S C A MOV SOC and byte forms over a table of operand pairs,
* register-direct; then every addressing mode, byte merging at even and odd
* addresses, and autoincrement by 1 and 2.
* DUMP >0200 400
	COPY	regs.inc
	AORG	>FC00
START	LI	R5,>0200
* --- word forms, register direct: R2 = R2 op R1, store result and ST ---
	LI	R7,TSZC
OPLOOP	MOV	*R7+,R8			instruction to run (op R1,R2)
	JEQ	BYTES
	LI	R4,PAIRS
PLOOP	MOV	*R4+,R1
	MOV	*R4+,R2
	X	R8
	STST	R3
	MOV	R2,*R5+
	MOV	R3,*R5+
	CI	R4,PEND
	JL	PLOOP
	JMP	OPLOOP
* --- byte forms on registers (left bytes) ---
BYTES	LI	R7,TSZCB
BOP	MOV	*R7+,R8
	JEQ	MODES
	LI	R4,PAIRS
BPL	MOV	*R4+,R1
	MOV	*R4+,R2
	X	R8
	STST	R3
	MOV	R2,*R5+
	MOV	R3,*R5+
	CI	R4,PEND
	JL	BPL
	JMP	BOP
* --- addressing modes ---
MODES	LI	R6,>0380		scratch area
	LI	R1,>1111
	MOV	R1,*R6			*R destination
	MOV	*R6,R2			*R source
	A	*R6,R2
	LI	R9,>0380
	MOV	*R9+,*R9+		both autoincrement: >0380 -> >0382
	MOV	*R9+,R3
	MOV	@>0382,@>0384		symbolic
	LI	R10,4
	A	@>0380(R10),@>0382(R10)	indexed: >0384 + >0384 -> >0386? no: dst >0386
	S	@>0380(R10),R3
	SOC	@HIBIT,@>0386
	SZC	@HIBIT,@>0386
	C	@>0386,@>0384
	C	*R6,*R6
* byte merges at even and odd addresses
	LI	R1,>A5C3
	MOV	R1,@>0390
	LI	R1,>FFFF
	MOV	R1,@>0392
	MOVB	@>0391,@>0392		odd source, even destination
	MOVB	@>0390,@>0393		even source, odd destination
	LI	R9,>0390
	MOVB	*R9+,R2			left byte of R2; R9 +1
	MOVB	*R9+,R3			odd byte; R9 +1
	MOVB	R2,*R9+			to >0392
	MOVB	R3,*R9+			to >0393
	AB	@>0390,@>0391		byte add into odd address
	SB	@BYTE80,@>0390
	CB	@>0391,@>0390
	CB	R2,R3
	SOCB	@BYTE80,@>0393
	SZCB	@BYTE80,@>0393
	MOVB	@ZERO,R4		zero byte: EQ, even parity
	MOVB	@BYTE80,R4		parity odd
	LI	R9,>0394
	CLR	*R9
	MOVB	@BYTE80,*R9+		>0394 left
	MOVB	@BYTE80,*R9+		>0395 right
	A	R9,R9
	MOV	@>0390,*R5+
	MOV	@>0392,*R5+
	MOV	@>0394,*R5+
	MOV	@>0380,*R5+
	MOV	@>0382,*R5+
	MOV	@>0384,*R5+
	MOV	@>0386,*R5+
	LIMI	0
	IDLE
*
TSZC	SZC	R1,R2
	S	R1,R2
	C	R1,R2
	A	R1,R2
	MOV	R1,R2
	SOC	R1,R2
	DATA	0
TSZCB	SZCB	R1,R2
	SB	R1,R2
	CB	R1,R2
	AB	R1,R2
	MOVB	R1,R2
	SOCB	R1,R2
	DATA	0
PAIRS	DATA	>0000,>0000,>0001,>FFFF,>7FFF,>0001,>8000,>8000
	DATA	>8000,>0001,>FFFF,>0001,>1234,>5678,>00FF,>FF00
	DATA	>8001,>7FFF,>0080,>0080,>7F7F,>0101,>FFFF,>FFFF
	DATA	>4000,>C000,>0001,>0000,>0100,>7F00,>8000,>7FFF
	DATA	>0300,>0500,>FE00,>0200
PEND
HIBIT	DATA	>8000
BYTE80	DATA	>8000
ZERO	DATA	0
	AORG	>FFFC
	DATA	>0100,START
	END
