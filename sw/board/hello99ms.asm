	IDT	'HELLO9MS'
*
* hello99ms.asm - a 99115A boot image with a Macrostore section (decision
* 78; the format is in docs/disk-programming.md section 8). The BIOS
* loads it like hello99.asm, then sends the section's words through the
* load port (CRU >7F00, >7F20) to Macrostore >0800 before the restart.
*
* Boot it from an entry with MID mode 1 (Macrostore first). The program
* runs opcode >0000, a MID: entry 0 of the table at >0800 sets the
* caller's R1 to >600D. It prints "Macrostore OK" if that happened, or
* "Macrostore FAIL" (with MID mode 0 the opcode traps at level 2 instead,
* and the level-2 vector here leads to the FAIL line too). Then it stops.
*
* Make the image (the bytes from >2000 for the header's length plus the
* Macrostore section's length, in words):
*   asm990 -m 12 -o hello99ms.obj hello99ms.asm
*   python3 boot10a/obj2rom.py hello99ms.obj hello99ms.img 0x2000 LENGTH
*
	AORG	>2000
HDR	DATA	>9916			magic: with a Macrostore section
	DATA	HDR			load address
	DATA	(IEND-HDR)/2		length in words, header included
	DATA	>3000			WP
	DATA	ENTRY			PC
	DATA	>0800			Macrostore address of the section
	DATA	(MSE-MSB)/2		its length in words
*
ENTRY	LIMI	0
	LI	R0,>3020		level 2: WP >3020, PC BAD
	MOV	R0,@>0008
	LI	R0,BAD
	MOV	R0,@>000A
	CLR	R1
	DATA	>0000			a MID opcode: Macrostore entry 0
	LI	R2,MOK
	CI	R1,>600D
	JEQ	PRINT
BAD	LWPI	>3000
	LIMI	0			(the trap left mask 1)
	LI	R2,MBAD
PRINT	LI	R12,>1700		9902
NEXT	MOVB	*R2+,R0
	JEQ	DONE
WAIT	TB	22			XBRE: the transmit buffer is empty
	JNE	WAIT
	LDCR	R0,8
	JMP	NEXT
DONE	TB	23			XSRE: the last character has gone
	JNE	DONE
	IDLE
*
MOK	BYTE	>0D,>0A
	TEXT	'Macrostore OK'
	BYTE	>0D,>0A,0
MBAD	BYTE	>0D,>0A
	TEXT	'Macrostore FAIL'
	BYTE	>0D,>0A,0
	EVEN
IEND	EQU	$
*
* The Macrostore section: loaded at Macrostore >0800 (the entry table)
MSB	DATA	H0-MSB+>0800		entry 0: opcodes >0000->00FF
	DATA	0,0,0,0,0,0,0,0,0	the rest: the baseline trap
H0	LI	R0,>600D		the caller's R1
	MOV	R0,@2(R13)
	RTWP
MSE	EQU	$
	END
