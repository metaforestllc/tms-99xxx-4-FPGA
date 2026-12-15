	IDT	'TMETA'
* RTL-only checks of crusys (spec §7.2, §10), run by sim/rtl_expect.py:
* core ID, metaregister, a field that spans two devices, a short LDCR to the
* error register, an arithmetic fault recorded at mask 0 and trapped when
* the mask is raised, and CRUIN990 = 1 (99105A CRU input rules) in user mode.
* The level-2 handler records saved PC, saved ST and the error register from
* >0240, clears the error register and returns.
* DUMP >0200 48
* EXPECT >0200 >3C1C	core ID >7FC0: signature >000C (decision 51)
* EXPECT >0202 >05A4	bits 0-12 as written; field = active code 0 (5 refused)
* EXPECT >0204 >0020	STCR 16 at >1FB8: map control bits 12-15, error bits 0-11
* EXPECT >0206 >8002	LDCR 4 at >1FC8 leaves bit 15 set
* EXPECT >0208 >0012	arithmetic fault recorded at mask 0
* EXPECT >0240 AFTL	trap once LIMI 2 raises the mask: saved PC
* EXPECT >0242 >C822	saved ST: L> A> (from the STCR) OV OVI, mask 2
* EXPECT >0244 >0012	error register: AF
* EXPECT >020A >E10F	user TB 1 at >1FC0 with CRUIN990 = 1: no violation, EQ set
* EXPECT >020C >0002	user STCR at >1FC0 with CRUIN990 = 1: stored ...
* EXPECT >0246 USTC2	... then the privilege trap: saved PC = next instruction
* EXPECT >0248 >C10F	saved ST: STCR's status
* EXPECT >024A >4002	error register: PRIVOP
* EXPECT >0250 >0000	no trap from TB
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
* core ID and metaregister
	LI	R12,>7FC0
	STCR	*R5+,0
	LI	R12,>7FE0
	LI	R1,>A5A4
	LDCR	R1,0
	STCR	*R5+,0
* one field across map control (>1FA0 bits 12-15) and the error register
	LI	R12,>1FB8
	STCR	*R5+,0
* LDCR of four bits leaves the other error bits alone
	LI	R12,>1FC0
	SBO	15
	LI	R12,>1FC8
	CLR	R1
	LDCR	R1,4
	LI	R12,>1FC0
	STCR	*R5+,0
	SBZ	15
* arithmetic fault at mask 0: recorded, trapped when the mask is raised
	LI	R1,>0020		OVI, mask 0
	LST	R1
	LI	R2,>7FFF
	INC	R2
	STCR	*R5+,0
	LIMI	2
AFTL	LIMI	0
* CRUIN990 = 1, then user mode at mask 15
	LI	R12,>7FE0
	SBO	0
	LI	R13,>0140
	LI	R14,USER
	LI	R15,>010F
	RTWP
USER	LI	R12,>1FC0
	TB	1
	STST	R6
	MOV	R6,@>020A
	STCR	@>020C,0
USTC2	XOP	R0,1
BACK	LIMI	0
	IDLE
ERRH	MOV	R14,*R10+
	MOV	R15,*R10+
	LI	R12,>1FC0
	STCR	*R10+,0
	CLR	R1
	LDCR	R1,0
	RTWP
	AORG	>FFFC
	DATA	>0100,START
	END
