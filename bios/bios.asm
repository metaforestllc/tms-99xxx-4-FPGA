	IDT	'BIOS'
*
* bios.asm - the first BIOS (decision 64 step 2; spec 10.8, 14 step 10;
* boot-sequence.md "Personalities and the BIOS"). The design is Claude's.
*
* Runs from the BIOS overlay, which is on after a hard reset: logical
* >E000->F7FF and >FC00->FFFF (the LOAD vector at >FFFC brings us here),
* with mapping off and the 990/10A personality. RAM >0100->0FFF is ours.
*
*   1. 9902 console at >1700 up; banner; core ID; the personality codes
*      this build accepts (probed through the metaregister field).
*   2. Settings from the configuration flash: two copies, at >3FE000 and
*      >3FF000 (one 4 KB sector each), each a 44-byte record with a
*      CRC-16; the good copy with the higher sequence number is used. No
*      good copy: built-in defaults.
*   3. A key within the boot delay (line clock ticks, 120 a second) enters
*      setup. Setup edits up to 4 boot entries (personality, device, an
*      optional device map) and the delay, and saves them to the copy not
*      in use. Every answer in setup, a command key included, ends with a
*      return (decision 93); the console output fits 80 columns.
*   4. Boot: the first entry with a device whose personality this build
*      accepts. Its code is written to the metaregister field (pending, with
*      its default map), its 99115A setup value to >7F40, its map to the
*      setup register if it has one, the overlay is set off (pending), then
*      LREX: the restart applies them all and the LOAD vector of the
*      resident boot ROM (boot10a) boots the disk, as on a 990.
*   5. A 99115A entry (code 4, decision 74) has no >F800 window after the
*      restart, so the LOAD vector at >FFFC is RAM. Before the hand-over
*      the BIOS loads the entry's device: 1 a boot image from the SD card
*      (sector 0 on), 2 a boot image from the configuration flash at
*      >3C0000, 3 the resident boot ROM copied to RAM >FC00 (its own
*      vector). A boot image starts with a 5-word header (spec 6.9):
*      >9915, load address, length in words (header included), WP, PC;
*      it is loaded whole at the load address, and WP and PC go to >FFFC.
*      Magic >9916 (decision 78) adds header words 5 and 6, a Macrostore
*      address and a length in words; that many words follow the image's
*      length, are loaded after it, and go through the load port at >7F00
*      and >7F20 to Macrostore before the hand-over.
*      It may not touch >0100->0FFF (ours) or >E000->F7FF (the overlay).
*      Writes at >F800 and up, and the boot ROM's copy at physical
*      >1FF000, go through map file 2 (LDS, LDD) with mapping on and map
*      file 0 the identity.
*
* Settings record (words):
*   0  >B105 magic     1  version 1       2  sequence number
*   3  boot delay, seconds (0-9; 5 by default, decision 93)
*   4-11  4 entries of 2 words: personality code (left byte), device (right
*         byte: 0 none, 1 SD card, 2 flash image and 3 boot ROM for code 4
*         only); map: >8000 + the 13-bit setup register
*         value, or 0 for the personality's default map
*   12-13 bytes 24-27: each entry's 99115A setup value for CRU >7F40
*         (decision 73: bit 0 MID mode, bits 1-2 mapper; decisions 83, 85:
*         bits 4-7 the mapper 1 options PROT, IDS, LDI, MSV, bit 3 the
*         restartable faults, which go to >7F40 bit 8; 0 = defaults),
*         applied under personality 4 only; records saved before these
*         bytes existed hold 0 there
*   14-20 0    21  CRC-16/CCITT (>1021, initial >FFFF) of bytes 0-41
*
* Registers: R10 the stack pointer (BL routines that call others push R11),
* R12 CRU base, R13-R15 context. Routines may change R0-R9 unless noted.
*
	COPY	../sw/core/regs.inc
*
WPMAIN	EQU	>0100
WPCLK	EQU	>0120
TICKS	EQU	>0140		line clock ticks
PMASK	EQU	>0142		personality codes accepted (bit n, LSB = code 0)
CURSLT	EQU	>0144		copy in use: 0 none, 1 A, 2 B
BTEND	EQU	>0146		BOOT: the entry number after the last to try
SET	EQU	>0200		the settings record, 44 bytes
RDBUF	EQU	>0240		a record read back, 44 bytes
LBUF	EQU	>0280		a console line, up to 8 bytes
STACK	EQU	>0400		grows down
*
TTY	EQU	>1700		9902
FLASH	EQU	>7F80		spiflash
BOOTC	EQU	>7F60		boot control: bit 0 overlay
SETUPR	EQU	>7FA0		setup register
S99R	EQU	>7F40		99115A setup fields
METAF	EQU	>7FFA		metaregister field, 3 bits
MAPC	EQU	>1FA0		map control: bit 3 mapping on
DSK	EQU	>F800		disk controller (TPCS window, this personality)
HDR	EQU	>0F00		a boot image's header, 5 or 7 words
IMAGIC	EQU	>9915		boot image magic
IMAGM	EQU	>9916		the same with a Macrostore section (decision 78)
MSADR	EQU	>7F00		Macrostore load port: address
MSDAT	EQU	>7F20		Macrostore load port: data
FIMG	EQU	>003C		flash image: address bits 23-16 (>3C0000)
COREID	EQU	>7FC0
*
MAGIC	EQU	>B105
RECLEN	EQU	44
TPS	EQU	120		ticks a second
*
	AORG	>E000
*
* ---------------------------------------------------------------- start
START	LIMI	0
	LI	R10,STACK
	LI	R0,WPCLK		level 5: the line clock
	MOV	R0,@>0014
	LI	R0,CLKH
	MOV	R0,@>0016
	BL	@TTYINI
	BL	@PROBE
	BL	@BANNER
	BL	@LOAD
	BL	@SHOW
* the boot delay
	MOV	@SET+6,R5
	JEQ	BOOTGO
	LI	R1,MWAIT
	BL	@PUTS
	CLR	@TICKS
	CKON
	LIMI	5
WT1	BL	@KEYQ
	JEQ	WT3			a key
	C	@TICKS,@KTPS
	JL	WT1
	CLR	@TICKS
	LI	R0,>2E00		'.'
	BL	@PUTC
	DEC	R5
	JNE	WT1
	LIMI	0
	CKOF
	BL	@CRLF
