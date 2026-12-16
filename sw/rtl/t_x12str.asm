	IDT	'TX12ST'
* 990/12 string instructions where sim990 cannot check the spec (spec
* §6.7, §13.4), RTL only:
*  - an interrupt between bytes of a string of 16 bytes or more: CK
*    holds the last byte done, the saved PC is the string instruction,
*    and it continues after the interrupt (MOVS, MVSR overlapping, PSHS,
*    CS, CRC). The testbench raises level 5 a set number of clocks after
*    SBO 5 at CRU >0C20 (delay by LDCR 16 at >0C40); the level-5
*    handler logs from >0280 whether CK was inside the string and the
*    saved PC;
*  - stack overflow: PSHS past the limit and POPS past the bottom set
*    error bit 8 (>0080) and take level 2, nothing moved; the level-2
*    handler logs the saved PC and the error register from >02C0;
*  - CS re-executed after an unequal byte reaches the end: EQ, CK -1
*    (the Asm Ref 3-79 loop; sim990 leaves EQ reset);
*  - tagged MVSR (sim990 moves the tag twice);
*  - tagged SEQB: CK counts the tag as byte 0 (sim990: from the first
*    data byte);
*  - TS whose first result byte is zero and a later one not: L> A>;
*  - MOVS with CK set: the status of the skipped bytes is kept.
* Status words are masked to bits 0-2 (ANDI >E000).
* MODEL 12
* DUMP >0200 104
* EXPECT >0200 >2000	MOVS 200 bytes, interrupted: CS against the source: EQ
* EXPECT >0202 >FFFF	... CK -1
* EXPECT >0280 >0001	handler: CK inside the string
* EXPECT >0282 MV1	handler: saved PC, the MOVS
* EXPECT >0204 >0000	MVSR 100 bytes up one, interrupted: >0600
* EXPECT >0206 >0102	... >0602
* EXPECT >0208 >5F60	... >0660
* EXPECT >020A >6300	... >0664
* EXPECT >0284 >0001
* EXPECT >0286 MR1
* EXPECT >020C >0718	PSHS 40 bytes, interrupted: the top
* EXPECT >020E >2000	... CS against the source: EQ
* EXPECT >0288 >0001
* EXPECT >028A PH1
* EXPECT >0210 >0000	CS 200 bytes, interrupted: EQ reset
* EXPECT >0212 >0096	... CK 150
* EXPECT >028C >0001
* EXPECT >028E CS1
* EXPECT >0214 >0000	CRC 64 bytes: interrupted - not interrupted
* EXPECT >0290 >0001
* EXPECT >0292 CR1
* EXPECT >0216 >0000	PSHS past the limit: status 000
* EXPECT >0218 >0718	... top unchanged
* EXPECT >02C0 PO1	level 2: saved PC after the PSHS
* EXPECT >02C2 >0081	... error register: stack overflow, CPU ID 1
* EXPECT >021A >0718	POPS past the bottom: top unchanged
* EXPECT >02C4 PO2
* EXPECT >02C6 >0081
* EXPECT >021C >2000	CS loop, third time: EQ
* EXPECT >021E >FFFF	... CK -1
* EXPECT >0220 >0541	tagged MVSR
* EXPECT >0222 >4243
* EXPECT >0224 >4400
* EXPECT >0226 >2000	tagged SEQB for C: EQ
* EXPECT >0228 >0003	... CK 3 (the tag is byte 0)
* EXPECT >022A >C000	TS to 00 01: L> A>
* EXPECT >022C >0001
* EXPECT >022E >C000	MOVS from CK 1, zeros: L> A> kept
* EXPECT >0230 >FFFF	... CK -1
* EXPECT >0232 >0000	nothing more logged by level 5
* EXPECT >02C8 >0000	nor by level 2
	COPY	../core/regs.inc
	AORG	>FC00
START	LI	R1,>0180		level 5: WP >0180, PC H5
	MOV	R1,@>0014
	LI	R1,H5
	MOV	R1,@>0016
	LI	R1,>0280
	MOV	R1,@>018A		its R5: log pointer
	LI	R1,>01A0		level 2: WP >01A0, PC H2
	MOV	R1,@>0008
	LI	R1,H2
	MOV	R1,@>000A
	LI	R1,>02C0
	MOV	R1,@>01B4		its R10: log pointer
	LI	R1,>0300		clear >0300->07FF
CLR1	CLR	*R1+
	CI	R1,>0800
	JNE	CLR1
	LI	R5,>0200
	LIMI	5
* MOVS, 200 bytes of this ROM, interrupted
	LI	R1,400
	BL	@ARM
	LI	R0,200
	SETO	R8
MV1	MOVS	@START,@>0400,,R8
	SETO	R8
	CS	@START,@>0400,,R8
	BL	@STAT
	MOV	R8,*R5+
