	IDT	'TNMI'
* NMI (LOAD, vector >FFFC; spec §6.4, §6.6), RTL only. Both enter START
* again with WP >0100, so START checks a marker at >01FC.
* Pass 1: LREX raises NMI (conflict 10) and is taken after the instruction.
* Pass 2: IDLE at mask 1 with nothing to wake it but the NMI pin
* (+nmi_at); NMI is taken whatever the mask, and sets the mask to 0.
* PLUSARGS +nmi_at=3000
* DUMP >0200 8
* EXPECT >0200 AFTLX	LREX: saved PC = the instruction after LREX
* EXPECT >0202 >8007	saved ST: L> from the MOV, mask 7
* EXPECT >0204 AFTID	NMI pin: saved PC = the instruction after IDLE
* EXPECT >0206 >8001	saved ST: L> from the MOV, mask 1
* EXPECT >0208 >0000	mask after NMI
	COPY	../core/regs.inc
	AORG	>FC00
START	MOV	@>01FC,R1
	CI	R1,>D001
	JEQ	PASS2
	CI	R1,>D002
	JEQ	PASS3
* pass 1: LREX
	LI	R1,>D001
	MOV	R1,@>01FC
	LIMI	7
	LREX
AFTLX	JMP	AFTLX			not reached
PASS2	MOV	R14,@>0200
	MOV	R15,@>0202
	LI	R1,>D002
	MOV	R1,@>01FC
	LIMI	1
	IDLE
AFTID	JMP	AFTID			not reached
PASS3	MOV	R14,@>0204
	MOV	R15,@>0206
	STST	R6
	ANDI	R6,>000F
	MOV	R6,@>0208
	LIMI	0
	IDLE
	AORG	>FFFC
	DATA	>0100,START
	END
