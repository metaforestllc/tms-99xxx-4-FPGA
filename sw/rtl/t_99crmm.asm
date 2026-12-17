	IDT	'T99CRM'
* RTL-only checks of the 99115A's CR and MM (spec §6.9; DM B.4,
* decision 70), written as DATA (asm990 has no mnemonics for them).
* Word 2: Td D Ts S in bits 4-15.
*  - CR: L> if the difference is not 0, A> if (SA) > (DA), EQ if equal,
*    C and OV reset (set beforehand by LST); signs, and an operand pair
*    whose difference overflows; mode 3 steps both registers by 4.
*  - MM: 32 x 32 unsigned into DA..DA+6; EQ if the product is 0, the other
*    bits reset; mode 3 steps the source by 4 and the destination by 8.
* Status words are masked to bits 0-4 (ANDI >F800).
* MODEL 99115A
* DUMP >0200 76
* EXPECT >0200 >8000
* EXPECT >0202 >C000
* EXPECT >0204 >2000
* EXPECT >0206 >8000
* EXPECT >0208 >C000
* EXPECT >020A >C000
* EXPECT >020C >8000
* EXPECT >020E >C000
* EXPECT >0210 >0004
* EXPECT >0212 >0004
* EXPECT >0214 >0000
* EXPECT >0216 >2000
* EXPECT >0218 >0004
* EXPECT >021A >0008
* EXPECT >021C >3333
* EXPECT >0280 >FFFF
* EXPECT >0282 >FFFE
* EXPECT >0284 >0000
* EXPECT >0286 >0001
* EXPECT >0288 >0000
* EXPECT >028A >0000
* EXPECT >028C >0000
* EXPECT >028E >0000
* EXPECT >0290 >0B00
* EXPECT >0292 >EA4E
* EXPECT >0294 >242D
* EXPECT >0296 >2080
	COPY	../core/regs.inc
	AORG	>FC00
START	LI	R5,>0200
* CR @SA,@DA (word 2 >0820), C and OV set before
	LI	R1,>1800
	LST	R1
	DATA	>0301,>0820,ONE,TWO	1.0 against 2.0: L>
	STST	R2
	ANDI	R2,>F800
	MOV	R2,*R5+
	DATA	>0301,>0820,TWO,ONE	2.0 against 1.0: L> A>
	STST	R2
	ANDI	R2,>F800
	MOV	R2,*R5+
	DATA	>0301,>0820,ONE,ONE	equal: EQ
	STST	R2
	ANDI	R2,>F800
	MOV	R2,*R5+
	DATA	>0301,>0820,MONE,ONE	-1.0 against 1.0: L>
	STST	R2
	ANDI	R2,>F800
	MOV	R2,*R5+
	DATA	>0301,>0820,ONE,MONE	1.0 against -1.0: L> A>
	STST	R2
	ANDI	R2,>F800
	MOV	R2,*R5+
	DATA	>0301,>0820,BIG,MBIG	the difference overflows: L> A>
	STST	R2
	ANDI	R2,>F800
	MOV	R2,*R5+
	DATA	>0301,>0820,MBIG,BIG	the same the other way: L>
	STST	R2
	ANDI	R2,>F800
	MOV	R2,*R5+
* CR *R2+,*R3+ (word 2 >0CF2)
	LI	R2,TWO
	LI	R3,ONE
	DATA	>0301,>0CF2
	STST	R4
	ANDI	R4,>F800
	MOV	R4,*R5+
	AI	R2,-TWO
	MOV	R2,*R5+
	AI	R3,-ONE
	MOV	R3,*R5+
* MM @SA,@>0280: >FFFFFFFF squared, status bits set before
	SETO	@>0280
	SETO	@>0282
	LI	R1,>F800
	LST	R1
	DATA	>0302,>0820,ALL1,>0280
	STST	R2
	ANDI	R2,>F800
	MOV	R2,*R5+
* MM with a zero source: EQ
	LI	R1,>FFFF
	MOV	R1,@>0288
	MOV	R1,@>028A
	DATA	>0302,>0820,ZERO,>0288
	STST	R2
	ANDI	R2,>F800
	MOV	R2,*R5+
* MM *R2+,*R3+: >12345678 x >9ABCDEF0
	LI	R2,M1
	LI	R3,>0290
	MOV	@M2,*R3
	MOV	@M2+2,@2(R3)
	DATA	>0302,>0CF2
	AI	R2,-M1
	MOV	R2,*R5+
	AI	R3,->0290
	MOV	R3,*R5+
	LI	R1,>3333
	MOV	R1,*R5+
	LIMI	0
	IDLE
ONE	DATA	>4110,>0000
TWO	DATA	>4120,>0000
MONE	DATA	>C110,>0000
BIG	DATA	>7F80,>0000
MBIG	DATA	>FF80,>0000
ALL1	DATA	>FFFF,>FFFF
ZERO	DATA	0,0
M1	DATA	>1234,>5678
M2	DATA	>9ABC,>DEF0
	AORG	>FFFC
	DATA	>0100,START
	END