BOOTGO	CLR	R0			all the entries
	BL	@BOOT			returns only if nothing boots
	JMP	SETUP
WT3	LIMI	0
	CKOF
	BL	@GETC			the key itself
	MOV	R0,R8
	BL	@CRLF
	CI	R8,>0D00		a bare return: the whole page again
	JEQ	SPAGE
*
* ---------------------------------------------------------------- setup
SETUP	LI	R10,STACK
	LI	R1,MSETUP
	BL	@PUTS
	BL	@SHOW
SPROMT	LI	R1,MCMD
	BL	@GETCMD			a key and a return
	MOV	R0,R0			a bare return: the banner page and the
	JNE	SC0			list again, for a terminal opened late
SPAGE	LI	R10,STACK
	BL	@BANNER
	LI	R1,MSETUP
	BL	@PUTS
	BL	@SHOW
	JMP	SPROMT
SC0	CI	R0,>3100		'1'-'4'
	JL	SC1
	CI	R0,>3400
	JH	SC1
	B	@EDIT
SC1	CI	R0,>4400		'D'
	JNE	SC2
	LI	R1,MDLY
	LI	R2,9
	BL	@GETDIG
	JNE	SPROMT			nothing entered
	MOV	R0,@SET+6
	JMP	SPROMT
SC2	CI	R0,>5300		'S'
	JNE	SC3
	BL	@SAVE
	JMP	SPROMT
SC3	CI	R0,>4C00		'L'
	JNE	SC4
	BL	@LOAD
	BL	@SHOW
	JMP	SPROMT
SC4	CI	R0,>5200		'R'
	JNE	SC5
	BL	@DEFLT
	LI	R1,MDEF
	BL	@PUTS
	BL	@SHOW
	JMP	SPROMT
SC5	CI	R0,>4200		'B'
	JNE	SC6
	LI	R1,MBWHI		which entry (decision 95)
	LI	R2,4
	BL	@GETDIG
	JEQ	SC5A
	CLR	R0			a bare return: the first that boots
SC5A	BL	@BOOT
	JMP	SPROMT
SC6	CI	R0,>5000		'P'
	JNE	SC7
	BL	@SHOW
	JMP	SPROMT
SC7	LI	R1,MHELP
	BL	@PUTS
	JMP	SPROMT
*
* EDIT: edit entry R0 ('1'-'4' in the left byte)
EDIT	SRL	R0,8
	AI	R0,->31
	SLA	R0,2
	AI	R0,SET+8
	MOV	R0,R9			R9 = the entry
	LI	R1,MEPERS
	LI	R2,7
	BL	@GETDIG
	JNE	ED1
	SWPB	R0
	MOVB	R0,*R9
ED1	LI	R1,MEDEV
	LI	R2,3
	BL	@GETDIG
	JNE	ED2
	SWPB	R0
	MOVB	R0,@1(R9)
ED2	BL	@EDMAP			the device map: a numbered list
ED4	CB	*R9,@KC4		a 99115A entry: MID mode and mapper
	JNE	ED6
	MOV	R9,R7			R7 = its setup byte, SET+24+entry
	AI	R7,-SET-8
	SRL	R7,2
	AI	R7,SET+24
	LI	R1,MEMID
	LI	R2,1
	BL	@GETDIG
	JNE	ED5
	MOVB	*R7,R3
	SRL	R3,8
	ANDI	R3,>00FE		keep the mapper and the options
	SOC	R0,R3
	SWPB	R3
	MOVB	R3,*R7
ED5	LI	R1,MMAPH		the mapper: a numbered list
	BL	@PUTS
	MOVB	*R7,R0
	SRL	R0,9
	ANDI	R0,3
	BL	@PDIG
	LI	R1,MMAPL
	LI	R2,2
	BL	@GETDIG
	JNE	ED5A
	SLA	R0,1
	MOVB	*R7,R3
	SRL	R3,8
	ANDI	R3,>00F9		keep the MID mode and the options
	SOC	R0,R3
	SWPB	R3
	MOVB	R3,*R7
ED5A	LI	R1,MOPTH		the options (decisions 83, 85): numbered
	BL	@PUTS
	MOVB	*R7,R0
	SRL	R0,8
	BL	@POPTS
	LI	R1,MOPTL
	BL	@PUTS
ED5B	LI	R1,MEOPT		numerals for the options on, 0 none
	LI	R3,5
	BL	@GETLN
	JEQ	ED6			a bare return keeps them
	CLR	R5			R5 = the options, as in the setup byte
	LI	R2,LBUF
