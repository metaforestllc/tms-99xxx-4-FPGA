	IDT	'T99XOP'
* RTL-only checks of the 99115A's XOP (spec §6.9; DM §7.3.1, §10.5.4):
*  - with ST11 = 1, XOP is a MID: ILLOP and the level-2 trap, the saved PC
*    at the word after the opcode, the saved ST unchanged, no XOP vector
*    taken (the 99110A with no external Macrostore);
*  - with ST11 = 0, XOP runs through its vector; it sets ST6 and clears
*    ST7-ST11 (the 990 rule clears only ST7 and ST8);
*  - the trap keeps ST6 and clears ST7-ST11 (DM §4: the 990 rule, as
*    sim990, clears ST6 and keeps ST9).
* The level-2 handler records its own ST, the saved PC, the saved ST and
* the error register from >0240, clears the error register and returns.
* MODEL 99115A
* DUMP >0200 48
* EXPECT >0200 >0000
* EXPECT >0202 >006F
* EXPECT >0204 >3333
* EXPECT >0206 >020F
* EXPECT >0240 >0201
* EXPECT >0242 X1
* EXPECT >0244 >0252
* EXPECT >0246 >2000
	COPY	../core/regs.inc
	AORG	>FC00
START	LI	R1,>0180		level 2: WP >0180, PC ERRH
	MOV	R1,@>0008
	LI	R1,ERRH
	MOV	R1,@>000A
	LI	R1,>01C0		XOP 1: WP >01C0, PC XOPH
	MOV	R1,@>0044
	LI	R1,XOPH
	MOV	R1,@>0046
	LI	R1,>0240		handler's record pointer (its R10)
	MOV	R1,@>0194
	LI	R5,>0200
	CLR	@>01D0			XOP handler's R8: set if it runs
* ST6, ST9, ST11 set, mask 2: XOP is a MID
	LI	R1,>0252
	LST	R1
	XOP	R3,1
X1	LI	R1,>0002		ST11 off again
	LST	R1
	MOV	@>01D0,*R5+		the XOP handler did not run: 0
* ST11 = 0, ST9 and ST10 set, mask 15: XOP runs and clears ST7-ST11
	LI	R1,>006F
	LST	R1
	XOP	R3,1
	STST	R2
	MOV	R2,*R5+			back: >006F restored
	LI	R1,>3333
	MOV	R1,*R5+
	LIMI	0
	IDLE
XOPH	STST	R2			in the XOP routine: ST6 set, ST7-11 clear
	MOV	R2,@>0206
	SETO	R8
	RTWP
ERRH	STST	R2
	MOV	R2,*R10+
	MOV	R14,*R10+
	MOV	R15,*R10+
	LI	R12,>1FC0
	STCR	*R10+,0
	CLR	R1
	LDCR	R1,0
	RTWP
	AORG	>FFFC
	DATA	>0100,START
	END
