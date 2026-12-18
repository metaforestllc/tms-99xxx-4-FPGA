	IDT	'T99PROT'
* The 99115A's TIM99610 options (decision 83, docs/mapper99.md §6, spec
* §8.7), RTL only. LREX enters START again, so START checks a marker.
* Pass 1 (990/10A after hard reset): code 4 and mapper 1; LREX.
* Pass 2 (99115A, mapper 1, mapping on):
*  D set: identity, page 3 at >013, page 4 at >014, page 5 not valid
*  (>8005), page 6 write protected (>4006). I set (>9FA0): page 3 at
*  >014, page 15 at >00F, the rest frame 0.
*  - options off: bits 0-1 read 0; PROT on: they read back;
*  - PROT, user mode: a read of page 5, a write to page 6 (its read is
*    allowed) and a fetch from page 5 each trap to level 2 (error bit 11)
*    and set the fault registers (>9FC0, >9FC2); the write is not done;
*  - IDS: user code at logical >3000 comes from the I set (physical
*    >014000) while its data at >3000 comes from the D set (>013000);
*  - LDI: LDS/LDD operands reach the I set only while it is on;
*  - options off: the plain 610, no faults.
* The level 2 handler logs the error register, the saved PC and the two
* fault registers, then clears the error register.
* ROMRAM
* DUMP >0200 34
* EXPECT >0200 >0005	register 5, options off: bits 0-1 read 0
* EXPECT >0202 >0014	I register 3
* EXPECT >0204 >1200	>7F40 bits 0-6: mapper 1, PROT
* EXPECT >0206 >8005	PROT on: register 5 not valid
* EXPECT >0208 >4006	register 6 write protected
* EXPECT >020A >0803	1: mapping error (bit 11), CPU ID 3
* EXPECT >020C U1X	   the next instruction
* EXPECT >020E >5000	   fault address
* EXPECT >0210 >8000	   not valid, a read
* EXPECT >0212 >0803	2: the write to page 6
* EXPECT >0214 U2X
* EXPECT >0216 >6002
* EXPECT >0218 >6000	   write protect, a write
* EXPECT >021A >1234	   the write was not done
* EXPECT >021C >6666	   the read of page 6 was allowed
* EXPECT >021E >0803	3: the fetch from page 5
* EXPECT >0220 >5002	   PC past the failed fetch
* EXPECT >0222 >5000
* EXPECT >0224 >9000	   not valid, an instruction fetch
* EXPECT >0226 >4003	4: IDS; LIMI in user mode (PRIVOP)
* EXPECT >0228 >3008	   the user ran at >3000 from the I set
* EXPECT >022A >5000	   fault registers kept
* EXPECT >022C >9000
* EXPECT >022E >CAFE	   the user's data at >3000: the D set
* EXPECT >0230 >CAFE	5: LDS, LDI off: the D set
* EXPECT >0232 >C160	   LDI on: the I set
* EXPECT >0234 >7777	   LDD with LDI wrote the I set's frame
* EXPECT >0236 >4003	6: options off, LIMI
* EXPECT >0238 U6X
* EXPECT >023A >5000
* EXPECT >023C >9000
* EXPECT >023E >5555	   page 5 read: no fault
* EXPECT >0240 >5555	   page 6 written: no fault
* EXPECT >0242 >5555	the end
	COPY	../core/regs.inc
LOGP	EQU	>01F0			log pointer
NEXT	EQU	>01F2			where level 2 goes on
	AORG	>FC00
START	MOV	@>01FC,R1
	CI	R1,>D083
	JEQ	PASS2
* pass 1: 990/10A
	LI	R12,>7FFA		the personality field
	LI	R1,>0400		code 4: 99115A
	LDCR	R1,3
	LI	R12,>7F40
	LI	R1,>0200		mapper 1, MID mode 0
	LDCR	R1,3
	LI	R1,>D083
	MOV	R1,@>01FC
	LREX
* pass 2
PASS2	LI	R0,>0180		level 2: WP >0180, PC L2
	MOV	R0,@>0008
	LI	R0,L2
	MOV	R0,@>000A
	LI	R9,>0200
	LI	R1,>5555		physical memory the user reaches
	MOV	R1,@>5000
	LI	R1,>6666
	MOV	R1,@>6000
	LI	R1,>1234
	MOV	R1,@>6002
	LI	R12,>9F80		the D set
	LI	R1,DPAGES
	LI	R2,16
LP1	LDCR	*R1+,11
	DEC	R2
	JNE	LP1
	LI	R12,>9FA0		the I set
	LI	R1,IPAGES
	LI	R2,16
