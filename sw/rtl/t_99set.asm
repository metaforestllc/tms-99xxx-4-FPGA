	IDT	'T99SET'
* The 99115A setup fields at CRU >7F40 (decision 73, spec §6.9, §10.4),
* RTL only. LREX enters START again with WP >0100, so START checks a
* marker at >01FC.
* Pass 1 (990/10A after hard reset): the field holds what is written
* (pending); choosing code 4 loads its defaults (0); the mapper is set
* to none (bits 1-2 = 2, value >0004); LREX.
* Pass 2 (99115A): the field and the code read back; map file 1 is
* loaded and mapping turned on, yet LDD does not send the destination
* through map file 1: with no mapper the write lands at logical >0300
* (the 10A mapper would put it at physical >10300).
* ROMRAM
* DUMP >0200 16
* EXPECT >0200 >0007	pass 1: pending field as written
* EXPECT >0202 >0000	code 4 chosen: defaults
* EXPECT >0204 >0004	mapper none, pending
* EXPECT >0206 >0000	active code still 0
* EXPECT >0210 >8000	pass 2: active code 4
* EXPECT >0212 >0004	the field
* EXPECT >0214 >CAFE	LDD write at logical >0300
* EXPECT >0216 >5555
	COPY	../core/regs.inc
	AORG	>FC00
START	MOV	@>01FC,R1
	CI	R1,>D001
	JEQ	PASS2
* pass 1: 990/10A
	LI	R12,>7F40
	LI	R1,>0700
	LDCR	R1,3
	STCR	@>0200,0
	LI	R12,>7FFA		the personality field
	LI	R1,>0400		code 4: 99115A
	LDCR	R1,3
	LI	R12,>7F40
	STCR	@>0202,0
	LI	R1,>0400		mapper none
	LDCR	R1,3
	STCR	@>0204,0
	LI	R12,>7FE0
	STCR	@>0206,0
	LI	R1,>D001
	MOV	R1,@>01FC
	LREX
* pass 2: 99115A, no mapper
PASS2	LI	R12,>7FE0
	STCR	@>0210,0
	LI	R12,>7F40
	STCR	@>0212,0
	CLR	@>0300
	LI	R12,>9F90		map file 1: segment 1 at physical >10000
	LI	R1,MAP1
	LDCR	*R1+,11
	LDCR	*R1+,11
	LDCR	*R1+,11
	LDCR	*R1+,11
	LDCR	*R1+,11
	LDCR	*R1+,11
	LI	R12,>1FA0
	SBO	3			mapping on
	LI	R1,>CAFE
	DATA	>07C0			LDD
	MOV	R1,@>0300
	SBZ	3
	MOV	@>0300,@>0214
	LI	R1,>5555
	MOV	R1,@>0216
	LIMI	0
	IDLE
MAP1	DATA	>F001,>0800,>0000,>0000,>0000,>0000
	AORG	>FFFC
	DATA	>0100,START
	END