ED5C	CLR	R0
	MOVB	*R2+,R0
	SRL	R0,8
	AI	R0,->30
	JLT	ED5E
	JEQ	ED5D			0: none (with nothing else)
	CI	R0,5
	JH	ED5E
	MOV	R0,R6			(R0 can't index)
	DEC	R6
	SLA	R6,1
	SOC	@ONUM(R6),R5
	DEC	R4
	JNE	ED5C
	JMP	ED5F
ED5D	CI	R4,1			alone
	JNE	ED5E
	MOV	R5,R5
	JNE	ED5E
	CLR	R5
	JMP	ED5F
ED5E	LI	R1,MHELP
	BL	@PUTS
	JMP	ED5B
ED5F	MOVB	*R7,R3
	SRL	R3,8
	ANDI	R3,>0007		keep the MID mode and the mapper
	SOC	R5,R3
	SWPB	R3
	MOVB	R3,*R7
ED6	BL	@SHOW
	B	@SPROMT
*
* ---------------------------------------------------------------- boot
* BOOT: try the entries in order; returns if none can be booted
* (R0: the entry, 1-4, or 0 for all of them in order)
BOOT	DECT	R10
	MOV	R11,*R10
	LI	R9,SET+8
	LI	R8,1			entry number
	LI	R1,5
	MOV	R0,R0
	JEQ	BT0
	MOV	R0,R8			one entry
	MOV	R0,R1
	INC	R1
	DEC	R0
	SLA	R0,2
	A	R0,R9
BT0	MOV	R1,@BTEND
BT1	MOVB	@1(R9),R0		device
	JEQ	BTNXT
	LI	R1,MBOOT
	BL	@PUTS
	MOV	R8,R0
	BL	@PDIG
	LI	R1,MCOLON
	BL	@PUTS
	MOVB	*R9,R0
	SRL	R0,8
	MOV	R0,R7			R7 = code
	BL	@PNAME
	MOV	@PMASK,R0		accepted?
	MOV	R7,R1
	JEQ	BT2
BT1A	SRL	R0,1
	DEC	R1
	JNE	BT1A
BT2	SRL	R0,1
	JOC	BT3
	LI	R1,MNOTIN
	BL	@PUTS
	JMP	BTNXT
BT3	CB	*R9,@KC4		99115A: devices 1-3, loaded here
	JNE	BT3A
	MOVB	@1(R9),R6
	SRL	R6,8
	CI	R6,3
	JH	BT3N
	MOV	R6,R1
	DEC	R1
	SLA	R1,1
	MOV	@MSRC(R1),R1
	BL	@PUTS
	BL	@LOAD4			R6 = device; R0 = 0 if loaded
	MOV	R0,R0
	JNE	BTNXT
	JMP	BT4A
BT3A	CB	@1(R9),@KSD		SD card
	JEQ	BT4
BT3N	LI	R1,MNODEV
	BL	@PUTS
	JMP	BTNXT
BT4	LI	R1,MSD
	BL	@PUTS
BT4A	EQU	$
* hand over: personality, map, overlay off (all pending), then LREX
	MOV	R7,R0
	SWPB	R0
	LI	R12,METAF
	LDCR	R0,3
	MOVB	@SET+23(R8),R0		99115A setup value (R8 = entry number)
	SRL	R0,8
	MOV	R0,R1			stored bit 3: >7F40 bit 8
	ANDI	R1,>0008
	SLA	R1,5
	ANDI	R0,>00F7		bits 0-2 and 4-7; bit 3, the lock, as 0
	SOC	R1,R0
	LI	R12,S99R
	LDCR	R0,9			the options act at once (decisions 83, 85)
	MOV	@2(R9),R0
	JEQ	BT5
	LI	R12,SETUPR
	LDCR	R0,13
BT5	LI	R12,BOOTC
	SBZ	0
	LI	R12,TTY			let the last character go
BT6	TB	23			XSRE
	JNE	BT6
	LREX
BTNXT	AI	R9,4
	INC	R8
	C	R8,@BTEND
	JL	BT1
	LI	R1,MNONE
	BL	@PUTS
	MOV	*R10+,R11
	RT
*
* LOAD4: load a 99115A entry's device into RAM (R6: 1 SD card, 2 flash,
* 3 boot ROM); R0 = 0 if loaded, else a reason was printed. Keeps R7-R9.
LOAD4	AI	R10,-8
	MOV	R11,@6(R10)
	MOV	R7,@4(R10)
	MOV	R8,@2(R10)
	MOV	R9,*R10
	LI	R0,MFID			map file 0: the identity
	LMF	R0,0
	CI	R6,3
	JEQ	LROM
	CI	R6,1			the header
	JNE	LH1
	LI	R0,14
	LI	R1,HDR
	BL	@DSKRD
	JNE	LDERR
	JMP	LH2
LH1	LI	R1,FIMG
	CLR	R2
	LI	R3,HDR
	LI	R4,14
	BL	@FREAD
LH2	BL	@HCHK			the magic; R4 = length in words, all of it
	MOV	R0,R0
	JNE	LBAD
	MOV	@HDR+2,R3		R3 = load address
	MOV	R3,R0
	ANDI	R0,1
	JNE	LBAD
	MOV	R4,R5			R5 = the last byte
	A	R5,R5
	JOC	LBAD
	DEC	R5
	A	R3,R5
	JOC	LBAD
	CI	R3,>1000		not >0100->0FFF
	JHE	LH3
	CI	R5,>0100
	JHE	LBAD
LH3	CI	R3,>F800		not >E000->F7FF
	JHE	LH4
	CI	R5,>E000
	JHE	LBAD
LH4	CI	R6,1
	JNE	LFL
	MOV	R4,R0			SD card: one DMA read from sector 0
	A	R0,R0
	MOV	R3,R1
	BL	@DSKRD
	JNE	LDERR
	JMP	LVEC
LFL	LI	R12,MAPC		flash: word by word through LDD
	SBO	3
	LI	R0,>0300
	LI	R1,FIMG
	CLR	R2
	BL	@FCMDA
LF1	BL	@FXFER
	MOV	R0,R6
	ANDI	R6,>FF00
	BL	@FXFER
	SRL	R0,8
	SOC	R0,R6
	LDD	@MFID
	MOV	R6,*R3+
	DEC	R4
	JNE	LF1
	SBZ	8
LVEC	BL	@MSLD			a Macrostore section
	LI	R12,MAPC		the image's WP and PC to >FFFC
	SBO	3
	LDD	@MFID
	MOV	@HDR+6,@>FFFC
	LDD	@MFID
	MOV	@HDR+8,@>FFFE
	JMP	LOK
LROM	LI	R12,MAPC		boot ROM: >1FF000 to >00FC00
	SBO	3
	LI	R1,>FC00
	LI	R2,512
LR1	LDS	@MFRC
	MOV	*R1,R5
	LDD	@MFID
	MOV	R5,*R1+
	DEC	R2
	JNE	LR1
LOK	LI	R12,MAPC
	SBZ	3
	CLR	R0
	JMP	LRET
LDERR	LI	R1,MDERR
	JMP	LFAIL
LBAD	LI	R1,MBADI
LFAIL	BL	@PUTS
	SETO	R0
LRET	MOV	*R10+,R9
	MOV	*R10+,R8
	MOV	*R10+,R7
	MOV	*R10+,R11
	RT
*
* HCHK: the header's magic. >9915: at least 5 words, no Macrostore section;
* >9916 (decision 78): at least 7 words, an even Macrostore address, the
* section's words counted in. R4 = the words to load; R0 = 0 if good.
HCHK	MOV	@HDR+4,R4
	C	@HDR,@KIMAG
	JNE	HC1
	CLR	@HDR+12			no Macrostore section
	CI	R4,5
	JL	HCBAD
	JMP	HCOK
