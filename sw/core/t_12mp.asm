	IDT	'T12MP'
* 990/12 multiple-precision instructions (decision 66): AM SM ANDM ORM
* XORM SWPM CNTO LTO RTO NRM (format 11), SLAM SRAM (format 13), EP
* (format 21). The examples from the Asm Ref pages, plus carries,
* overflows, odd addresses, counts from R0 and autoincrement.
* Avoided (sim990 differs, spec §13.4): SM with a borrow into a most
* significant destination byte of >00 or >80; NRM of a negative field
* that needs no shift (C).
* Fields are copied from INIT to >0300 first; results through R5 from >0200.
* MODEL 12
* DUMP >0200 192
	COPY	regs.inc
	AORG	>FC00
START	LI	R5,>0200
	LI	R1,INIT
	LI	R2,>0300
	LI	R3,56
CPY	MOV	*R1+,*R2+
	DEC	R3
	JNE	CPY
* AM: four bytes, no carry out
	AM	@>0300,@>0304,4
	STST	R6
	MOV	R6,*R5+
* AM: overflow, then carry out to zero
	AM	@>030A,@>0308,2		>7FFF + 1
	STST	R6
	MOV	R6,*R5+
	AM	@>030E,@>030C,2		>FFFF + 1
	STST	R6
	MOV	R6,*R5+
* AM: odd addresses, three bytes
	AM	@>0311,@>0317,3
	STST	R6
	MOV	R6,*R5+
* AM: count from R0, autoincrement by the count
	LI	R0,>0005
	LI	R3,>0310
	LI	R4,>0316
	AM	*R3+,*R4+
	STST	R6
	MOV	R6,*R5+
	MOV	R3,*R5+
	MOV	R4,*R5+
* SM: borrows through the middle bytes, and a borrow out
	SM	@>031C,@>0320,4
	STST	R6
	MOV	R6,*R5+
	SM	@>0324,@>0326,2
	STST	R6
	MOV	R6,*R5+
* ANDM ORM XORM on registers
	LI	R1,>F0F0
	LI	R2,>3C3C
	LI	R6,>FF00
	LI	R7,>1234
	LI	R8,>5678
	LI	R9,>9ABC
	ANDM	R1,R7,3			R7, high byte of R8
	STST	R6
	MOV	R6,*R5+
	ORM	R1,R8,2
	STST	R6
	MOV	R6,*R5+
	XORM	R1,R9,2
	STST	R6
	MOV	R6,*R5+
	MOV	R7,*R5+
	MOV	R8,*R5+
	MOV	R9,*R5+
	LI	R1,>00FF
	LI	R2,>00FF
	XORM	R1,R2,2
	STST	R6
	MOV	R6,*R5+			EQ
* SWPM: the Asm Ref example
	SWPM	@>0328,@>0330,8
	STST	R6
	MOV	R6,*R5+
* CNTO: the Asm Ref example
	LI	R4,>4312
	LI	R5,>1136
	LI	R7,>2157
	CNTO	R4,R7,3
	STST	R6
	LI	R5,>0200+36
	MOV	R6,*R5+
	MOV	R7,*R5+			>215E
* LTO, RTO: the Asm Ref examples
	LTO	@>0338,@>033C,4
	STST	R6
	MOV	R6,*R5+
	RTO	@>033E,@>0342,4
	STST	R6
	MOV	R6,*R5+
* LTO: the first bit, and a byte count from R0
	LI	R0,>0002
	LI	R7,>8000
	LI	R8,>0010
	LTO	R7,R8
	MOV	R8,*R5+			unchanged
* NRM: the Asm Ref example, then a negative field
	LI	R0,3
	LI	R4,>0344
	LI	R7,>0400
	NRM	*R4,R7
	STST	R6
	MOV	R6,*R5+
	MOV	R7,*R5+			>0403
	LI	R4,>0348
	CLR	R7
	NRM	*R4+,R7,2
	STST	R6
	MOV	R6,*R5+
	MOV	R7,*R5+			8
	MOV	R4,*R5+			>034A
* SLAM: the Asm Ref example, a sign change, a count from R0, no shift
	SLAM	@>034A,2,5
	STST	R6
	MOV	R6,*R5+
	SLAM	@>034C,4,2
	STST	R6
	MOV	R6,*R5+
	LI	R0,>0300
	SLAM	@>034C,4
	STST	R6
	MOV	R6,*R5+
	CLR	R0
	SLAM	@>034C,4
	STST	R6
	MOV	R6,*R5+
* SRAM
	SRAM	@>0350,4,5
	STST	R6
	MOV	R6,*R5+
	SRAM	@>0351,2,1
	STST	R6
	MOV	R6,*R5+
* EP: the Asm Ref example, a positive field with DC from R0, overflow
	EP	@>0354,@>035A,6,10
	STST	R6
	MOV	R6,*R5+
	LI	R0,>0400
	EP	@>0364,@>0366,2
	STST	R6
	MOV	R6,*R5+
	EP	@>0364,@>036A,4,2
	STST	R6
	MOV	R6,*R5+
	LIMI	0
	IDLE
INIT	DATA	>1234,>5678,>1111,>FFFF		>0300 A1, B1
	DATA	>7FFF,>0001,>FFFF,>0001		>0308
	DATA	>0102,>0304,>0506		>0310
	DATA	>1020,>3040,>5060		>0316
	DATA	>1000,>5678,>5000,>1234		>031C S1, D1
	DATA	>2000,>1000			>0324
	DATA	>F312,>2144,>1276,>D430		>0328 TAB
	DATA	>1134,>8417,>4480,>5326		>0330 NTAB
	DATA	>0000,>0200,>0A4A		>0338 TST, CNT
	DATA	>409A,>0000,>BFC7		>033E TEST, CNT
	DATA	>0A17,>4200,>FF80		>0344
	DATA	>1357,>4001,>0000		>034A BIT, BIT2
	DATA	>8421,>F00F			>0350
	DATA	>FB04,>2C18,>AA87		>0354 NUMBER
	DATA	0,0,0,0,0			>035A NUMBR2
	DATA	>1234,0,0,0,0,0			>0364
	AORG	>FFFC
	DATA	>0100,START
	END
