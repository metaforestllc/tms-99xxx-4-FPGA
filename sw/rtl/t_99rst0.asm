	IDT	'T99RST0'
* Restartable faults with the 10A mapper (decision 85, spec §8.8), RTL
* only: the 99115A with mapper setting 0 and >7F40 bit 8 (RST) on.
* Map file 0 is the identity; map file 1 (the user's) maps >0000->2FFF
* to the same physical addresses in all three segments, so a user access
* at >3000 or above is a limit error. The user runs MOV *R1+,*R2+ with
* R2 = >3000; the level 2 handler logs the error register, the saved PC
* and R1, R2, opens map file 1 to the whole 64 KB (L1 = >0000) and returns
* with RTWP, so the MOV runs again and completes. The LIMI after it is a
* privileged-operation error, logged, and the test ends.
* MODEL 99115A
* DUMP >0200 10
* EXPECT >0200 >0803	mapping error, CPU ID 3
* EXPECT >0202 >0400	   the saved PC: the MOV
* EXPECT >0204 >0300	   R1 as before the MOV
* EXPECT >0206 >3000	   R2 as before the MOV
* EXPECT >0208 >4003	LIMI after the MOV ran again
* EXPECT >020A >0406
* EXPECT >020C >0302	   each incremented once
* EXPECT >020E >3002
* EXPECT >0210 >ABCD	the word was moved
* EXPECT >0212 >5555	the end
	COPY	../core/regs.inc
	AORG	>FC00
START	LI	R0,>0180		level 2: WP >0180, PC L2
	MOV	R0,@>0008
	LI	R0,L2
	MOV	R0,@>000A
	LI	R0,>0200		the handler's log pointer (its R9)
	MOV	R0,@>0192
	LI	R0,>ABCD
	MOV	R0,@>0300
	LI	R0,>CCB1		MOV *R1+,*R2+
	MOV	R0,@>0400
	LI	R0,>0300		LIMI 0
	MOV	R0,@>0402
	CLR	@>0404
	LI	R0,>10FF		JMP $
	MOV	R0,@>0406
	LI	R12,>9F80		map file 0
	LI	R1,MAP0
	LI	R2,6
LP0	LDCR	*R1+,11
	DEC	R2
	JNE	LP0
	LI	R12,>9F90		map file 1
	LI	R2,6
LP1	LDCR	*R1+,11
	DEC	R2
	JNE	LP1
	LI	R12,>1FA0
	SBO	3			mapping on
	LI	R12,>7F40
	SBO	8			restartable faults
	LI	R0,>0300		the user's R1, R2
	MOV	R0,@>0142
	LI	R0,>3000
	MOV	R0,@>0144
	LI	R13,>0140		user mode, map file 1, mask 2
	LI	R14,>0400
	LI	R15,>0182
	RTWP
*
L2	LI	R12,>1FC0
	CLR	R1
	STCR	R1,0			the error register
	MOV	R1,*R9+
	MOV	R14,*R9+		the saved PC
	MOV	@>0142,*R9+
	MOV	@>0144,*R9+
	CLR	R0
	LDCR	R0,0			clear the error bits
	ANDI	R1,>4000
	JNE	DONE
	LI	R12,>9F90		map file 1 L1 = >0000: all 64 KB
	LDCR	R0,11
	RTWP				and run the MOV again
DONE	MOV	@>3000,*R9+
	LI	R0,>5555
	MOV	R0,*R9+
	LIMI	0
	IDLE
* map files: L1 B1 L2 B2 L3 B3 (limits are one's complements)
MAP0	DATA	>0000,>0000,>0000,>0000,>0000,>0000
MAP1	DATA	>D000,>0000,>D000,>0000,>D000,>0000
	AORG	>FFFC
	DATA	>0100,START
	END
