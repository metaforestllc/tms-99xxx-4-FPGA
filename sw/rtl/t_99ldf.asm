	IDT	'T99LDF'
* RTL-only: Macrostore R3 bits 0-2 are a copy of the long-distance flags
* (DM §8.3, the 99110A's ROM; spec §6.10). Writing R3 changes nothing;
* >0380 clears the flags, >0384 carries them to the next instruction.
* Code 4, MID mode 1, mapper 1 (the TIM99610): pages identity except
* page 7 at frame >013, mapping on, so in supervisor mode logical >7000
* is physical >7000 (>1111), and through the other map (LDS) physical
* >013000 (>CAFE).
* The MID (>0C01, entry 4) logs R3, inverts R3, logs it, reads >7000
* through R8 (a source base register: long distance under LDS), then
* leaves with >0384 if the caller's R1 is not 0, else with >0380.
*  A: LDS, MID, >0380: the flags as at entry and cleared after.
*  B: LDS, MID, >0384: the inverted R3 (flags 001) does not stop the
*     next MOV's source being long distance.
*  C: MID, >0384: the inverted R3 (flags 000, LDS then LDD) does not
*     make the next MOV long distance.
* MID mode 1 and mapper 1 are set at >7F40 and applied by the restart of
* an NMI (+nmi_at): the program starts twice, the second time with >1234
* at >03FE. Logs: main program from >0200 (R9), Macrostore from >0300.
* MODEL 99115A
* PLUSARGS +nmi_at=10000
* DUMP >0200 144
* EXPECT >0200 >1111	A: after >0380, not long distance
* EXPECT >0202 >CAFE	B: after >0384, still LDS
* EXPECT >0204 >1111	C: after >0384, writing R3 set nothing
* EXPECT >0206 >1111	no long distance
* EXPECT >0208 >5555
* EXPECT >0300 >C000	A: R3 at entry (LDS)
* EXPECT >0302 >3FFF	R3 inverted
* EXPECT >0304 >CAFE	R8 still long distance
* EXPECT >0306 >C000	B
* EXPECT >0308 >3FFF
* EXPECT >030A >CAFE
* EXPECT >030C >E000	C: no long distance
* EXPECT >030E >1FFF
* EXPECT >0310 >1111	R8 not long distance
	COPY	../core/regs.inc
	AORG	>FC00
START	MOV	@>03FE,R1
	CI	R1,>1234
	JEQ	GO
	LI	R1,>1234
	MOV	R1,@>03FE
* Macrostore: R6 (>000C) = >0300, the table and code at >0800
	LI	R1,>000C
	LI	R2,>0300
	LI	R12,>7F00
	LDCR	R1,0
	LI	R12,>7F20
	LDCR	R2,0
	LI	R12,>7F00
	LI	R1,>0800
	LDCR	R1,0
	LI	R12,>7F20
	LI	R2,MSB
	LI	R3,MSE-MSB
	SRL	R3,1
LD1	LDCR	*R2+,0
	DEC	R3
	JNE	LD1
* MID mode 1 and mapper 1, pending; the NMI's restart applies them
	LI	R12,>7F40
	SBO	0
	SBO	1
	LIMI	1			(the runner stops at an IDLE with mask 0)
	IDLE
	JMP	$
*
GO	LI	R12,>9F80		the 16 page registers
	LI	R1,PAGES
	LI	R2,16
LP	LDCR	*R1+,11
	DEC	R2
	JNE	LP
	LI	R12,>1FA0
	SBO	3			mapping on
	LI	R1,>1111
	MOV	R1,@>7000		physical >7000
	LI	R1,>CAFE
	DATA	>07C0			LDD
	MOV	R1,@>7000		physical >013000
	LI	R9,>0200
* A
	CLR	R1
	DATA	>0780			LDS
	DATA	>0C01
	MOV	@>7000,*R9+
* B
	LI	R1,1
	DATA	>0780			LDS
	DATA	>0C01
	MOV	@>7000,*R9+
* C
	DATA	>0C01
	MOV	@>7000,*R9+
	MOV	@>7000,*R9+
	LI	R1,>5555
	MOV	R1,*R9+
	LIMI	0
	IDLE
*
PAGES	DATA	>0000,>0001,>0002,>0003,>0004,>0005,>0006,>0013
	DATA	>0008,>0009,>000A,>000B,>000C,>000D,>000E,>000F
*
* ---------------- Macrostore image, loaded at >0800 ----------------
MSB	DATA	0,0,0,0			0-3: none
	DATA	H4-MSB+>0800		4
	DATA	0,0,0,0,0		5-9: none
H4	MOV	R3,*R6+
	INV	R3
	MOV	R3,*R6+
	LI	R8,>7000
	MOV	*R8,*R6+		R8: main memory, long distance under LDS
	MOV	@2(R13),R0		the caller's R1
	JEQ	H4A
	DATA	>0384			leave, keeping the flags
H4A	RTWP				>0380: leave, clearing them
MSE	EQU	$
*
	AORG	>FFFC
	DATA	>0100,START
	END
