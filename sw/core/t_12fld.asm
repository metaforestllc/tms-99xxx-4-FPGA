	IDT	'T12FLD'
* 990/12 field instructions (decision 66): IOF (format 15), INSF, XV,
* XF (format 16). The Asm Ref examples, fields from R0, word pairs
* (P+W > 16), registers and autoincrement.
* Avoided (sim990 differs, spec §13.4): XF of a field whose first bit is
* 1 (status), IOF across two words, autoincrement of a word pair, and
* a symbolic word-pair source.
* Results through R5 from >0200.
* MODEL 12
* DUMP >0200 96
	COPY	regs.inc
	AORG	>FC00
START	LI	R5,>0200
	LI	R1,INIT
	LI	R2,>0300
	LI	R3,16
CPY	MOV	*R1+,*R2+
	DEC	R3
	JNE	CPY
* INSF: the Asm Ref example
	INSF	@>0300,@>0302,(3,6)	ROW >1823, CORE >3FC9
	STST	R6
	MOV	R6,*R5+
	MOV	@>0302,*R5+		>31C9
* IOF: the Asm Ref example, P from R0
	LI	R0,>00FF
	IOF	@>0304,(0,9)		>E72B
	MOV	@>0304,*R5+		>73AB
* XF: the Asm Ref XV example word; XV: the Asm Ref example
	XV	@>0306,@>0308,(7,7)	>0AEA
	STST	R6
	MOV	R6,*R5+
	MOV	@>0308,*R5+		>003A
	XV	@>0306,R7,(4,7)		field 1010111: negative
	STST	R6
	MOV	R6,*R5+
	MOV	R7,*R5+
	XF	@>0306,R7,(1,7)		field 0001010
	STST	R6
	MOV	R6,*R5+
	MOV	R7,*R5+
* P and W from R0
	LI	R0,>0305
	XF	@>0306,R8,(0,0)		P 3, W 5
	MOV	R8,*R5+
	LI	R0,>0000
	XV	@>0306,R8,(0,0)		P 0, W 16
	MOV	R8,*R5+
	XF	@>030A,R8,(0,0)		zero
	STST	R6
	MOV	R6,*R5+
* Word pairs: P+W > 16 (sim990 does not step over the address word of
* a symbolic word-pair source, so these use *R11)
	LI	R11,>030C
	XF	*R11,R8,(12,8)	>1234,>5678: 4 then 5
	MOV	R8,*R5+
	XV	*R11,R8,(10,12)	from bit 10 of >1234
	STST	R6
	MOV	R6,*R5+
	MOV	R8,*R5+
	LI	R9,>ABCD
	LI	R10,>EF01
	XV	*R11,R9,(15,9)
	MOV	R9,*R5+
	MOV	R10,*R5+		unchanged
	INSF	@>0310,@>0312,(14,6)	insert 101101 at 14
	STST	R6
	MOV	R6,*R5+
	MOV	@>0312,*R5+
	MOV	@>0314,*R5+
* Registers and autoincrement on words
	LI	R3,>030C
	LI	R4,>0316
	XF	*R3+,*R4+,(4,8)
	MOV	R3,*R5+			>030E
	MOV	R4,*R5+			>0318
	MOV	@>0316,*R5+		>0023
	LI	R1,>F00F
	LI	R2,>0005
	INSF	R2,R1,(4,8)
	STST	R6
	MOV	R6,*R5+
	MOV	R1,*R5+			>F05F
	LI	R3,>0304
	IOF	*R3+,(4,8)
	MOV	R3,*R5+
	MOV	@>0304,*R5+
	LI	R1,>8001
	IOF	R1,(0,0)		R0 = 0: P 0, W 16
	MOV	R1,*R5+
	LIMI	0
	IDLE
INIT	DATA	>1823,>3FC9,>E72B,>0AEA		>0300
	DATA	>FFFF,>0000,>1234,>5678		>0308
	DATA	>002D,>FFFF,>FFFF,>0000		>0310
	DATA	0,0,0,0				>0318
	AORG	>FFFC
	DATA	>0100,START
	END
