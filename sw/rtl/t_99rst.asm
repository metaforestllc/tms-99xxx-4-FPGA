	IDT	'T99RST'
* The 99115A's restartable faults and mapped supervisor (decision 85,
* spec §8.7, §8.8), RTL only, on the TIM99610 (mapper 1) with PROT.
* Pass 1 (990/10A after hard reset): code 4 and mapper 1; LREX.
* Pass 2 (99115A, mapper 1, mapping on, PROT, restartable faults on):
*  D set identity; page 5 not valid, page 6 write protected, page 8 not
*  valid. The level 2 handler logs the error register, the saved PC, the
*  fault address and two words the case names (LA1, LA2). On a mapping
*  error it clears NV and WP in the faulting page's register and returns
*  with RTWP, so the instruction runs again (demand paging); on a
*  privileged-operation error it goes on at NEXT.
*  1: user MOV *R1+,*R2+ to page 6: the saved PC is the MOV, R1 and R2
*     as before it; run again, it completes.
*  2: supervisor LDS; MOV *R3+,R4 from user page 5: the saved PC is the
*     LDS, R3 as before.
*  3: user B @>8000, a fetch from page 8: the saved PC is >8000.
*  4: restartable faults off: case 1 as on the plain 610: the saved PC is
*     past the MOV, R1 and R2 incremented, and RTWP skips the MOV.
*  5: mapped supervisor: the supervisor set at >9FE0 maps page 9 to frame
*     5 while it is on.
* ROMRAM
* DUMP >0200 50
* EXPECT >0200 >0112	>7F40 bits 0-8: mapper 1, PROT, RST
* EXPECT >0202 >0803	1: mapping error, CPU ID 3
* EXPECT >0204 U1	   the saved PC: the MOV
* EXPECT >0206 >6000	   fault address
* EXPECT >0208 >2000	   R1 as before the MOV
* EXPECT >020A >6000	   R2 as before the MOV
* EXPECT >020C >4003	   LIMI after the MOV ran again
* EXPECT >020E U1X
* EXPECT >0210 >6000
* EXPECT >0212 >2002	   each incremented once
* EXPECT >0214 >6002
* EXPECT >0216 >ABCD	   the word was moved
* EXPECT >0218 >0803	2: the LDS operand
* EXPECT >021A S2	   the saved PC: the LDS
* EXPECT >021C >5000
* EXPECT >021E >5000	   R3 as before
* EXPECT >0220 >0000	   R4 as before
* EXPECT >0222 >5002	   after the restart
* EXPECT >0224 >5555
* EXPECT >0226 >0803	3: the fetch from page 8
* EXPECT >0228 >8000	   the saved PC: the fetch address
* EXPECT >022A >8000
* EXPECT >022C >2002
* EXPECT >022E >6002
* EXPECT >0230 >4003	   LIMI at >8000 ran
* EXPECT >0232 >8004
* EXPECT >0234 >8000
* EXPECT >0236 >2002
* EXPECT >0238 >6002
* EXPECT >023A >0803	4: restartable faults off
* EXPECT >023C U4N	   the saved PC: past the MOV
* EXPECT >023E >6000
* EXPECT >0240 >2002	   R1 and R2 incremented
* EXPECT >0242 >6002
* EXPECT >0244 >4003	   RTWP went on to the LIMI
* EXPECT >0246 U4X
* EXPECT >0248 >6000
* EXPECT >024A >2002
* EXPECT >024C >6002
* EXPECT >024E >1111	   the MOV was not done
* EXPECT >0250 >5555	5: supervisor read of >9000 through frame 5
* EXPECT >0252 >0005	   the supervisor register 9 read back
* EXPECT >0254 >0092	   >7F40 bits 0-8: mapper 1, PROT, MSV
* EXPECT >0256 >9999	   MSV off: >9000 unmapped
* EXPECT >0258 >5555	the end
	COPY	../core/regs.inc
LOGP	EQU	>01F0			log pointer
NEXT	EQU	>01F2			where level 2 goes on (privileged op)
LA1	EQU	>01F4			the words the handler logs
LA2	EQU	>01F6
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
	MOV	R9,@LOGP
	LI	R1,>ABCD
	MOV	R1,@>2000
	LI	R1,>1111
	MOV	R1,@>6000
	LI	R1,>5555
	MOV	R1,@>5000
	LI	R1,>9999
	MOV	R1,@>9000
	LI	R1,>0300		LIMI 0
	MOV	R1,@>8000
	CLR	@>8002
	LI	R12,>9F80		the D set
	LI	R1,DPAGES
	LI	R2,16
