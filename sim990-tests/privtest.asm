	IDT	'PRIVTEST'
*
* Privilege-violation behaviour probe for sim990 (990/10, 10A, 12 models).
* Runs six user-mode tests; the level-2 error trap and XOP 0 both enter
* HANDLR, which records per test (8 bytes at >0200 + 8*n):
*   +0 saved PC (R14)  +2 saved ST (R15)  +4 error reg >1FC0  +6 probe
* Writes >D0DE to >01FC when done; TESTNO (>01FE) ends at 6.
* Results and interpretation: claude/sim990-reference-model.md.
*
* Build: asm990 -m 10A -l privtest.lst -o privtest.obj privtest.asm
*        python3 boot10a/obj2rom.py privtest.obj privtest.rom
* For -m 12, pad the 1024-byte ROM with zeros to 8192 bytes.
*
R0	EQU	0
R1	EQU	1
R2	EQU	2
R3	EQU	3
R4	EQU	4
R5	EQU	5
R12	EQU	12
R13	EQU	13
R14	EQU	14
R15	EQU	15
TESTNO	EQU	>01FE
DEST	EQU	>0320
UR0	EQU	>0140
UR5	EQU	>014A
UR12	EQU	>0158
	AORG	>FC00
START	LIMI	0
	LI	R1,>0100
	MOV	R1,@>0008
	MOV	R1,@>0040
	LI	R1,HANDLR
	MOV	R1,@>000A
	MOV	R1,@>0042
	CLR	@TESTNO
	BLWP	@LVEC
LVEC	DATA	>0100,LAUNCH
*
HANDLR	MOV	@TESTNO,R1
	SLA	R1,3
	MOV	R14,@>0200(R1)
	MOV	R15,@>0202(R1)
	LI	R12,>1FC0
	STCR	@>0204(R1),0
	MOV	@TESTNO,R2
	SLA	R2,1
	MOV	@PRBTAB(R2),R3
	MOV	*R3,@>0206(R1)
	CLR	R4
	LDCR	R4,0
	INC	@TESTNO
LAUNCH	MOV	@TESTNO,R1
	CI	R1,6
	JHE	DONE
	SLA	R1,1
	MOV	R1,R2
	SLA	R1,2
	A	R2,R1
	MOV	@TTAB(R1),R14
	MOV	@TTAB+2(R1),R15
	MOV	@TTAB+4(R1),@UR0
	MOV	@TTAB+6(R1),@UR5
	MOV	@TTAB+8(R1),@UR12
	LI	R2,>5555
	MOV	R2,@DEST
	LI	R13,>0140
	RTWP
DONE	LI	R1,>D0DE
	MOV	R1,@>01FC
HANG	JMP	HANG
*
* User-mode test code (addresses from the listing)
*
T1	LIMI	>0580		FC98 (immediate at FC9A)
	XOP	R0,0
T2	LDS	@>0300		FC9E (address word at FCA0)
	XOP	R0,0
T3	LDS	*R5+		FCA4
	XOP	R0,0
T4	STCR	@DEST,0		FCA8
	XOP	R0,0
T5	LDCR	*R5+,0		FCAE
	XOP	R0,0
T6	LIMI	>0580		FCB2, run with mask 0
	XOP	R0,0
*
*	 PC   ST     R0  R5     R12
TTAB	DATA	T1,>010F,0,0,0
	DATA	T2,>010F,0,0,0
	DATA	T3,>010F,0,>0300,0
	DATA	T4,>010F,0,0,>1FC0
	DATA	T5,>010F,0,>0300,>1FA0
	DATA	T6,>0100,0,0,0
PRBTAB	DATA	UR0,UR0,UR5,DEST,UR5,UR0
*
	AORG	>FFFC
	DATA	>0080,START
	END
