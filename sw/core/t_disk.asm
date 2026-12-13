	IDT	'TDISK'
* Disk controller at TPCS >F800, level 13 (spec §11.2), on a DS31 image
* made by sim/mkdisk.py: word i of block n is (n & >FF) << 8 | i, block =
* (cylinder x 2 + head) x 24 + sector. Compared with sim990 on memory and on
* the disk image afterwards (the instruction traces differ: sim990 finishes a
* command inside the write to W7, the RTL takes time and the test polls).
* Log at >0200: W0 and W7 after each command (DSKCMD), more words noted below.
* DISK DS31
* NOTRACE
* DUMP >0200 1536
	COPY	regs.inc
DSK	EQU	>F800
LOG	EQU	>0200		W0/W7 pairs
REGS	EQU	>0300		store registers, 3 words
UFMT	EQU	>0308		read unformatted, 3 words
HLOG	EQU	>0310		level-13 handler: W0, W7 at entry
PAT	EQU	>0340		write source, 150 words
RBUF	EQU	>0500		600-byte read over a head and cylinder boundary
WBACK	EQU	>0800		576-byte read of the written sectors
ODD	EQU	>0B10		odd address and count
TIH	EQU	>0B20		transfer inhibit
EXT	EQU	>0B40		extended address
FLAG	EQU	>01FC		handler entries
	AORG	>FC00
START	LI	R10,LOG
	LI	R14,DSK
	LI	R1,>0180		level 13: WP >0180, H13
	MOV	R1,@>0034
	LI	R1,H13
	MOV	R1,@>0036
	LI	R1,HLOG		handler R9: its log pointer
	MOV	R1,@>0180+18
	CLR	@FLAG
	LI	R1,>0500		sentinels >0500->0BFF
FILL	LI	R2,>5A5A
	MOV	R2,*R1+
	CI	R1,>0C00
	JL	FILL
	LI	R1,PAT		write pattern >A000 + i
	LI	R2,>A000
PATL	MOV	R2,*R1+
	INC	R2
	CI	R2,>A000+150
	JL	PATL
* (W0/W7 after reset are not compared: sim990 shows W7 >C000 after an
* attach, the RTL >A100 as sim990's RSET; spec §13.4)
*
* 1  store registers, 6 bytes
	LI	R0,>0000
	CLR	R1
	CLR	R2
	LI	R3,6
	LI	R4,REGS
	LI	R5,>0800
	CLR	R6
	BL	@DSKCMD
* 2  read unformatted, cylinder 5 head 1 sector 7
	LI	R0,>0401
	LI	R1,7
	LI	R2,5
	LI	R3,6
	LI	R4,UFMT
	BL	@DSKCMD
* 3  read 600 bytes from cylinder 0 head 1 sector 23: blocks 47, 48, 49
	LI	R0,>0201
	LI	R1,23
	CLR	R2
	LI	R3,600
	LI	R4,RBUF
	BL	@DSKCMD
* 4  write 300 bytes to cylinder 100 head 0 sector 23 (on into head 1),
*    read 576 back
	LI	R0,>0300
	LI	R1,23
	LI	R2,100
	LI	R3,300
	LI	R4,PAT
	BL	@DSKCMD
	LI	R0,>0200
	LI	R3,576
	LI	R4,WBACK
	BL	@DSKCMD
* 5  odd address >0B11 and count 3: 4 bytes at >0B12, block 96
	LI	R0,>0200
	CLR	R1
	LI	R2,2
	LI	R3,3
	LI	R4,ODD+1
	BL	@DSKCMD
* 6  transfer inhibit: nothing stored
	LI	R0,>0A00
	LI	R2,3
	LI	R3,10
	LI	R4,TIH
	BL	@DSKCMD
* 7  extended address: block 125 to >010B40, written to block 3600
*    (cylinder 75), read back to >0B48; >0B40 must not change
	LI	R0,>0201
	LI	R1,5
	LI	R2,2
	LI	R3,4
	LI	R4,EXT
	LI	R5,>0801
	BL	@DSKCMD
	LI	R0,>0300
	CLR	R1
	LI	R2,75
	BL	@DSKCMD
	LI	R0,>0200
	LI	R3,8
	LI	R4,EXT+8
	LI	R5,>0800
	BL	@DSKCMD
* 8  parameter errors: cylinder, head, sector, unit
	LI	R0,>0200
	CLR	R1
	LI	R2,300
	LI	R3,2
	LI	R4,TIH
	BL	@DSKCMD
	LI	R0,>0203
	CLR	R2
	BL	@DSKCMD
	LI	R0,>0200
	LI	R1,30
	BL	@DSKCMD
	CLR	R1
	LI	R5,>0400
	BL	@DSKCMD
	LI	R5,>0800
* 9  seek with interrupt enable: handler entry once the mask allows it
	LI	R0,>0600
	LI	R2,50
	LI	R6,>1000
	BL	@DSKCMD
	LI	R1,1
	BL	@WAITF
* 10 attention mask set with the attention bit up: interrupt, handler
*    clears the mask
	SOCB	@B08,@1(R14)
	LI	R1,2
	BL	@WAITF
	MOV	*R14,*R10+
* 11 cylinder error with interrupt enable: interrupt enable stays in W7
	LI	R0,>0200
	LI	R2,300
	BL	@DSKCMD
	LI	R1,3
	BL	@WAITF
	MOV	@14(R14),*R10+
	CLR	R6
* 12 restore: attention bit; a write to W2 clears W0
	LI	R0,>0700
	CLR	R2
	BL	@DSKCMD
	MOV	R1,@4(R14)
	MOV	*R14,*R10+
* 13 RSET
	RSET
	MOV	*R14,*R10+
	MOV	@14(R14),*R10+
	LIMI	0
	IDLE
*
* DSKCMD - R0-R6 to W1-W7 (W7 last starts it), wait for idle, log W0, W7.
DSKCMD	MOV	R14,R7
	CLR	*R7+
	MOV	R0,*R7+
	MOV	R1,*R7+
	MOV	R2,*R7+
	MOV	R3,*R7+
	MOV	R4,*R7+
	MOV	R5,*R7+
	MOV	R6,*R7
DSKWT	MOV	*R7,R8
	JLT	DSKDON
	JMP	DSKWT
DSKDON	MOV	*R14,*R10+
	MOV	*R7,*R10+
	B	*R11
*
* WAITF - open the mask until FLAG reaches R1, then close it.
WAITF	LIMI	15
WAITL	C	@FLAG,R1
	JL	WAITL
	LIMI	0
	B	*R11
*
* H13 - level 13: log W0, W7; clear the mask if set, else the completion
H13	LI	R1,DSK
	MOV	*R1,*R9+
	MOV	@14(R1),*R9+
	MOVB	@1(R1),R2
	ANDI	R2,>0800
	JEQ	H13C
	SZCB	@B08,@1(R1)
	JMP	H13X
H13C	MOVB	@B80,@14(R1)
H13X	INC	@FLAG
	RTWP
B08	BYTE	>08
B80	BYTE	>80
	EVEN
	AORG	>FFFC
	DATA	>0100,START
	END