HC1	C	@HDR,@KIMAGM
	JNE	HCBAD
	CI	R4,7
	JL	HCBAD
	MOV	@HDR+10,R0
	ANDI	R0,1
	JNE	HCBAD
	A	@HDR+12,R4
	JOC	HCBAD
HCOK	CLR	R0
	RT
HCBAD	SETO	R0
	RT
*
* MSLD: a Macrostore section (header word 6 words, to Macrostore address
* word 5, from RAM after the image's own words) through the load port;
* the source is read through map file 2 (the identity) with mapping on,
* for an image at >F800 and up. Uses R0, R1, R4, R12.
MSLD	MOV	@HDR+12,R4
	JEQ	MSL2
	LI	R12,MSADR
	MOV	@HDR+10,R0
	LDCR	R0,0
	MOV	@HDR+4,R1
	A	R1,R1
	A	@HDR+2,R1
	LI	R12,MAPC
	SBO	3
	LI	R12,MSDAT
MSL1	LDS	@MFID
	LDCR	*R1+,0
	DEC	R4
	JNE	MSL1
MSL2	RT
*
* DSKRD: read R0 bytes from sector 0 (cylinder 0, head 0) of unit 0 to
* physical R1 (the low 64K); EQ if no error. Uses R7, R8.
DSKRD	LI	R7,DSK
DR1	MOV	@14(R7),R8		wait for idle
	JLT	DR2
	JMP	DR1
DR2	CLR	*R7+			W0
	LI	R8,>0200		W1: read data, head 0
	MOV	R8,*R7+
	CLR	*R7+			W2: sector 0
	CLR	*R7+			W3: cylinder 0
	MOV	R0,*R7+			W4: byte count
	MOV	R1,*R7+			W5: buffer
	LI	R8,>0800		W6: unit 0
	MOV	R8,*R7+
	CLR	*R7			W7: start
DR3	MOV	*R7,R8
	JLT	DR4
	JMP	DR3
DR4	ANDI	R8,>2000		error
	RT
*
* ---------------------------------------------------------------- settings
* DEFLT: built-in defaults into SET
DEFLT	LI	R0,SET
	LI	R1,RECLEN/2
DF1	CLR	*R0+
	DEC	R1
	JNE	DF1
	LI	R0,MAGIC
	MOV	R0,@SET
	LI	R0,1
	MOV	R0,@SET+2
	LI	R0,5			5 seconds (decision 93)
	MOV	R0,@SET+6
	LI	R0,>0001		entry 1: 990/10A, SD card
	MOV	R0,@SET+8
	RT
*
* LOAD: read both copies, keep the better in SET; CURSLT; prints which
LOAD	DECT	R10
	MOV	R11,*R10
	CLR	@CURSLT
	BL	@DEFLT
	LI	R1,>003F		copy A
	LI	R2,>E000
	BL	@RDREC
	JNE	LD1
	BL	@TAKE
	LI	R0,1
	MOV	R0,@CURSLT
LD1	LI	R1,>003F		copy B
	LI	R2,>F000
	BL	@RDREC
	JNE	LD2
	MOV	@CURSLT,R0		B wins if A is bad or older
	JEQ	LD1A
	C	@RDBUF+4,@SET+4
	JLE	LD2
LD1A	BL	@TAKE
	LI	R0,2
	MOV	R0,@CURSLT
LD2	LI	R1,MSETS
	BL	@PUTS
	MOV	@CURSLT,R0
	JNE	LD3
	LI	R1,MDEFS
	BL	@PUTS
	JMP	LD4
LD3	AI	R0,>40			'A' or 'B'
	SWPB	R0
	BL	@PUTC
	LI	R1,MSEQ
	BL	@PUTS
	MOV	@SET+4,R0
	BL	@PHEX
LD4	BL	@CRLF
	MOV	*R10+,R11
	RT
*
* TAKE: RDBUF to SET
TAKE	LI	R0,RDBUF
	LI	R1,SET
	LI	R2,RECLEN/2
TK1	MOV	*R0+,*R1+
	DEC	R2
	JNE	TK1
	RT
*
* RDREC: read the record at flash R1:R2 into RDBUF; EQ if it is good
RDREC	DECT	R10
	MOV	R11,*R10
	LI	R3,RDBUF
	LI	R4,RECLEN
	BL	@FREAD
	C	@RDBUF,@KMAGIC
	JNE	RR1
	C	@RDBUF+2,@KONE
	JNE	RR1
	LI	R3,RDBUF
	BL	@CRC
	MOV	*R10+,R11		before the compare: MOV sets the status
	C	R1,@RDBUF+42
	RT
RR1	MOV	*R10+,R11
	C	@KONE,@KZERO		NE
	RT
*
* SAVE: write SET to the copy not in use, with the next sequence number,
* and read it back
SAVE	DECT	R10
	MOV	R11,*R10
	INC	@SET+4
	LI	R3,SET
	BL	@CRC
	MOV	R1,@SET+42
	LI	R1,>003F
	LI	R2,>E000		A, unless A is in use
	LI	R8,1			R8 = the copy written
	C	@CURSLT,R8
	JNE	SV1
	LI	R2,>F000
	INC	R8
SV1	MOV	R1,R6
	MOV	R2,R7
	BL	@FERASE
	MOV	R6,R1
	MOV	R7,R2
	LI	R3,SET
	LI	R4,RECLEN
	BL	@FPROG
	MOV	R6,R1
	MOV	R7,R2
	BL	@RDREC
	JNE	SV2
	LI	R3,RDBUF		the same as SET?
	LI	R4,SET
	LI	R0,RECLEN/2
SV1A	C	*R3+,*R4+
	JNE	SV2
	DEC	R0
	JNE	SV1A
	MOV	R8,@CURSLT
	LI	R1,MSAVED
	BL	@PUTS
	MOV	@CURSLT,R0
	AI	R0,>40
	SWPB	R0
	BL	@PUTC
	BL	@CRLF
	MOV	*R10+,R11
	RT
SV2	LI	R1,MSVERR
	BL	@PUTS
	MOV	*R10+,R11
	RT
*
* CRC: CRC-16/CCITT of the RECLEN-2 bytes at R3 -> R1
CRC	SETO	R1
	LI	R4,>1021
	LI	R5,RECLEN-2
CR1	CLR	R2
	MOVB	*R3+,R2
	XOR	R2,R1
	LI	R6,8
CR2	SLA	R1,1
	JNC	CR3
	XOR	R4,R1
CR3	DEC	R6
	JNE	CR2
	DEC	R5
	JNE	CR1
	RT
*
* SHOW: the delay and the entries
SHOW	DECT	R10
	MOV	R11,*R10
	LI	R1,MDLY2
	BL	@PUTS
	MOV	@SET+6,R0
	BL	@PDIG
	LI	R1,MSECS
	BL	@PUTS
	LI	R9,SET+8
	LI	R8,1
SH1	LI	R0,>2000
	BL	@PUTC
	MOV	R8,R0
	BL	@PDIG
	LI	R1,MCOLON
	BL	@PUTS
	MOVB	@1(R9),R0
	JNE	SH2
	LI	R1,MNONE2
	BL	@PUTS
	JMP	SH4
SH2	MOVB	*R9,R0
	SRL	R0,8
	BL	@PNAME
	LI	R1,MFROM
	BL	@PUTS
	MOVB	@1(R9),R1
	SRL	R1,8
	CI	R1,3
	JH	SH2A
	DEC	R1
	SLA	R1,1
	MOV	@MDEVN(R1),R1
	JMP	SH2B
SH2A	LI	R1,MDEVQ
SH2B	BL	@PUTS
	MOV	@2(R9),R0
	JEQ	SH3
	LI	R1,MMAP
	BL	@PUTS
	MOV	@2(R9),R0
	ANDI	R0,>1FFF
	BL	@PHEX
SH3	CB	*R9,@KC4		99115A: the setup value, if not 0
	JNE	SH4
	MOVB	@SET+23(R8),R7
	SRL	R7,8
	JEQ	SH4
	LI	R1,MSMID
	BL	@PUTS
	MOV	R7,R0
	ANDI	R0,1
	BL	@PDIG
	LI	R1,MSMAP
	BL	@PUTS
	MOV	R7,R0
	SRL	R0,1
	ANDI	R0,3
	BL	@PDIG
	MOV	R7,R0			the options, if any, as numerals
	ANDI	R0,>00F8
	JEQ	SH4
	LI	R1,MSOPT
	BL	@PUTS
	MOV	R7,R0
	BL	@POPTS
SH4	BL	@CRLF
	AI	R9,4
	INC	R8
	CI	R8,5
	JL	SH1
	MOV	*R10+,R11
	RT
*
* EDMAP: the device map of entry R9 (setup register >7FA0, value bits 0-12)
* as a numbered list of its fields, with their values now; a field number
* asks for its value (decision 95). A change stores >8000 + the value.
* Keeps R8, R9.
EDMAP	DECT	R10
	MOV	R11,*R10
EM1	LI	R1,MMH
	BL	@PUTS
	LI	R1,MMDEF
	MOV	@2(R9),R0
	JEQ	EM2
	LI	R1,MMSET
EM2	BL	@PUTS
	BL	@CRLF
	BL	@MAPV			R6 = the map
	LI	R1,MM1
	BL	@PUTS
	LI	R1,MM9902
	MOV	R6,R0
	ANDI	R0,>1000
	JEQ	EM3
	LI	R1,MMEIA
EM3	BL	@PUTS
	LI	R1,MM2			console level, value bits 4-7
	MOV	R6,R0
	SRL	R0,4
	BL	@PLVL
	LI	R1,MM3			disk level, bits 8-11
	MOV	R6,R0
	SRL	R0,8
	BL	@PLVL
	LI	R1,MM4			line clock level, bits 0-3
	MOV	R6,R0
	BL	@PLVL
	LI	R1,MM5
	BL	@PUTS
EM4	LI	R1,MMCHG
	LI	R2,5
	BL	@GETDIG
	JNE	EMX			a bare return: done
	MOV	R0,R0
	JEQ	EM4
	CI	R0,5
	JNE	EM5
	CLR	@2(R9)			the default
	JMP	EM1
EM5	BL	@MAPV
	CI	R0,1
	JNE	EM6
	LI	R1,MMCON
	LI	R2,1
	BL	@GETDIG
	JNE	EM1
	ANDI	R6,>EFFF
	SLA	R0,12
	SOC	R0,R6
	JMP	EM9
EM6	MOV	R0,R7			R7 = the field's shift: 4, 8 or 0
	SLA	R7,2
	AI	R7,-4
	CI	R7,12
	JNE	EM7
	CLR	R7
EM7	LI	R1,MMLVL
	LI	R2,15
	BL	@GETDEC
	JNE	EM1
	BL	@MAPV			(GETDEC changes R6)
	LI	R1,>000F		clear the field: >000F shifted
	MOV	R7,R7
	JEQ	EM8
	MOV	R7,R2
EM7A	SLA	R1,1
	SLA	R0,1
	DEC	R2
	JNE	EM7A
EM8	SZC	R1,R6
	SOC	R0,R6
EM9	ANDI	R6,>1FFF
	ORI	R6,>8000
	MOV	R6,@2(R9)
	JMP	EM1
EMX	MOV	*R10+,R11
	RT
*
* MAPV: R6 = the device map of entry R9: its own, or its personality's
* default (codes 1 and 2 >1D65, the others >0D85; spec 10.4)
MAPV	MOV	@2(R9),R6
	JEQ	MV1
	ANDI	R6,>1FFF
	RT
MV1	LI	R6,>0D85
	CB	*R9,@KC1
	JEQ	MV2
	CB	*R9,@KC2
	JNE	MV3
MV2	LI	R6,>1D65
MV3	RT
*
* PLVL: print the text at R1, the level in R0's low 4 bits (0 'off'), CRLF.
* Keeps R6-R9.
PLVL	DECT	R10
	MOV	R11,*R10
	ANDI	R0,>000F
	MOV	R0,R5
	BL	@PUTS
	MOV	R5,R0
	JNE	PL4
	LI	R1,MOFF
	BL	@PUTS
	JMP	PL6
PL4	CI	R0,10
	JL	PL5
	LI	R0,1
	BL	@PDIG
	MOV	R5,R0
	AI	R0,-10
PL5	BL	@PDIG
PL6	BL	@CRLF
	MOV	*R10+,R11
	RT
*
* POPTS: print the options set in the setup value R0 (right byte) as
* numerals 1-5 (ONUM), each after a space; ' none' if there are none.
* Keeps R7-R9.
POPTS	DECT	R10
	MOV	R11,*R10
	MOV	R0,R5
	ANDI	R5,>00F8
	JNE	PO1
	LI	R1,MNONE3
	BL	@PUTS
	JMP	PO3
PO1	CLR	R6			option - 1
PO2	MOV	R6,R2
	SLA	R2,1
	MOV	@ONUM(R2),R2
	CZC	R2,R5
	JEQ	PO2A			not set
	LI	R0,>2000
	BL	@PUTC
	MOV	R6,R0
	INC	R0
	BL	@PDIG
PO2A	INC	R6
	CI	R6,5
	JL	PO2
PO3	MOV	*R10+,R11
	RT
*
* ---------------------------------------------------------------- personalities
* PROBE: try each code in the metaregister field; PMASK = those accepted.
* Leaves code 0 pending, as after a hard reset.
PROBE	CLR	R2			mask
	LI	R3,7			code
PR1	MOV	R3,R0
	SWPB	R0
	LI	R12,METAF
	LDCR	R0,3
	LI	R12,SETUPR+26		pending code, setup bits 13-15
	STCR	R0,3
	SRL	R0,8
	SLA	R2,1
	C	R0,R3
	JNE	PR2
	INC	R2
PR2	DEC	R3
	JOC	PR1			down to 0 (DEC 0 clears C)
	MOV	R2,@PMASK
	CLR	R0
	LI	R12,METAF
	LDCR	R0,3
	RT
*
* PLPERS: print the names of the accepted codes
PLPERS	DECT	R10
	MOV	R11,*R10
	CLR	R7
PL1	MOV	@PMASK,R0
	MOV	R7,R1
	JEQ	PL2
PL1A	SRL	R0,1
	DEC	R1
	JNE	PL1A
PL2	SRL	R0,1
	JNC	PL3
	LI	R0,>2000
	BL	@PUTC
	MOV	R7,R0
	BL	@PNAME
PL3	INC	R7
	CI	R7,8
	JL	PL1
	MOV	*R10+,R11
	RT
*
* PNAME: print the name of personality code R0 (keeps R7-R9)
PNAME	SLA	R0,3			8 bytes a name
	AI	R0,PNAMES
	MOV	R0,R1
	LI	R2,8
	DECT	R10
	MOV	R11,*R10
PN1	MOVB	*R1+,R0
	JEQ	PN2
	BL	@PUTC
	DEC	R2
	JNE	PN1
PN2	MOV	*R10+,R11
	RT
*
* ---------------------------------------------------------------- flash
* All with R12 = FLASH. Address in R1 (bits 23-16, right byte) : R2.
* FXFER: send the left byte of R0; the byte received in the left byte of R0
FXFER	LI	R12,FLASH
	LDCR	R0,8
FX1	TB	9
	JEQ	FX1
	STCR	R0,8
	RT
*
* FCMDA: chip select, command (left byte of R0), 3 address bytes
FCMDA	DECT	R10
	MOV	R11,*R10
	LI	R12,FLASH
	SBO	8
	BL	@FXFER
	MOV	R1,R0
	SWPB	R0
	BL	@FXFER
	MOV	R2,R0
	BL	@FXFER
	MOV	R2,R0
	SWPB	R0
	BL	@FXFER
	MOV	*R10+,R11
	RT
*
* FREAD: R4 bytes from flash R1:R2 to R3
FREAD	DECT	R10
	MOV	R11,*R10
	LI	R0,>0300
	BL	@FCMDA
FR1	BL	@FXFER
	MOVB	R0,*R3+
	DEC	R4
	JNE	FR1
	SBZ	8
	MOV	*R10+,R11
	RT
*
* FWREN: write enable
FWREN	DECT	R10
	MOV	R11,*R10
	LI	R12,FLASH
	SBO	8
	LI	R0,>0600
	BL	@FXFER
	SBZ	8
	MOV	*R10+,R11
	RT
*
* FWAIT: wait while the flash is busy (WIP, the status byte's last bit)
FWAIT	DECT	R10
	MOV	R11,*R10
FW1	LI	R12,FLASH
	SBO	8
	LI	R0,>0500
	BL	@FXFER
	BL	@FXFER
	SBZ	8
	ANDI	R0,>0100		WIP: bit 7 (the byte is in the left half)
	JNE	FW1
	MOV	*R10+,R11
	RT
*
* FERASE: erase the 4 KB sector at R1:R2
FERASE	DECT	R10
	MOV	R11,*R10
	BL	@FWREN
	LI	R0,>2000
	BL	@FCMDA
	SBZ	8
	BL	@FWAIT
	MOV	*R10+,R11
	RT
*
* FPROG: program R4 bytes (one page at most) from R3 at R1:R2
FPROG	DECT	R10
	MOV	R11,*R10
	BL	@FWREN
	LI	R0,>0200
	BL	@FCMDA
FP1	MOVB	*R3+,R0
	BL	@FXFER
	DEC	R4
	JNE	FP1
	SBZ	8
	BL	@FWAIT
	MOV	*R10+,R11
	RT
*
* ---------------------------------------------------------------- console
* TTYINI: 9902 reset, 8 bits, 1 stop, no parity; RTS; 10A latch DTR
TTYINI	LI	R12,TTY
	SBO	31
	LI	R0,>8300
	LDCR	R0,8
	SBZ	13
	LI	R0,>002B
	LDCR	R0,0
	SBO	16
	SBO	32
	RT
*
* PUTC: send the left byte of R0 (keeps R0-R9)
PUTC	LI	R12,TTY
PC1	TB	22			XBRE
	JNE	PC1
	LDCR	R0,8
	RT
*
* KEYQ: EQ if a character is waiting
KEYQ	LI	R12,TTY
	TB	21			RBRL
	RT
*
* GETC: wait for a character -> left byte of R0
GETC	LI	R12,TTY
GC1	TB	21
	JNE	GC1
	CLR	R0
	STCR	R0,8
	SBZ	18			clears RBRL
	ANDI	R0,>7F00
	RT
*
* UPPER: R0 left byte to upper case
UPPER	CI	R0,>6100
	JL	UP1
	CI	R0,>7A00
	JH	UP1
	AI	R0,->2000
UP1	RT
*
* PUTS: print the zero-terminated string at R1
PUTS	DECT	R10
	MOV	R11,*R10
PS1	MOVB	*R1+,R0
	JEQ	PS2
	BL	@PUTC
	JMP	PS1
PS2	MOV	*R10+,R11
	RT
*
* CRLF: new line (changes R0, R1)
CRLF	LI	R1,MCRLF
	B	@PUTS
*
* PHEX: print R0 as 4 hex digits
PHEX	DECT	R10
	MOV	R11,*R10
	MOV	R0,R2
	LI	R3,4
PH1	MOV	R2,R1
	SRL	R1,12
	MOVB	@HEXD(R1),R0		(R0 can't index)
	BL	@PUTC
	SLA	R2,4
	DEC	R3
	JNE	PH1
	MOV	*R10+,R11
	RT
*
* PHEX2: print the low byte of R0 as 2 hex digits
PHEX2	DECT	R10
	MOV	R11,*R10
	MOV	R0,R2
	SLA	R2,8
	LI	R3,2
	JMP	PH1
*
* PDIG: print R0 (0-9) as a digit
PDIG	SWPB	R0
	AI	R0,>3000
	B	@PUTC
*
* GETLN: print the prompt at R1, then read a line of up to R3 printable
* characters into LBUF, echoed; backspace or DEL erases one, return ends
* it (decision 93). R4 = its length, EQ if it is empty. Uses R0-R4.
GETLN	DECT	R10
	MOV	R11,*R10
	BL	@PUTS
	CLR	R4
GL1	BL	@GETC
	CI	R0,>0D00
	JEQ	GL4
	CI	R0,>0800
	JEQ	GL2
	CI	R0,>7F00
	JEQ	GL2
	CI	R0,>2000
	JL	GL1
	C	R4,R3
	JEQ	GL1			full
	MOVB	R0,@LBUF(R4)
	INC	R4
	BL	@PUTC
	JMP	GL1
GL2	MOV	R4,R4			erase
	JEQ	GL1
	DEC	R4
	LI	R1,MBS
	BL	@PUTS
	JMP	GL1
GL4	BL	@CRLF
	MOV	*R10+,R11
	MOV	R4,R4
	RT
*
* GETCMD: the prompt at R1, one key and a return: R0 = the key in the
* left byte, upper case; 0 for a bare return. Uses R0-R4.
GETCMD	DECT	R10
	MOV	R11,*R10
	LI	R3,1
	BL	@GETLN
	CLR	R0
	MOV	R4,R4
	JEQ	GK1
	MOVB	@LBUF,R0
	BL	@UPPER
GK1	MOV	*R10+,R11
	RT
*
* GETDIG: the prompt at R1, a digit from 0 to R2 and a return: EQ and R0 =
* its value; NE for a bare return. Anything else prints '?' and asks
* again. Uses R0-R5.
GETDIG	DECT	R10
	MOV	R11,*R10
	MOV	R1,R5
GD1	MOV	R5,R1
	LI	R3,1
	BL	@GETLN
	JEQ	GD3
	CLR	R0
	MOVB	@LBUF,R0
	SRL	R0,8
	AI	R0,->30
	JLT	GD2
	C	R0,R2
	JH	GD2
	MOV	*R10+,R11
	C	R0,R0			EQ
	RT
GD2	LI	R1,MHELP
	BL	@PUTS
	JMP	GD1
GD3	MOV	*R10+,R11
	C	@KONE,@KZERO		NE
	RT
*
* GETDEC: the prompt at R1, a number from 0 to R2 (one or two digits) and
* a return: EQ and R0 = its value; NE for a bare return. Anything else
* prints '?' and asks again. Uses R0-R6.
GETDEC	DECT	R10
	MOV	R11,*R10
	MOV	R1,R5
GE1	MOV	R5,R1
	LI	R3,2
	BL	@GETLN
	JEQ	GE4
	CLR	R6			value
	LI	R3,LBUF
GE2	CLR	R0
	MOVB	*R3+,R0
	SRL	R0,8
	AI	R0,->30
	JLT	GE3
	CI	R0,9
	JH	GE3
	MOV	R6,R1			R6 x 10 + the digit
	SLA	R6,2
	A	R1,R6
	SLA	R6,1
	A	R0,R6
	DEC	R4
	JNE	GE2
	C	R6,R2
	JH	GE3
	MOV	R6,R0
	MOV	*R10+,R11
	C	R0,R0			EQ
	RT
GE3	LI	R1,MHELP
	BL	@PUTS
	JMP	GE1
GE4	MOV	*R10+,R11
	C	@KONE,@KZERO		NE
	RT
*
* BANNER: the banner, the core ID and the personalities found by PROBE
BANNER	DECT	R10
	MOV	R11,*R10
	LI	R1,MBANR
	BL	@PUTS
	LI	R12,COREID
	STCR	R0,0
	BL	@PHEX
	LI	R1,MPERS
	BL	@PUTS
	BL	@PLPERS
	BL	@CRLF
	MOV	*R10+,R11
	RT
*
* ---------------------------------------------------------------- data
KTPS	DATA	TPS
KMAGIC	DATA	MAGIC
KONE	DATA	1
KZERO	DATA	0
ONUM	DATA	>0010,>0020,>0040,>0080,>0008	options 1-5 in the setup value
KSD	BYTE	1			device: SD card
KC4	BYTE	4			personality: 99115A
KC1	BYTE	1			990/12
KC2	BYTE	2			990/10
	EVEN
KIMAG	DATA	IMAGIC
KIMAGM	DATA	IMAGM
MFID	DATA	0,0,0,0,0,0		map file: the identity
MFRC	DATA	0,>F7A0,0,0,0,0		map file: >FC00 at physical >1FF000
MSRC	DATA	MSD,MFLI,MROMI		boot messages by device
MDEVN	DATA	MSD2,MFL2,MROM2		device names
HEXD	TEXT	'0123456789ABCDEF'
PNAMES	TEXT	'990/10A '
	TEXT	'990/12  '
	TEXT	'990/10  '
	TEXT	'code 3  '
	TEXT	'99115A  '
	TEXT	'code 5  '
	TEXT	'code 6  '
	TEXT	'code 7  '
MCRLF	BYTE	>0D,>0A,0
MBANR	BYTE	>0D,>0A
	TEXT	'TMS99105A BIOS 0.3'
	BYTE	>0D,>0A
	TEXT	'Copyright 2026 Metaforest'
	BYTE	>0D,>0A
	TEXT	'Core ID >'
	BYTE	0
MPERS	BYTE	>0D,>0A
	TEXT	'Personalities:'
	BYTE	0
MSETS	TEXT	'Settings: '
	BYTE	0
MDEFS	TEXT	'none saved, defaults'
	BYTE	0
MSEQ	TEXT	', sequence >'
	BYTE	0
MWAIT	TEXT	'Any key for setup '
	BYTE	0
MSETUP	BYTE	>0D,>0A
	TEXT	'SETUP'
	BYTE	>0D,>0A,0
MCMD	TEXT	'1-4 edit, D delay, S save, L load, R defaults, P show, B boot; CR page: '
	BYTE	0
MHELP	TEXT	'?'
	BYTE	>0D,>0A,0
MDLY	TEXT	'Boot delay, seconds (0-9): '
	BYTE	0
MDEF	TEXT	'Defaults (not saved)'
	BYTE	>0D,>0A,0
MEPERS	TEXT	'Personality (0 10A, 1 /12, 2 /10, 4 99115A; CR keeps): '
	BYTE	0
MEDEV	TEXT	'Device (0 none, 1 SD card, 2 flash image, 3 boot ROM; CR keeps): '
	BYTE	0
MMH	TEXT	'Device map (setup register >7FA0), now '
	BYTE	0
MMDEF	TEXT	'the default'
	BYTE	0
MMSET	TEXT	'set for this entry'
	BYTE	0
MM1	TEXT	' 1 console            '
	BYTE	0
MM9902	TEXT	'9902 at >1700'
	BYTE	>0D,>0A,0
MMEIA	TEXT	'EIA at >0000'
	BYTE	>0D,>0A,0
MM2	TEXT	' 2 console level      '
	BYTE	0
MM3	TEXT	' 3 disk level         '
	BYTE	0
MM4	TEXT	' 4 line clock level   '
	BYTE	0
MM5	TEXT	' 5 back to the default'
	BYTE	>0D,>0A,0
MOFF	TEXT	'off'
	BYTE	0
MMCHG	TEXT	'Change 1-5 (CR: done): '
	BYTE	0
MMCON	TEXT	'Console (0 9902 at >1700, 1 EIA at >0000; CR keeps): '
	BYTE	0
MMLVL	TEXT	'Level (0 off, 1-15; CR keeps): '
	BYTE	0
MBWHI	TEXT	'Boot entry 1-4 (CR: the first that boots): '
	BYTE	0
MEMID	TEXT	'MID (0 trap, 1 Macrostore first; CR keeps): '
	BYTE	0
MMAPH	TEXT	'Mapper'
	BYTE	>0D,>0A
	TEXT	' 0 990/10A'
	BYTE	>0D,>0A
	TEXT	' 1 99000-style (TIM99610)'
	BYTE	>0D,>0A
	TEXT	' 2 none'
	BYTE	>0D,>0A
	TEXT	'Now: '
	BYTE	0
MMAPL	BYTE	>0D,>0A
	TEXT	'Mapper, 0-2 (CR keeps): '
	BYTE	0
MOPTH	TEXT	'Options'
	BYTE	>0D,>0A
	TEXT	' 1 protection          (mapper 1)'
	BYTE	>0D,>0A
	TEXT	' 2 I/D separation      (mapper 1)'
	BYTE	>0D,>0A
	TEXT	' 3 LDS/LDD to I space  (mapper 1)'
	BYTE	>0D,>0A
	TEXT	' 4 mapped supervisor   (mapper 1)'
	BYTE	>0D,>0A
	TEXT	' 5 restartable faults'
	BYTE	>0D,>0A
	TEXT	'Now:'
	BYTE	0
MOPTL	BYTE	>0D,>0A,0
MNONE3	TEXT	' none'
	BYTE	0
MBS	BYTE	>08,>20,>08,0
MSMID	TEXT	', MID '
	BYTE	0
MSMAP	TEXT	', mapper '
	BYTE	0
MEOPT	TEXT	'Options on, as numerals (0 none; CR keeps): '
	BYTE	0
MSOPT	TEXT	', options'
	BYTE	0
MBOOT	TEXT	'Boot '
	BYTE	0
MCOLON	TEXT	': '
	BYTE	0
MNOTIN	TEXT	' - not in this build'
	BYTE	>0D,>0A,0
MNODEV	TEXT	' - unknown device'
	BYTE	>0D,>0A,0
MSD	TEXT	' from the SD card'
	BYTE	>0D,>0A,0
MFLI	TEXT	' from the flash image'
	BYTE	>0D,>0A,0
MROMI	TEXT	' from the boot ROM'
	BYTE	>0D,>0A,0
MBADI	TEXT	'   no boot image'
	BYTE	>0D,>0A,0
MDERR	TEXT	'   disk error'
	BYTE	>0D,>0A,0
MNONE	TEXT	'Nothing to boot'
	BYTE	>0D,>0A,0
MDLY2	TEXT	' delay '
	BYTE	0
MSECS	TEXT	' s'
	BYTE	>0D,>0A,0
MNONE2	TEXT	'-'
	BYTE	0
MFROM	TEXT	' from '
	BYTE	0
MSD2	TEXT	'SD card'
	BYTE	0
MFL2	TEXT	'flash image'
	BYTE	0
MROM2	TEXT	'boot ROM'
	BYTE	0
MDEVQ	TEXT	'device ?'
	BYTE	0
MMAP	TEXT	', map >'
	BYTE	0
MSAVED	TEXT	'Saved to copy '
	BYTE	0
MSVERR	TEXT	'Save failed: the copy read back differs'
	BYTE	>0D,>0A,0
	EVEN
*
* ---------------------------------------------------------------- clock
CLKH	INC	@TICKS
	RTWP
*
* ---------------------------------------------------------------- vector
	AORG	>FFFC
	DATA	WPMAIN,START
	END
