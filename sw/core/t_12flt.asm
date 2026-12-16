	IDT	'T12FLT'
* 990/12 floating point arithmetic (decision 66, spec §6.8): AR SR MR DR
* LR STR, AD SD MD DD LD STD (format 6), NEGR NEGD XIT (format 7). The Asm
* Ref's examples, then true zero, overflow, underflow, division by zero,
* unnormalized operands, a zero fraction with an exponent, the guard digit
* and operands whose exponents are far apart. Conversions and the
* addressing modes are in t_12fcv.
* Results through R12 from >0200: the status, then the FPA (STR or STD).
* MODEL 12
* DUMP >0200 160
	COPY	regs.inc
	AORG	>FC00
START	LI	R12,>0200
* AR: .00A + .3 (Asm Ref example)
	LR	@S3
	AR	@S00A
	BL	@SAVS
* AD (Asm Ref example)
	LD	@DA2
	AD	@DA1
	BL	@SAVD
* DR, MR, MD: 26 / 34 hex and 26 * 34 hex (Asm Ref examples)
	LR	@F26
	DR	@F34
	BL	@SAVS
	LR	@F26
	MR	@F34
	BL	@SAVS
	LD	@F26
	MD	@F34
	BL	@SAVD
* DD: 1/3 to 14 digits; MD: 1/3 * 3
	LD	@ONE
	DD	@THREE
	BL	@SAVD
	MD	@THREE
	BL	@SAVD
* SR, SD: equal values give a true zero; opposite signs add
	LR	@S3
	SR	@S3
	BL	@SAVS
	LD	@DA1
	SD	@DA1
	BL	@SAVD
	LR	@NEG5
	SR	@S00A
	BL	@SAVS
	LD	@DA2
	SD	@NEGD
	BL	@SAVD
* the guard digit: .100000 - .0FFFFFF (Asm Ref 2.8.6 style)
	LR	@G1
	SR	@G2
	BL	@SAVS
	LD	@GD1
	SD	@GD2
	BL	@SAVD
* a carry into a new digit
	LR	@BIGF
	AR	@BIGF
	BL	@SAVS
* exponents far apart: the smaller operand is lost
	LR	@S3
	AR	@TINY
	BL	@SAVS
* overflow and underflow
	LR	@MAXF
	AR	@MAXF
	BL	@SAVS
	LR	@MAXF
	MR	@MAXF
	BL	@SAVS
	LR	@MINF
	MR	@MINF
	BL	@SAVS
	LR	@MINF
	DR	@MAXF
	BL	@SAVS
	LD	@MINF
	SD	@MINU
	BL	@SAVD
* division by zero: the FPA is left as it is
	LR	@S3
	DR	@ZERO
	BL	@SAVS
	LD	@DA1
	DD	@ZERO
	BL	@SAVD
* zero operands
	LR	@ZERO
	MR	@S3
	BL	@SAVS
	LR	@ZERO
	DR	@S3
	BL	@SAVS
	LR	@ZERO
	AR	@NEG5
	BL	@SAVS
* unnormalized operands
	LR	@UN
	AR	@ZERO
	BL	@SAVS
	LR	@UN
	MR	@UN
	BL	@SAVS
	LD	@UND
	DD	@UN
	BL	@SAVD
* a zero fraction with an exponent
	LR	@ZX
	AR	@S3
	BL	@SAVS
	LR	@S3
	SR	@ZX
	BL	@SAVS
* LR LD of a negative, of zero; NEGR NEGD
	LR	@NEG5
	BL	@SAVS
	LD	@ZERO
	BL	@SAVD
	LR	@F26
	NEGR
	BL	@SAVS
	LD	@DA2
	NEGD
	BL	@SAVD
	LR	@ZERO
	NEGR
	BL	@SAVS
* XIT: nothing changes
	LR	@NEG5
	XIT
	BL	@SAVS
	LIMI	0
	IDLE

* Status, then the FPA: SAVS single, SAVD double; SAVC SAVCD after CIR
* CID CER CED (C OV masked); SAVI after CRI CDI (C masked, R0); SAVE
* after CRE CDE (C masked, R0-R1).
SAVS	STST	R6
	MOV	R6,*R12+
	STR	*R12+
	RT
SAVD	STST	R6
	MOV	R6,*R12+
	STD	*R12+
	RT
SAVC	STST	R6
	ANDI	R6,>E7FF
	MOV	R6,*R12+
	STR	*R12+
	RT
SAVCD	STST	R6
	ANDI	R6,>E7FF
	MOV	R6,*R12+
	STD	*R12+
	RT
SAVI	STST	R6
	ANDI	R6,>EFFF
	MOV	R6,*R12+
	MOV	R0,*R12+
	RT
SAVE	STST	R6
	ANDI	R6,>EFFF
	MOV	R6,*R12+
	MOV	R0,*R12+
	MOV	R1,*R12+
	RT

S3	DATA	>4030,>0000		.3
S00A	DATA	>3EA0,>0000		.00A
DA1	DATA	>4020,>0000,>0A00,>0000
DA2	DATA	>3F40,>0770,>AB00,>0000
F26	DATA	>4226,>0000,>0000,>0000
F34	DATA	>4234,>0000,>0000,>0000
ONE	DATA	>4110,>0000,>0000,>0000
THREE	DATA	>4130,>0000,>0000,>0000
NEG5	DATA	>C150,>0000,>0000,>0000
NEGD	DATA	>C312,>3456,>789A,>BCDE
G1	DATA	>4110,>0000
G2	DATA	>40FF,>FFFF
GD1	DATA	>4110,>0000,>0000,>0000
GD2	DATA	>40FF,>FFFF,>FFFF,>FFFF
BIGF	DATA	>4AF0,>0001
TINY	DATA	>3812,>3456
MAXF	DATA	>7FFF,>FFFF,>FFFF,>FFFF
MINF	DATA	>0010,>0000,>0000,>0000
MINU	DATA	>8010,>0000,>0000,>0001
ZERO	DATA	>0000,>0000,>0000,>0000
UN	DATA	>4400,>1234,>0000,>0000
UND	DATA	>4300,>0000,>5678,>9ABC
ZX	DATA	>4500,>0000
W1BFF	DATA	>1BFF
W8000	DATA	>8000
WM5	DATA	>FFFB
F30A	DATA	>4230,>A000,>0000,>0000	30.A
F3A	DATA	>4130,>A000		3.A
BIGI	DATA	>4510,>0000		>10000
M8000	DATA	>C480,>0000		->8000
BIGD	DATA	>4812,>3456,>789A,>BCDE
HUGE	DATA	>4910,>0000,>0000,>0000
M8E	DATA	>C880,>0000		-2^31
P8E	DATA	>4880,>0000		2^31
TBL	DATA	>4130,>0000,>4120,>0000,>4210,>0000
	AORG	>FFFC
	DATA	>0100,START
	END
