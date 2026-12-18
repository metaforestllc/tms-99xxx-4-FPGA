	IDT	'T99DEC'
* RTL-only checks of the 99115A personality (code 4; decision 69, spec
* §6.9), from the TMS99105A/99110A data manual:
*  - MID opcodes (DM §10.5.18) take ILLOP and the level-2 trap, the saved
*    PC at the word after the opcode (DM §4.4.2): >0000, LMF (>0320),
*    >0C01, LI with bit 11 set (>0210);
*  - a bad second word of AM, SLAM, TMB is MID with the saved PC at the
*    second word (DM §4.4.2), which then runs as an instruction;
*  - AM, SLAM, TMB, XIT run; LREX does not cause an NMI;
*  - CIR sets C, CRI in range clears C and OV, CRI out of range sets both
*    (decision 70);
*  - LDD runs in supervisor mode (mapping off: the map file is not seen);
*    LDS in user mode is a privilege violation.
* The level-2 handler records saved PC and the error register from >0240,
* clears the error register and returns.
* MODEL 99115A
* DUMP >0200 64
* EXPECT >0200 >1111
* EXPECT >0202 >0002
* EXPECT >0204 >0000
* EXPECT >0206 >0000
* EXPECT >0208 >0004
* EXPECT >020A >D800
* EXPECT >020C >2000
* EXPECT >020E >D000
* EXPECT >0210 >0005
* EXPECT >0212 >C000
* EXPECT >0214 >1800
* EXPECT >0216 >2222
* EXPECT >0218 >2222
* EXPECT >0240 A1
* EXPECT >0242 >2003
* EXPECT >0244 A2
* EXPECT >0246 >2003
* EXPECT >0248 A3
* EXPECT >024A >2003
* EXPECT >024C A4
* EXPECT >024E >2003
* EXPECT >0250 A5
* EXPECT >0252 >2003
* EXPECT >0254 A6
* EXPECT >0256 >2003
* EXPECT >0258 A7
* EXPECT >025A >2003
* EXPECT >025C A8
* EXPECT >025E >2003
* EXPECT >0260 A9
* EXPECT >0262 >2003
* EXPECT >0264 A10
* EXPECT >0266 >4003
* EXPECT >0268 >0000
	COPY	../core/regs.inc
	AORG	>FC00
START	LI	R1,>0180		level 2: WP >0180, PC ERRH
	MOV	R1,@>0008
	LI	R1,ERRH
	MOV	R1,@>000A
	LI	R1,>01C0		XOP 1: WP >01C0, PC BACK
	MOV	R1,@>0044
	LI	R1,BACK
	MOV	R1,@>0046
	LI	R1,>0240		handler's record pointer (its R10)
	MOV	R1,@>0194
	LI	R5,>0200
	LIMI	2
* MID opcodes
	DATA	>0000
A1	DATA	>0320			LMF R0,0 on a 990
A2	DATA	>0C01
A3	DATA	>0210
A4	DATA	>0C0E			XIT: a no-op
	LREX				no NMI on the 99115A
	LI	R1,>1111
	MOV	R1,*R5+
* AM, four bytes
	LI	R6,>0001
	LI	R7,>FFFF
	CLR	R8
	LI	R9,>0001
	AM	R6,R8,4
	MOV	R8,*R5+
	MOV	R9,*R5+
* AM with a byte count of 2: MID; the second word, >2000, is COC R0,R0
	DATA	>002A
A5	DATA	>2000
* SLAM by 2: >4000 >0001 -> >0000 >0004, C (last bit out) set, OV set
	LI	R6,>4000
	LI	R7,>0001
	SLAM	R6,4,2
	STST	R2
	MOV	R6,*R5+
	MOV	R7,*R5+
	ANDI	R2,>F800
	MOV	R2,*R5+
* SLAM with bits 4-5 of the second word set: MID; >4C00 is CZC R0,R0
	DATA	>001D
A6	DATA	>4C00
* TMB of bit 2 of >2000: set, so EQ
	LI	R6,>2000
	TMB	R6,2
	STST	R2
	ANDI	R2,>2000
	MOV	R2,*R5+
* TMB with a displacement of 16 (bits 0-5 not 0): MID; >0400 is BLWP R0, so
* use >1000 (bits 0-5 >04, a JMP $+2 when it runs)
	DATA	>0C09
A7	DATA	>1000
* TMB with Ts = 3: MID; then >0030 runs and is MID itself
	DATA	>0C09
A8	DATA	>0030
A9	NOP
* floating point status (decision 70)
	CIR	@FIVE
	STST	R2
	ANDI	R2,>F800
	MOV	R2,*R5+
	CRI
	STST	R2
	MOV	R0,*R5+
	ANDI	R2,>F800
	MOV	R2,*R5+
	LI	R0,>4910		16**9: out of range
	CLR	R1
	CRI
	STST	R2
	ANDI	R2,>1800
	MOV	R2,*R5+
	LI	R1,>2222
	MOV	R1,*R5+
* LDD in supervisor mode with mapping off: no trap, the MOV runs as usual
	DATA	>07C0			LDD
	MOV	R1,*R5+
* LDS in user mode: a privilege violation
	LI	R13,>0140
	LI	R14,USER
	LI	R15,>010F
	RTWP
USER	DATA	>0780			LDS
A10	XOP	R0,1
BACK	LIMI	0
	IDLE
ERRH	MOV	R14,*R10+
	LI	R12,>1FC0
	STCR	*R10+,0
	CLR	R1
	LDCR	R1,0
	RTWP
FIVE	DATA	5
	AORG	>FFFC
	DATA	>0100,START
	END
