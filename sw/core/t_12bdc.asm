	IDT	'T12BDC'
* 990/12 BDC and DBC (decision 66): the Asm Ref examples, negative
* values, zero, overflow, invalid characters, counts from R0, odd
* addresses and autoincrement.
* Kept to what sim990 3.6.0 converts correctly (spec §13.4): BDC sources
* of at most 6 bytes, DBC strings of at most 16 characters, and no
* string with both a plus and a minus sign. sim990 takes DBC's A> from
* the result's last byte, so those agree with the first byte here.
* Status words through R5 from >0200; results from >0240.
* MODEL 12
* DUMP >0200 128
	COPY	regs.inc
	AORG	>FC00
START	LI	R5,>0200
	LI	R1,>0240
	LI	R2,>2020		fill the result area with blanks
FILL	MOV	R2,*R1+
	CI	R1,>0300
	JNE	FILL
* BDC: the Asm Ref example, >000200 = 512
	BDC	@BIN1,@>0240,3		'  512+'
	STST	R6
	MOV	R6,*R5+
* BDC: -2, zero, -128 into two characters (OV), from R0, odd address
	BDC	@BIN2,@>0246,2		'  2-'
	STST	R6
	MOV	R6,*R5+
	BDC	@BIN3,@>024A,2		'  0+'
	STST	R6
	MOV	R6,*R5+
	BDC	@BIN4,@>024E,1		'8-', OV
	STST	R6
	MOV	R6,*R5+
	LI	R0,>0004
	BDC	@BIN5,@>0251,0		1000000 in 4 bytes: ' 1000000+'?
	STST	R6
	MOV	R6,*R5+
* BDC: six bytes, too many digits (OV); autoincrement
	LI	R3,BIN6
	LI	R4,>0260
	BDC	*R3+,*R4+,6
	STST	R6
	MOV	R6,*R5+
	MOV	R3,*R5+
	MOV	R4,*R5+
	BDC	@BIN7,@>026C,6		'      -12345' fits
	STST	R6
	MOV	R6,*R5+
* DBC: the Asm Ref example
	DBC	@DEC1,@>0280,3		'    2-' -> >FFFFFE
	STST	R6
	MOV	R6,*R5+
* DBC: sixteen digits into eight bytes, autoincrement
	LI	R3,DEC2
	LI	R4,>0284
	DBC	*R3+,*R4+,8
	STST	R6
	MOV	R6,*R5+
	MOV	R3,*R5+
	MOV	R4,*R5+
* DBC: truncated to one byte, an invalid character (OV), zero, odd
	DBC	@DEC3,@>0291,1		'70' -> >46
	STST	R6
	MOV	R6,*R5+
	DBC	@DEC4,@>0292,2		' 1X5' -> 15, OV
	STST	R6
	MOV	R6,*R5+
	LI	R0,>0003
	DBC	@DEC5,@>0295,0		'   00 ' -> 0
	STST	R6
	MOV	R6,*R5+
	DBC	@DEC6,@>0298,4		'-1000000' -> >FFF0BDC0
	STST	R6
	MOV	R6,*R5+
	LIMI	0
	IDLE
BIN1	BYTE	>00,>02,>00
BIN2	BYTE	>FF,>FE
BIN3	BYTE	>00,>00
BIN4	BYTE	>80
BIN5	BYTE	>00,>0F,>42,>40
BIN6	BYTE	>7F,>FF,>FF,>FF,>FF,>FF
BIN7	BYTE	>FF,>FF,>FF,>FF,>CF,>C7
DEC1	TEXT	'    2-'
DEC2	TEXT	'1234567890123520'
DEC3	TEXT	'70'
DEC4	TEXT	' 1X5'
DEC5	TEXT	'   00 '
DEC6	TEXT	'-1000000'
	AORG	>FFFC
	DATA	>0100,START
	END
