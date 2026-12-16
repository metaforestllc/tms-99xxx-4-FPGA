	IDT	'T12STR'
* 990/12 string moves (format 12, decision 66): MOVS, MVSR, MVSK, POPS,
* PSHS. Lengths from C, R0 and tags; registers, odd addresses and
* autoincrement; the Asm Ref MVSR, PSHS and POPS examples (addresses
* >23xx moved to >03xx + >20). CK is R8, set to -1 before each.
* Avoided (sim990 differs, spec §13.4): CK other than -1, stack
* overflow, tagged MVSR, interrupts (t_x12str).
* Results through R5 from >0200.
* MODEL 12
* DUMP >0200 76
	COPY	regs.inc
	AORG	>FC00
START	LI	R5,>0200
	LI	R1,>0300		clear >0300->03FF
CLR1	CLR	*R1+
	CI	R1,>0400
	JNE	CLR1
	SETO	R8
* MOVS, C = 6: positive first byte
	MOVS	@S1,@>0300,6,R8
	STST	R6
	MOV	R6,*R5+			L> A>
	MOV	R8,*R5+			>FFFF
	MOV	@>0300,*R5+
	MOV	@>0302,*R5+
	MOV	@>0304,*R5+
* odd source and destination, negative first byte
	MOVS	@S2+1,@>0307,5,R8
	STST	R6
	MOV	R6,*R5+			L>
	MOV	@>0306,*R5+
	MOV	@>0308,*R5+
	MOV	@>030A,*R5+
	MOV	@>030C,*R5+
* zeros; zero first byte, non-zero later
	MOVS	@Z4,@>0310,4,R8
	STST	R6
	MOV	R6,*R5+			EQ
	MOVS	@S3,@>0314,4,R8
	STST	R6
	MOV	R6,*R5+			L> A>
	MOV	@>0314,*R5+
	MOV	@>0316,*R5+
* count from R0, autoincrement by the count
	LI	R0,7
	LI	R1,S1
	LI	R2,>0318
	MOVS	*R1+,*R2+,,R8
	AI	R1,-S1
	MOV	R1,*R5+			7
	MOV	R2,*R5+			>031F
	MOV	@>0318,*R5+
	MOV	@>031E,*R5+
* tagged (R0 = >FFFF): the tag moves too; autoincrement by tag
	SETO	R0
	LI	R1,T1
	LI	R2,>0320
	MOVS	*R1+,*R2+,,R8
	STST	R6
	MOV	R6,*R5+
	AI	R1,-T1
	MOV	R1,*R5+			5
	MOV	R2,*R5+			>0325
	MOV	@>0320,*R5+
	MOV	@>0322,*R5+
	MOV	@>0324,*R5+
* tag of 1: the tag only, status 000
	MOVS	@T0,@>0327,,R8
	STST	R6
	MOV	R6,*R5+
	MOV	@>0326,*R5+
* length 0: nothing moved, status 000
	CLR	R0
	MOVS	@S1,@>0328,,R8
	STST	R6
	MOV	R6,*R5+
	MOV	@>0328,*R5+
* a register destination
	MOVS	@S2,R9,3,R8
	MOV	R9,*R5+
	MOV	R10,*R5+
* MVSR: the Asm Ref example, make a hole for a T in ARTVZ
	MOVS	@TAB,@>0330,5,R8
	MVSR	@>0332,@>0333,3,R8
	STST	R6
	MOV	R6,*R5+
	MOV	R8,*R5+
	MOV	@>0330,*R5+		AR
	MOV	@>0332,*R5+		TT
	MOV	@>0334,*R5+		VZ
* MVSR, count from R0, autoincrement (tagged MVSR: t_x12str)
	LI	R0,5
	LI	R1,T1
	LI	R2,>0338
	MVSR	*R1+,*R2+,,R8
	MOV	R2,*R5+
	MOV	@>0338,*R5+
	MOV	@>033A,*R5+
	MOV	@>033C,*R5+
* PSHS: the Asm Ref example. Descriptor >0340: top >0390, limit
* >037A, bottom >0393; 01 02 03 on the stack.
	LI	R1,>0390
	MOV	R1,@>0340
	LI	R1,>037A
	MOV	R1,@>0342
	LI	R1,>0393
	MOV	R1,@>0344
	MOVS	@B123,@>0390,3,R8
	PSHS	@STR14,@>0340,14,R8
	STST	R6
	MOV	R6,*R5+
	MOV	R8,*R5+
	MOV	@>0340,*R5+		>0382
	LI	R1,>0382
	LI	R2,9
PS1	MOV	*R1+,*R5+		>0382->0393
	DEC	R2
	JNE	PS1
* POPS: the Asm Ref example, ten bytes
	POPS	@>0340,@>03A0,10,R8
	STST	R6
	MOV	R6,*R5+
	MOV	@>0340,*R5+		>038C
	MOV	@>03A0,*R5+
	MOV	@>03A8,*R5+
* MVSK: four bytes from the top, the top unchanged; mode 3 by 6
	LI	R1,>0340
	MVSK	*R1+,@>03B0,4,R8
	STST	R6
	MOV	R6,*R5+
	MOV	R1,*R5+			>0346
	MOV	@>0340,*R5+		>038C
	MOV	@>03B0,*R5+
	MOV	@>03B2,*R5+
* a register as the top (no limit check)
	LI	R12,>03C8
	PSHS	@S2,R12,3,R8
	MOV	R12,*R5+		>03C5
	MOV	@>03C4,*R5+
	MOV	@>03C6,*R5+
	POPS	R12,@>03D1,3,R8
	STST	R6
	MOV	R6,*R5+
	MOV	R12,*R5+		>03C8
	MOV	@>03D0,*R5+
	MOV	@>03D2,*R5+
* tagged push and pop
	SETO	R0
	PSHS	@T1,@>0340,,R8
	MOV	@>0340,*R5+		>0387
	POPS	@>0340,@>03D8,,R8
	STST	R6
	MOV	R6,*R5+
	MOV	@>0340,*R5+		>038C
	MOV	@>03D8,*R5+
	MOV	@>03DA,*R5+
	MOV	@>03DC,*R5+
	LIMI	0
	IDLE
S1	BYTE	>12,>34,>56,>78,>9A,>BC,>DE,>F0
S2	BYTE	>00,>81,>02,>83,>04,>85,>06,>87
S3	BYTE	>00,>00,>80,>01
Z4	BYTE	0,0,0,0
T1	BYTE	5,'A','B','C','D'
T0	BYTE	1
TAB	TEXT	'ARTVZ'
B123	BYTE	1,2,3
STR14	BYTE	>0A,>0B,>0C,>0D,>0E,>0F,>10,>11,>12,>13,>14,>15,>16,>17
	EVEN
	AORG	>FFFC
	DATA	>0100,START
	END