LP2	LDCR	*R1+,11
	DEC	R2
	JNE	LP2
	LI	R12,>1FA0
	SBO	3			mapping on
	LI	R1,>CAFE
	DATA	>07C0			LDD
	MOV	R1,@>3000		physical >013000
	LI	R1,>C160		MOV @>3000,R5
	DATA	>07C0
	MOV	R1,@>4000		physical >014000
	LI	R1,>3000
	DATA	>07C0
	MOV	R1,@>4002
	LI	R1,>0300		LIMI 0
	DATA	>07C0
	MOV	R1,@>4004
	CLR	R1
	DATA	>07C0
	MOV	R1,@>4006
* register readback, options off and PROT on
	LI	R12,>9F8A		register 5
	STCR	*R9+,0
	LI	R12,>9FA6		I register 3
	STCR	*R9+,0
	LI	R12,>7F40
	SBO	4			PROT
	CLR	R1
	STCR	R1,7			>7F40 bits 0-6 (a byte)
	MOV	R1,*R9+
	LI	R12,>9F8A
	STCR	*R9+,0
	LI	R12,>9F8C
	STCR	*R9+,0
	MOV	R9,@LOGP
* case 1: a user read of page 5
	LI	R0,C2
	MOV	R0,@NEXT
	LI	R14,U1
	JMP	USER
* case 2: a user read of page 6, then a write
C2	LI	R0,C3
	MOV	R0,@NEXT
	LI	R14,U2
	JMP	USER
* case 3: a user fetch from page 5
C3	MOV	@>6002,*R9+		not written
	MOV	@>0160,*R9+		the user's read of page 6
	MOV	R9,@LOGP
	LI	R0,C4
	MOV	R0,@NEXT
	LI	R14,U3
	JMP	USER
* case 4: IDS; the user runs at >3000 from the I set
C4	LI	R12,>7F40
	SBO	5			IDS
	LI	R0,C5
	MOV	R0,@NEXT
	LI	R14,>3000
	JMP	USER
* case 5: LDI, supervisor
C5	MOV	@>014A,*R9+		the user's R5
	DATA	>0780			LDS, LDI off: the D set
	MOV	@>3000,*R9+
	LI	R12,>7F40
	SBO	6			LDI
	DATA	>0780			LDS: the I set
	MOV	@>3000,*R9+
	LI	R1,>7777
	DATA	>07C0			LDD: the I set
	MOV	R1,@>3008
	SBZ	6
	DATA	>0780			LDS of D page 4: the same frame
	MOV	@>4008,*R9+
	MOV	R9,@LOGP
* case 6: options off, the plain 610
	SBZ	5
	SBZ	4
	LI	R0,C7
	MOV	R0,@NEXT
	LI	R14,U6
	JMP	USER
C7	MOV	@>0162,*R9+
	MOV	@>6000,*R9+
	LI	R1,>5555
	MOV	R1,*R9+
	LIMI	0
	IDLE
*
USER	LI	R13,>0140		user mode, ST8 = 1, mask 2
	LI	R15,>0182
	RTWP
U1	MOV	@>5000,R5
U1X	JMP	$
U2	MOV	@>6000,R5
	MOV	R5,@>0160
	MOV	R5,@>6002
U2X	JMP	$
U3	B	@>5000
U6	MOV	@>5000,R5
	MOV	R5,@>0162
	MOV	R5,@>6000
	LIMI	0
U6X	JMP	$
*
L2	MOV	@LOGP,R9
	LI	R12,>1FC0
	STCR	*R9+,0			the error register
	MOV	R14,*R9+		the saved PC
	LI	R12,>9FC0
	STCR	*R9+,0			fault address
	LI	R12,>9FC2
	STCR	*R9+,0			fault status
	MOV	R9,@LOGP
	LI	R12,>1FC0
	CLR	R0
	LDCR	R0,0			clear the error bits
	LWPI	>0100
	MOV	@LOGP,R9
	MOV	@NEXT,R0
	B	*R0
*
DPAGES	DATA	>0000,>0001,>0002,>0013,>0014,>8005,>4006,>0007
	DATA	>0008,>0009,>000A,>000B,>000C,>000D,>000E,>000F
IPAGES	DATA	>0000,>0000,>0000,>0014,>0000,>0000,>0000,>0000
	DATA	>0000,>0000,>0000,>0000,>0000,>0000,>0000,>000F
	AORG	>FFFC
	DATA	>0100,START
	END