LP1	LDCR	*R1+,11
	DEC	R2
	JNE	LP1
	LI	R12,>1FA0
	SBO	3			mapping on
	LI	R12,>7F40
	SBO	4			PROT
	SBO	8			restartable faults
	CLR	R1
	STCR	R1,9
	MOV	R1,*R9+
	MOV	R9,@LOGP
* case 1: a user MOV *R1+,*R2+ to write-protected page 6
	LI	R0,C2
	MOV	R0,@NEXT
	LI	R0,>0142
	MOV	R0,@LA1
	LI	R0,>0144
	MOV	R0,@LA2
	LI	R0,>2000
	MOV	R0,@>0142
	LI	R0,>6000
	MOV	R0,@>0144
	LI	R14,U1
	JMP	USER
C2	MOV	@LOGP,R9
	MOV	@>6000,*R9+
	MOV	R9,@LOGP
* case 2: supervisor LDS, an operand on user page 5 (not valid)
	LI	R12,>9F8A
	LI	R1,>8005
	LDCR	R1,0
	LI	R0,>0106
	MOV	R0,@LA1
	LI	R0,>0108
	MOV	R0,@LA2
	LI	R3,>5000
	CLR	R4
	LIMI	2
S2	DATA	>0780			LDS
	MOV	*R3+,R4
	LIMI	0
	MOV	@LOGP,R9
	MOV	R3,*R9+
	MOV	R4,*R9+
	MOV	R9,@LOGP
* case 3: a user fetch from page 8 (not valid)
	LI	R0,C4
	MOV	R0,@NEXT
	LI	R0,>0142
	MOV	R0,@LA1
	LI	R0,>0144
	MOV	R0,@LA2
	LI	R14,>8000
	JMP	USER
* case 4: restartable faults off
C4	LI	R12,>7F40
	SBZ	8
	LI	R12,>9F8C
	LI	R1,>4006
	LDCR	R1,0
	LI	R1,>1111
	MOV	R1,@>6000
	LI	R0,C5
	MOV	R0,@NEXT
	LI	R0,>2000
	MOV	R0,@>0142
	LI	R0,>6000
	MOV	R0,@>0144
	LI	R14,U4
	JMP	USER
C5	MOV	@LOGP,R9
	MOV	@>6000,*R9+
* case 5: the mapped supervisor
	LI	R12,>9FE0		the supervisor set
	LI	R1,SPAGES
	LI	R2,16
LP2	LDCR	*R1+,11
	DEC	R2
	JNE	LP2
	LI	R12,>7F40
	SBO	7			MSV
	MOV	@>9000,*R9+
	LI	R12,>9FF2		supervisor register 9
	STCR	*R9+,0
	LI	R12,>7F40
	CLR	R1
	STCR	R1,9
	MOV	R1,*R9+
	SBZ	7
	MOV	@>9000,*R9+
	LI	R1,>5555
	MOV	R1,*R9+
	LIMI	0
	IDLE
*
USER	LI	R13,>0140		user mode, ST8 = 1, mask 2
	LI	R15,>0182
	RTWP
U1	MOV	*R1+,*R2+
	LIMI	0
U1X	JMP	$
U4	MOV	*R1+,*R2+
U4N	LIMI	0
U4X	JMP	$
*
L2	MOV	@LOGP,R9
	LI	R12,>1FC0
	CLR	R1
	STCR	R1,0			the error register
	MOV	R1,*R9+
	MOV	R14,*R9+		the saved PC
	LI	R12,>9FC0
	STCR	*R9+,0			fault address
	MOV	@LA1,R2
	MOV	*R2,*R9+
	MOV	@LA2,R2
	MOV	*R2,*R9+
	MOV	R9,@LOGP
	LI	R12,>1FC0
	CLR	R0
	LDCR	R0,0			clear the error bits
	ANDI	R1,>4000
	JNE	PRIV
	LI	R12,>9FC0		map the page: clear NV and WP
	STCR	R3,0
	SRL	R3,12
	SLA	R3,1
	MOV	@DPAGES(R3),R4
	ANDI	R4,>0FFF
	AI	R3,>9F80
	MOV	R3,R12
	LDCR	R4,0
	RTWP				and run it again
PRIV	LWPI	>0100
	MOV	@NEXT,R0
	B	*R0
*
DPAGES	DATA	>0000,>0001,>0002,>0003,>0004,>8005,>4006,>0007
	DATA	>8008,>0009,>000A,>000B,>000C,>000D,>000E,>000F
SPAGES	DATA	>0000,>0001,>0002,>0003,>0004,>0005,>0006,>0007
	DATA	>0008,>0005,>000A,>000B,>000C,>000D,>000E,>000F
	AORG	>FFFC
	DATA	>0100,START
	END
