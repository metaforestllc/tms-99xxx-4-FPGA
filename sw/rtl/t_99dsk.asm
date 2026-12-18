	IDT	'T99DSK'
* RTL-only checks of the disk controller on the CRU under the 99115A
* (decisions 74, 75; spec §6.9, §11.2), on the DS31 image of t_disk
* (word i of block n is (n & >FF) << 8 | i):
*  - W0-W7 are the parallel CRU words at R12 >9F40->9F4E: LDCR and STCR
*    with a word count (CNT 11 steps R12 by 2);
*  - a read of 32 bytes from cylinder 0, head 1, sector 2 (block 26);
*  - W6 bits 7-5 are buffer address bits 23-21: >0820 puts the buffer at
*    >200500, outside the 21-bit space, so nothing is stored and the
*    command still completes (decision 75);
*  - a byte STCR reads the register's left byte; a byte LDCR is ignored;
*  - interrupt 13 at completion, the handler clears it by writing W7;
*  - >F800->FFFF is plain RAM: writes there don't reach the controller.
* Log at >0200 (R10), level-13 handler at WP >0180 logs from >0240.
* MODEL 99115A
* DISK DS31
* DUMP >0200 512
* EXPECT >0200 >A100
* EXPECT >0202 >C000
* EXPECT >0204 >C000
* EXPECT >0206 >0820
* EXPECT >0208 >C000
* EXPECT >020A >0820
* EXPECT >020C >1234
* EXPECT >020E >4321
* EXPECT >0210 >8000
* EXPECT >0212 >0003	no error recorded (the CPU ID, decision 82)
* EXPECT >0214 >D0D0
* EXPECT >0240 >C000
* EXPECT >0242 >0001
* EXPECT >0400 >1A00
* EXPECT >0402 >1A01
* EXPECT >041E >1A0F
* EXPECT >0420 >5A5A
* EXPECT >0500 >5A5A
* EXPECT >053E >5A5A
* EXPECT >0580 >1A00
* EXPECT >059E >1A0F
* EXPECT >05A0 >5A5A
	COPY	../core/regs.inc
LOG	EQU	>0200
HLOG	EQU	>0240
FLAG	EQU	>0242
DW1	EQU	>9F42		W1; W0 is >9F40
DW4	EQU	>9F48
DW6	EQU	>9F4C
DW7	EQU	>9F4E
	AORG	>FC00
START	LI	R10,LOG
	LI	R1,>0180		level 13: WP >0180, PC H13
	MOV	R1,@>0034
	LI	R1,H13
	MOV	R1,@>0036
	CLR	@FLAG
	LI	R1,>0400		sentinels >0400->05FF
	LI	R2,>5A5A
FILL	MOV	R2,*R1+
	CI	R1,>0600
	JL	FILL
* 1. W7 after reset
	LI	R12,DW7
	STCR	*R10+,0
* 2. read 32 bytes of block 26 to >0400: W1-W6 from RDCMD, then W7 = 0
	LI	R12,DW1
	LI	R2,RDCMD
	LDCR	*R2+,11			W1, R12 steps to W2
	LDCR	*R2+,11
	LDCR	*R2+,11
	LDCR	*R2+,11
	LDCR	*R2+,11
	LDCR	*R2+,11			W6, R12 = >9F4E
	CLR	R1
	LDCR	R1,0			W7 = 0: start
	BL	@WAIT
* 3. the same read to >200500: W6 bit 5 is address bit 21
	LI	R12,DW4
	LI	R1,32
	LDCR	R1,11			W4
	LI	R1,>0500
	LDCR	R1,11			W5
	LI	R1,>0820
	LDCR	R1,11			W6
	CLR	R1
	LDCR	R1,0
	BL	@WAIT
	LI	R12,DW6			W6 keeps the bits
	STCR	*R10+,0
* 4. a byte read gives W7's left byte; a byte write to W6 is ignored
	LI	R12,DW7
	CLR	R1
	STCR	R1,8
	MOV	R1,*R10+
	LI	R12,DW6
	LI	R1,>FF00
	LDCR	R1,8
	STCR	*R10+,0
* 5. interrupt 13: read to >0580 with W7's interrupt enable
	LI	R12,DW4
	LI	R1,32
	LDCR	R1,11
	LI	R1,>0580
	LDCR	R1,11
	LI	R1,>0800
	LDCR	R1,11
	LI	R1,>1000
	LDCR	R1,0
	LIMI	15
IW	MOV	@FLAG,R1
	JEQ	IW
	LIMI	0
* 6. >F800->FFFF is RAM
	LI	R1,>1234
	MOV	R1,@>F800
	MOV	@>F800,*R10+
	LI	R1,>4321
	MOV	R1,@>F80E
	MOV	@>F80E,*R10+
	LI	R12,DW7			still the handler's >8000
	STCR	*R10+,0
* 7. no error recorded
	LI	R12,>1FC0
	STCR	*R10+,0
	LI	R1,>D0D0		done
	MOV	R1,*R10+
	IDLE
*
* WAIT: poll W7 until idle (bit 0), log it
WAIT	LI	R12,DW7
WT1	STCR	R1,0
	JLT	WT2
	JMP	WT1
WT2	MOV	R1,*R10+
	RT
*
* level 13: log W7, clear the request with a write to W7, count
H13	LI	R12,DW7
	STCR	@HLOG,0
	LI	R1,>8000
	LDCR	R1,0
	INC	@FLAG
	RTWP
*
RDCMD	DATA	>0201,>0002,>0000,32,>0400,>0800
*
	AORG	>FFFC
	DATA	>0100,START
	END
