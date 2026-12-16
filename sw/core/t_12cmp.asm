	IDT	'T12CMP'
* 990/12 string compares and translations (format 12, decision 66):
* CS, SEQB, SNEB, TS, CRC. The Asm Ref CS, SEQB, SNEB and TS examples,
* CS re-executed after an unequal byte, tags, registers and
* autoincrement. CK is R8.
* Avoided (sim990 differs, spec §13.4): CS re-executed to the end of the
* string, tagged SEQB/SNEB, a TS result whose first byte is zero with
* a later one not, tag 0, interrupts (t_x12str).
* Results through R5 from >0200.
* MODEL 12
* DUMP >0200 56
	COPY	regs.inc
	AORG	>FC00
START	LI	R5,>0200
* CS: the Asm Ref example, unequal at byte 2
	SETO	R8
	LI	R0,6
	CS	@IN1,@CORE1,,R8
	STST	R6
	MOV	R6,*R5+			L> A>
	MOV	R8,*R5+			2
* the Asm Ref loop: unequal at 3, then at 7 (status from those bytes)
	SETO	R8
	CS	@STRA,@STRB,15,R8
	STST	R6
	MOV	R6,*R5+
	MOV	R8,*R5+			3
	CS	@STRA,@STRB,15,R8
	STST	R6
	MOV	R6,*R5+			A> only (>07 : >FF)
	MOV	R8,*R5+			7
* equal strings; autoincrement by the length
	SETO	R8
	LI	R1,STRA
	LI	R2,STRA
	CS	*R1+,*R2+,15,R8
	STST	R6
	MOV	R6,*R5+			EQ
	MOV	R8,*R5+			-1
	AI	R1,-STRA
	MOV	R1,*R5+			15
* first bytes signed: >80 : >01
	CS	@N1,@P1,2,R8
	STST	R6
	MOV	R6,*R5+			L>
	SETO	R8
	CS	@P1,@N1,2,R8
	STST	R6
	MOV	R6,*R5+			A>
* later bytes unsigned: 00 80 : 00 01
	SETO	R8
	CS	@Z2,@P2,2,R8
	STST	R6
	MOV	R6,*R5+			L> A>
	MOV	R8,*R5+			1
* tagged: equal tags, unequal at byte 3 (the tag is byte 0)
	SETO	R0
	SETO	R8
	LI	R1,TG1
	LI	R2,TG2
	CS	*R1+,*R2+,,R8
	STST	R6
	MOV	R6,*R5+
	MOV	R8,*R5+			3
	AI	R1,-TG1
	MOV	R1,*R5+			5
* tagged, unequal tags: CK 0, the tags compared
	SETO	R8
	CS	@TG1,@TG3,,R8
	STST	R6
	MOV	R6,*R5+
	MOV	R8,*R5+			0
* length 0
	CLR	R0
	SETO	R8
	CS	@N1,@P1,,R8
	STST	R6
	MOV	R6,*R5+			EQ
	MOV	R8,*R5+
* SEQB: the Asm Ref example, then again to the end
	LI	R0,7
	SETO	R8
	SEQB	@INSEQ,@OUSEQ,,R8
	STST	R6
	MOV	R6,*R5+			EQ
	MOV	R8,*R5+			3
	SEQB	@INSEQ,@OUSEQ,,R8
	STST	R6
	MOV	R6,*R5+			not found
	MOV	R8,*R5+			-1
* masked; autoincrement: source by 2, destination by the length
	SETO	R8
	LI	R1,MSK1
	LI	R2,OUSEQ
	SEQB	*R1+,*R2+,,R8
	STST	R6
	MOV	R6,*R5+
	MOV	R8,*R5+			2 (>A4 & >0F = >04)
	AI	R1,-MSK1
	MOV	R1,*R5+			2
	AI	R2,-OUSEQ
	MOV	R2,*R5+			7
* SNEB: the Asm Ref data; masked, all equal; masked, unequal at 1
	SETO	R8
	SNEB	@INSN,@SN1,,R8
	STST	R6
	MOV	R6,*R5+
	MOV	R8,*R5+			3
	SETO	R8
	SNEB	@INSN2,@SN1,4,R8
	STST	R6
	MOV	R6,*R5+			EQ
	MOV	R8,*R5+			-1
	SETO	R8
	SNEB	@INSN3,@OUSEQ,,R8
	STST	R6
	MOV	R6,*R5+
	MOV	R8,*R5+
* TS: a table of i+1 at >0400
	LI	R1,>0400
	CLR	R2
TB1	MOVB	R2,*R1
	AB	@ONE,*R1+
	AI	R2,>0100
	JNE	TB1
	LI	R0,10
	SETO	R8
	MOVS	@TAB10,@>0300,,R8
	SETO	R8
	LI	R3,>0400
	LI	R4,>0300
	TS	*R3+,*R4+,,R8
	STST	R6
	MOV	R6,*R5+
	MOV	R8,*R5+
	MOV	R3,*R5+			>0500
	MOV	R4,*R5+			>030A
	MOV	@>0300,*R5+
	MOV	@>0302,*R5+
	MOV	@>0308,*R5+
	MOVS	@FF3,@>0310,3,R8	all to zero
	TS	@>0400,@>0310,3,R8
	STST	R6
	MOV	R6,*R5+			EQ
	MOVS	@N1,@>0314,2,R8		>81 first: negative
	TS	@>0400,@>0314,2,R8
	STST	R6
	MOV	R6,*R5+			L>
	MOV	@>0314,*R5+
* CRC: polynomial >A001 in CK + 1, the sum from >FFFF and from 0
	SETO	R8
	LI	R9,>A001
	SETO	@>0320
	LI	R0,9
	CRC	@DIG9,@>0320,,R8
	STST	R6
	MOV	R6,*R5+
	MOV	@>0320,*R5+
	CLR	@>0322
	LI	R3,DIG9
	LI	R4,>0322
	CRC	*R3+,*R4+,4,R8
	MOV	@>0322,*R5+
	AI	R3,-DIG9
	MOV	R3,*R5+			4
	MOV	R4,*R5+			>0324
	CLR	R10
	CRC	@Z2,R10,2,R8
	STST	R6
	MOV	R6,*R5+			EQ only affected
	MOV	R10,*R5+
	LIMI	0
	IDLE
IN1	BYTE	1,5,7,3,2,>0A
CORE1	BYTE	1,5,4,3,2,>0A
STRA	BYTE	>A0,>B0,>C0,>D0,>E0,>F0,>01,>02,>03,>04,>05,>06,>07,>08,>09
STRB	BYTE	>A0,>B0,>C0,>FF,>E0,>F0,>01,>FF,>03,>04,>05,>06,>07,>08,>09
N1	BYTE	>80,>00
P1	BYTE	>01,>00
Z2	BYTE	>00,>80
P2	BYTE	>00,>01
TG1	BYTE	5,1,2,3,4
TG2	BYTE	5,1,2,7,4
TG3	BYTE	4,1,2,3
INSEQ	DATA	>FF0A
OUSEQ	BYTE	>11,>3A,>A4,>0A,>03,>77,>0F
MSK1	DATA	>0F04
INSN	DATA	>FF01
SN1	BYTE	>01,>01,>01,>05,>01,>01,>01
INSN2	DATA	>0301
INSN3	DATA	>F010
ONE	BYTE	1
TAB10	BYTE	'*','#','-','+',',',' ','#','-','"','*'
FF3	BYTE	>FF,>FF,>FF
DIG9	TEXT	'123456789'
	EVEN
	AORG	>FFFC
	DATA	>0100,START
	END
