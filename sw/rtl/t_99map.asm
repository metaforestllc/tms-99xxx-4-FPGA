	IDT	'T99MAP'
* RTL-only checks of the 99115A's map-chip registers (decision 71, spec
* §8.6) and its LDS and LDD (DM B.3, spec §6.9):
*  - parallel LDCR (R12 bit 0 set, CNT 11: word, R12 += 2) loads map files
*    0 and 1 word by word; parallel STCR (CNT 10 and 11) reads them back,
*    limits with bits 11-15 = 0;
*  - with mapping on, in supervisor mode (map file 0): LDD sends the
*    destination, LDS the source, through map file 1; LDD then LDS both;
*    a register operand is not mapped;
*  - in user mode a parallel LDCR at >9F80 is a privilege violation and
*    writes nothing.
* Map file 1: segment 1 is logical >0000->0FFF at physical >10000.
* MODEL 99115A
* DUMP >0200 48
* EXPECT >0200 >9F8C
* EXPECT >0202 >F000
* EXPECT >0204 >0800
* EXPECT >0206 >0800
* EXPECT >0208 >9F94
* EXPECT >020A >0000
* EXPECT >020C >CAFE
* EXPECT >020E >CAFE
* EXPECT >0210 >1234
* EXPECT >0212 >0000
* EXPECT >0214 >5555
* EXPECT >0240 UPV
* EXPECT >0242 >4003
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
	CLR	@>0300
* map file 0 (R12 >9F80) and file 1 (R12 >9F90), one word a transfer
	LI	R12,>9F80
	LI	R1,MAP0
	LDCR	*R1+,11
	LDCR	*R1+,11
	LDCR	*R1+,11
	LDCR	*R1+,11
	LDCR	*R1+,11
	LDCR	*R1+,11
	MOV	R12,*R5+
	LI	R12,>9F90
	LI	R1,MAP1
	LDCR	*R1+,11
	LDCR	*R1+,11
	LDCR	*R1+,11
	LDCR	*R1+,11
	LDCR	*R1+,11
	LDCR	*R1+,11
* read back file 1's L1 and B1
	LI	R12,>9F90
	STCR	*R5+,10
	LI	R12,>9F92
	STCR	*R5+,10
	STCR	R6,11
	MOV	R6,*R5+
	MOV	R12,*R5+
* mapping on
	LI	R12,>1FA0
	SBO	3
	LI	R1,>CAFE
	DATA	>07C0			LDD
	MOV	R1,@>0300		to physical >10300
	MOV	@>0300,*R5+		logical >0300 under map 0: untouched
	DATA	>0780			LDS
	MOV	@>0300,*R5+		from physical >10300
	DATA	>07C0,>0780		LDD, LDS: copy >10300 to >10302
	MOV	@>0300,@>0302
	DATA	>0780			LDS
	MOV	@>0302,*R5+
	LI	R7,>1234
	DATA	>0780			LDS: a register source is not mapped
	MOV	R7,*R5+
	SBZ	3			mapping off
* user mode: a parallel LDCR at >9F80 is privileged
	LI	R13,>0140
	LI	R14,USER
	LI	R15,>010F
	RTWP
USER	LI	R12,>9F80
	SETO	R0
	LDCR	R0,10
UPV	XOP	R0,1
BACK	LIMI	0
	LI	R12,>9F80		file 0 L1: still >0000 (XOP workspace:
	STCR	@>0212,10		absolute addresses)
	LI	R1,>5555
	MOV	R1,@>0214
	IDLE
ERRH	MOV	R14,*R10+
	LI	R12,>1FC0
	STCR	*R10+,0
	CLR	R1
	LDCR	R1,0
	RTWP
* map files: L1 B1 L2 B2 L3 B3 (limits are one's complements)
MAP0	DATA	>0000,>0000,>0000,>0000,>0000,>0000
MAP1	DATA	>F001,>0800,>0000,>0000,>0000,>0000
	AORG	>FFFC
	DATA	>0100,START
	END