* MVSR: bytes 0-99 at >0600 moved up one, interrupted
	LI	R1,>0600
	CLR	R2
FIL1	MOVB	R2,*R1+
	AI	R2,>0100
	CI	R2,>6400
	JNE	FIL1
	LI	R1,400
	BL	@ARM
	LI	R0,100
	SETO	R8
MR1	MVSR	@>0600,@>0601,,R8
	MOV	@>0600,*R5+
	MOV	@>0602,*R5+
	MOV	@>0660,*R5+
	MOV	@>0664,*R5+
* PSHS 40 bytes, interrupted. Descriptor >0340: top >0740, limit
* >0700, bottom >0740.
	LI	R1,>0740
	MOV	R1,@>0340
	LI	R1,>0700
	MOV	R1,@>0342
	LI	R1,>0740
	MOV	R1,@>0344
	LI	R1,200
	BL	@ARM
	LI	R0,40
	SETO	R8
PH1	PSHS	@START,@>0340,,R8
	MOV	@>0340,*R5+
	SETO	R8
	CS	@START,@>0718,,R8
	BL	@STAT
* CS 200 bytes, interrupted, unequal at byte 150
	MOVB	@START+150,R1
	AI	R1,>0100
	MOVB	R1,@>0400+150
	LI	R1,400
	BL	@ARM
	LI	R0,200
	SETO	R8
CS1	CS	@START,@>0400,,R8
	BL	@STAT
	MOV	R8,*R5+
* CRC 64 bytes: once, then again interrupted
	LI	R9,>A001
	LI	R0,64
	SETO	R8
	SETO	R3
	CRC	@START,R3,,R8
	LI	R1,300
	BL	@ARM
	SETO	R8
	SETO	R4
CR1	CRC	@START,R4,,R8
	S	R3,R4
	MOV	R4,*R5+
* stack overflow: push 25 past the limit, pop 41 past the bottom
	LI	R0,25
PO0	PSHS	@START,@>0340,,R8
PO1	BL	@STAT
	MOV	@>0340,*R5+
	LI	R0,41
	POPS	@>0340,@>0300,,R8
PO2	MOV	@>0340,*R5+
* CS: the Asm Ref loop, the third time to the end
	SETO	R8
	CS	@STRA,@STRB,15,R8
	CS	@STRA,@STRB,15,R8
	CS	@STRA,@STRB,15,R8
	BL	@STAT
	MOV	R8,*R5+
* tagged MVSR
	SETO	R0
	SETO	R8
	MVSR	@T1,@>0380,,R8
	MOV	@>0380,*R5+
	MOV	@>0382,*R5+
	MOV	@>0384,*R5+
* tagged SEQB
	SETO	R8
	SEQB	@FINDC,@T1,,R8
	BL	@STAT
	MOV	R8,*R5+
* TS: FF 00 through a table of i+1 at >0500
	LI	R1,>0500
	CLR	R2
TB1	MOVB	R2,*R1
	AB	@ONE,*R1+
	AI	R2,>0100
	JNE	TB1
	LI	R1,>FF00
	MOV	R1,@>0390
	SETO	R8
	TS	@>0500,@>0390,2,R8
	BL	@STAT
	MOV	@>0390,*R5+
* MOVS from CK 1 with L> A> set: the zeros moved keep them
	LI	R8,1
	CB	@ONE,@Z2
	MOVS	@NZ4,@>0398,4,R8
	BL	@STAT
	MOV	R8,*R5+
	LIMI	0
	IDLE
* ARM: raise level 5 R1 clocks from now
ARM	LI	R12,>0C40
	LDCR	R1,0
	LI	R12,>0C20
	SBO	5
	B	*R11
* STAT: log ST bits 0-2
STAT	STST	R6
	ANDI	R6,>E000
	MOV	R6,*R5+
	B	*R11
* level 5: log whether CK was inside a string, and the saved PC
H5	MOV	@16(R13),R1
	INC	R1
	JEQ	H5A
	LI	R1,1
H5A	MOV	R1,*R5+
	MOV	R14,*R5+
	LI	R12,>0C00
	SBZ	5
	RTWP
* level 2: log the saved PC and the error register, clear it
H2	MOV	R14,*R10+
	LI	R12,>1FC0
	STCR	*R10+,0
	CLR	R1
	LDCR	R1,0
	RTWP
STRA	BYTE	>A0,>B0,>C0,>D0,>E0,>F0,>01,>02,>03,>04,>05,>06,>07,>08,>09
STRB	BYTE	>A0,>B0,>C0,>FF,>E0,>F0,>01,>FF,>03,>04,>05,>06,>07,>08,>09
T1	BYTE	5,'A','B','C','D'
FINDC	BYTE	>FF,'C'
ONE	BYTE	1
Z2	BYTE	0
NZ4	BYTE	>80,>01,0,0
	EVEN
	AORG	>FFFC
	DATA	>0100,START
	END
