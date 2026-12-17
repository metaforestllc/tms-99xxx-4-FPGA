	IDT	'T99P610'
* The 99115A's TIM99610 mapper, mapper setting 1 (decision 81,
* docs/mapper99.md, spec §8.7), RTL only. LREX enters START again with
* WP >0100, so START checks a marker at >01FC.
* Pass 1 (990/10A after hard reset): code 4 and mapper 1 chosen; LREX.
* Pass 2 (99115A, mapper 1):
*  - the 16 page registers loaded at >9F80->9F9E (LDCR 11 steps R12 by 2):
*    identity, but pages 3 and 4 both at frame >013; bits 0-3 written as 1
*    read back as 0;
*  - mapping on, ST8 = 0 (PSEL high): logical = physical; LDD sends a
*    write through the registers, LDS a read: >3000 and >4000 both reach
*    physical >013000, apart from the supervisor's own >3000;
*  - mapping off: LDD's write lands at logical >3000;
*  - user mode with ST8 = 1 (PSEL low): code, workspace and data through
*    the registers; >3000 reads the >013000 word; LIMI traps (PRIVOP) to
*    level 2 through the vector at >0008 (unmapped), with ST8 cleared.
* ROMRAM
* DUMP >0200 16
* EXPECT >0200 >0000	register 0: >F000 written, bits 0-3 read 0
* EXPECT >0202 >0013	register 3
* EXPECT >0204 >0013	register 4
* EXPECT >0206 >1111	supervisor >3000: unmapped
* EXPECT >0208 >CAFE	LDS read of >4000: the LDD write to >3000
* EXPECT >020A >2222	mapping off: LDD write at logical >3000
* EXPECT >020C >CAFE	user mode: >3000 through register 3
* EXPECT >020E >8182	level 2: the user's ST (L> from its MOV)
* EXPECT >0210 >5555	the end
	COPY	../core/regs.inc
	AORG	>FC00
START	MOV	@>01FC,R1
	CI	R1,>D001
	JEQ	PASS2
* pass 1: 990/10A
	LI	R12,>7FFA		the personality field
	LI	R1,>0400		code 4: 99115A
	LDCR	R1,3
	LI	R12,>7F40
	LI	R1,>0200		mapper 1, MID mode 0
	LDCR	R1,3
	LI	R1,>D001
	MOV	R1,@>01FC
	LREX
* pass 2: 99115A, TIM99610
PASS2	LI	R0,>0180		level 2: WP >0180, PC L2
	MOV	R0,@>0008
	LI	R0,L2
	MOV	R0,@>000A
	LI	R12,>9F80		the 16 page registers
	LI	R1,PAGES
	LI	R2,16
LP	LDCR	*R1+,11
	DEC	R2
	JNE	LP
	LI	R12,>9F80
	STCR	@>0200,0
	LI	R12,>9F86
	STCR	@>0202,0
	LI	R12,>9F88
	STCR	@>0204,0
	LI	R12,>1FA0
	SBO	3			mapping on
	LI	R1,>1111
	MOV	R1,@>3000		ST8 = 0: physical >3000
	LI	R1,>CAFE
	DATA	>07C0			LDD
	MOV	R1,@>3000		physical >013000
	MOV	@>3000,@>0206
	DATA	>0780			LDS
	MOV	@>4000,@>0208		physical >013000 too
	SBZ	3			mapping off
	LI	R1,>2222
	DATA	>07C0			LDD: nothing to map
	MOV	R1,@>3000
	MOV	@>3000,@>020A
	SBO	3			mapping on
	LI	R13,>0100		user mode, ST8 = 1, mask 2
	LI	R14,USR
	LI	R15,>0182
	RTWP
USR	MOV	@>3000,@>020C
	LIMI	0			privileged: level 2
	JMP	$
L2	MOV	R15,@>020E
	LI	R1,>5555
	MOV	R1,@>0210
	LIMI	0
	IDLE
PAGES	DATA	>F000,>0001,>0002,>F013,>0013,>0005,>0006,>0007
	DATA	>0008,>0009,>000A,>000B,>000C,>000D,>000E,>000F
	AORG	>FFFC
	DATA	>0100,START
	END
