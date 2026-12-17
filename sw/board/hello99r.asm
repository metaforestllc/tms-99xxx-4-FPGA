	IDT	'HELLO99R'
*
* hello99r.asm - hello99 in ROM form, the boot ROM of the h99 build step
* (board/cmoda7/build.sh). A BIOS entry with personality 4 and device 3
* (boot ROM) copies it to RAM >FC00 and restarts into it under code 4
* (decision 74).
*
* It prints a line on the 9902 console, then drives the disk controller
* over the CRU (R12 >9F40->9F4E, docs/disk-programming.md): W7 as found,
* then a store registers command (3 words of geometry by DMA to >0300)
* and W7 after it, and stops. With a card in, W7 ends >C000 and the words
* are words per track, sectors per track << 8 | overhead/2, heads << 11 |
* cylinders. With no card: W7 >A001 (unit error).
*
	AORG	>FC00
START	LIMI	0
	LI	R1,MSG1
	BL	@PUTS
	LI	R12,>9F4E		W7 as found
	STCR	R2,0
	BL	@PHEX
* store registers: W1-W7 from CMD, count 11 steps R12 by 2
	LI	R12,>9F42
	LI	R3,CMD
	LI	R4,7
SR1	LDCR	*R3+,11
	DEC	R4
	JNE	SR1
	LI	R12,>9F4E
SR2	STCR	R2,0			wait for idle
	JLT	SR3
	JMP	SR2
SR3	LI	R1,MSG2
	BL	@PUTS
	BL	@PHEX
	LI	R1,MSG3
	BL	@PUTS
	LI	R5,>0300
	LI	R6,3
SR4	LI	R1,MSG4
	BL	@PUTS
	MOV	*R5+,R2
	BL	@PHEX
	DEC	R6
	JNE	SR4
	LI	R1,MCRLF
	BL	@PUTS
	LI	R12,>1700
DONE	TB	23			XSRE: the last character has gone
	JNE	DONE
	IDLE
*
* PUTS: the string at R1 (0 ends it). Uses R0, R12.
PUTS	LI	R12,>1700
PS1	MOVB	*R1+,R0
	JEQ	PS3
PS2	TB	22			XBRE
	JNE	PS2
	LDCR	R0,8
	JMP	PS1
PS3	RT
*
* PHEX: R2 as 4 hex digits. Uses R0, R7, R8, R12.
PHEX	LI	R12,>1700
	LI	R7,4
PH1	MOV	R2,R8
	SRL	R8,12
	MOVB	@HEXD(R8),R0
PH2	TB	22
	JNE	PH2
	LDCR	R0,8
	SLA	R2,4
	DEC	R7
	JNE	PH1
	RT
*
CMD	DATA	>0000,0,0,6,>0300,>0800,>0000	W1-W7: store registers, 6 bytes to >0300
HEXD	TEXT	'0123456789ABCDEF'
MSG1	BYTE	>0D,>0A
	TEXT	'Hello from the 99115A boot ROM; disk W7 >'
	BYTE	0
MSG2	TEXT	', after store registers >'
	BYTE	0
MSG3	BYTE	>0D,>0A
	TEXT	'Geometry:'
	BYTE	0
MSG4	TEXT	' >'
	BYTE	0
MCRLF	BYTE	>0D,>0A,0
	EVEN
*
	AORG	>FFFC
	DATA	>0100,START
	END
