	IDT	'T99MS'
* RTL-only checks of the 99115A's Macrostore (decision 77, spec §6.10),
* from the TMS99105A/99110A data manual §7.3 and the 99110A's ROM:
*  - the load port (CRU >7F00 address, >7F20 data, auto-increment, read);
*  - entry through the table at >0800: R5 the opcode, R13-R15 the old WP
*    PC ST, R3 >E000 (no long distance), ST unchanged; a symbolic address
*    reads Macrostore, R6 and R13 as base registers reach main memory, R1
*    Macrostore; a
*    change to R15 reaches the user's ST;
*  - a table word of >0000: the baseline trap (ILLOP, level 2);
*  - >0382: ILLOP and level 2 after the return; a MID inside Macrostore
*    does the same (Claude's choice);
*  - EVAD on a format 1 field word: R8 R7 the addresses, R10 R9 the
*    *R+ registers, EQ = Ts is 3, L> = Td is not 3, R14 past an index
*    word; a MOV through them, as an emulated instruction;
*  - SBO and SBZ as jumps on a pending interrupt (none here);
*  - super-privilege: from user mode, an STCR in the control block;
*  - a bad second word (AM): entry >0810, R5 the second word, R3 >E000
*    plus first-word bits 10, 11, 14, 15, R14 at the second word;
*  - XOP with ST11 = 1: entry >0812;
*  - LDS, and LDS LDD, before a MID: R3 >C000 and >0000, R2 the first
*    LDS's address + 2.
* MID mode 1 is set at >7F40 and applied by the restart of an NMI
* (+nmi_at): the program starts twice, the second time with >1234 at >03FE.
* Logs: main program from >0200 (R9), Macrostore from >0300 (its R6),
* level 2 from >0280 (saved PC, error register).
* MODEL 99115A
* PLUSARGS +nmi_at=10000
* DUMP >0200 216
* EXPECT >0200 >0000
* EXPECT >0202 >0000
* EXPECT >0204 >0804
* EXPECT >0206 >F002
* EXPECT >0208 >1111
* EXPECT >020A >0382
* EXPECT >020C >BEEF
* EXPECT >020E >03B2
* EXPECT >0210 >BEEF
* EXPECT >0212 >3333
* EXPECT >0214 >4444
* EXPECT >0216 >7777
* EXPECT >0280 C2
* EXPECT >0282 >2003
* EXPECT >0284 C3
* EXPECT >0286 >2003
* EXPECT >0288 C4
* EXPECT >028A >2003
* EXPECT >028C >0000
* EXPECT >0300 >0000
* EXPECT >0302 >0100
* EXPECT >0304 B1
* EXPECT >0306 >D002
* EXPECT >0308 >E000
* EXPECT >030A >9002
* EXPECT >030C >AAAA
* EXPECT >030E >5A5A
* EXPECT >0310 >8000
* EXPECT >0312 >0104
* EXPECT >0314 >0102
* EXPECT >0316 >A000
* EXPECT >0318 >03A0
* EXPECT >031A >0380
* EXPECT >031C >0000
* EXPECT >031E >03B0
* EXPECT >0320 >0380
* EXPECT >0322 >0101
* EXPECT >0324 >0804
* EXPECT >0326 >2000
* EXPECT >0328 >E022
* EXPECT >032A C8
* EXPECT >032C >2C40
* EXPECT >032E C9
* EXPECT >0330 >C000
* EXPECT >0332 D1
* EXPECT >0334 >AAAA
* EXPECT >0336 >0000
* EXPECT >0338 D2
* EXPECT >033A >AAAA
* EXPECT >033C >0000
	COPY	../core/regs.inc
	AORG	>FC00
START	MOV	@>03FE,R1
	CI	R1,>1234
	JEQ	GO
	LI	R1,>1234
	MOV	R1,@>03FE
* Macrostore: R6 (>000C) = >0300, >1000 = >AAAA, the table and code at >0800
	LI	R1,>000C
	LI	R2,>0300
	BL	@PUT
	LI	R1,>1000
	LI	R2,>AAAA
	BL	@PUT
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
* MID mode 1, pending; the NMI's restart applies it
	LI	R12,>7F40
	SBO	0
	LIMI	1			(the runner stops at an IDLE with mask 0)
	IDLE
	JMP	$
* one word R2 at Macrostore R1
PUT	LI	R12,>7F00
	LDCR	R1,0
	LI	R12,>7F20
	LDCR	R2,0
	B	*R11
*
GO	LI	R1,>0180		level 2: WP >0180, PC L2
	MOV	R1,@>0008
	LI	R1,L2
	MOV	R1,@>000A
	LI	R1,>01C0		XOP 1: WP >01C0, PC BACK
	MOV	R1,@>0044
	LI	R1,BACK
	MOV	R1,@>0046
	LI	R1,>0280		level 2's log pointer (its R7)
	MOV	R1,@>018E
	LI	R1,>BEEF
	MOV	R1,@>0380
	LI	R9,>0200
	LIMI	2
* the load port reads back: entry 0, entry 1 (0), then the address
	LI	R12,>7F00
	LI	R1,>0800
	LDCR	R1,0
	LI	R12,>7F20
	STCR	R2,0
	STCR	R3,0
	LI	R12,>7F00
	STCR	R4,0
	S	@EH0,R2
	MOV	R2,*R9+
	MOV	R3,*R9+
	MOV	R4,*R9+
* entry 0; the handler sets EQ in R15
	LI	R1,>5A5A
	DATA	>0000
B1	STST	R2
	MOV	R2,*R9+
* entry 1 has no routine: the baseline trap
	DATA	>0100
C2
* entry 2 exits with >0382
	DATA	>0210
C3
* entry 3 meets a MID inside Macrostore
	DATA	>0303
C4
* entry 6: an emulated move through EVAD (>0E00, then a format 1 field word)
	LI	R1,>1111
	CLR	R2
	DATA	>0E00,>0081		R1 -> R2
	MOV	R2,*R9+
	LI	R3,>0380
	LI	R4,>0010
	DATA	>0E00,>0933,>0390	*R3+ -> @>0390(R4)
	MOV	R3,*R9+
	MOV	@>03A0,*R9+
	LI	R5,>03B0
	DATA	>0E00,>0D60,>0380	@>0380 -> *R5+
	MOV	R5,*R9+
	MOV	@>03B0,*R9+
* entry 7 from user mode: SBO, SBZ, an STCR in the control block
	LI	R1,>0102
	LST	R1
	DATA	>0F00
	XOP	R0,1			back to supervisor (BACK)
BACK	LWPI	>0100
	LI	R1,>3333
	MOV	R1,*R9+
* a bad second word: AM with a byte count of 2; >2000 (COC R0,R0) then runs
	DATA	>002A
C8	DATA	>2000
* XOP with ST11 = 1
	STST	R1
	ORI	R1,>0010
	LST	R1
	XOP	R0,1
C9	STST	R1
	ANDI	R1,>FFEF
	LST	R1
* LDS, then LDS LDD, before a MID (entry 4)
	DATA	>0780
D1	DATA	>0C01
	DATA	>0780
D2	DATA	>07C0
	DATA	>0C01
	LI	R1,>4444
	MOV	R1,*R9+
	LI	R1,>7777
	MOV	R1,*R9+
	LIMI	0
	IDLE
*
* level 2: saved PC, error register; clear it; return
L2	MOV	R14,*R7+
	LI	R12,>1FC0
	STCR	R1,0
	MOV	R1,*R7+
	CLR	R1
	LDCR	R1,0
	RTWP
*
EH0	DATA	H0-MSB+>0800
*
* ---------------- Macrostore image, loaded at >0800 ----------------
MSB	DATA	H0-MSB+>0800		0: >0000->00FF
	DATA	0			1: none
	DATA	H2-MSB+>0800		2
	DATA	H3-MSB+>0800		3
	DATA	H4-MSB+>0800		4
	DATA	0			5
	DATA	H6-MSB+>0800		6
	DATA	H7-MSB+>0800		7
	DATA	H8-MSB+>0800		8: bad second word
	DATA	H9-MSB+>0800		9: XOP with ST11 = 1
H0	MOV	R5,*R6+
	MOV	R13,*R6+
	MOV	R14,*R6+
	MOV	R15,*R6+
	MOV	R3,*R6+
	STST	R4
	MOV	R4,*R6+
	MOV	@>1000,*R6+		symbolic: Macrostore
	MOV	@2(R13),*R6+		the user's R1
	ORI	R15,>2000
	RTWP
H2	DATA	>0382
H3	DATA	>0F00
H4	MOV	R3,*R6+
	MOV	R2,*R6+
	LI	R1,>1000
	MOV	*R1,*R6+		R1 as a base register: Macrostore
	RTWP
H6	MOV	*R14+,R1		the field word
	DATA	>0101			EVAD R1
	STST	R0
	ANDI	R0,>A000
	MOV	*R8,*R7
	MOV	R0,R4
	ANDI	R4,>2000
	JEQ	H6A
	INCT	*R10
H6A	MOV	R0,R4
	ANDI	R4,>8000
	JNE	H6B
	INCT	*R9
H6B	MOV	R0,*R6+
	MOV	R7,*R6+
	MOV	R8,*R6+
	RTWP
H7	CLR	R1
	DATA	>1D01			SBO: no interrupt, no jump
	INC	R1
	CI	R1,>7777
	DATA	>1E01			SBZ: EQ 0, no interrupt: jump
	INCT	R1
	C	R1,R1
	DATA	>1E01			SBZ: EQ 1: no jump
	AI	R1,>0100
	MOV	R1,*R6+
	LI	R12,>7F00
	STCR	R2,0			privileged, from a user program
	MOV	R2,*R6+
	RTWP
H8	MOV	R5,*R6+
	MOV	R3,*R6+
	MOV	R14,*R6+
	RTWP
H9	MOV	R5,*R6+
	MOV	R14,*R6+
	RTWP
MSE
*
	AORG	>FFFC
	DATA	>0100,START
	END
