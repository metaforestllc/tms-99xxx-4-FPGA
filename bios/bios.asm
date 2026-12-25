	IDT	'BIOS'
*
* bios.asm - the first BIOS (decision 64 step 2; spec 10.8, 14 step 10;
* boot-sequence.md "Personalities and the BIOS"). The design is Claude's.
*
* Runs from the BIOS overlay, which is on after a hard reset: logical
* >D000->F7FF and >FC00->FFFF (decision 97; the LOAD vector at >FFFC brings us here),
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
*      It may not touch >0100->0FFF (ours) or >D000->F7FF (the overlay).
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
SEQS	EQU	>0148		slots A and B: save numbers, 0 empty (2 words)
DIRTY	EQU	>014C		not 0: the settings changed since loaded or saved
REC	EQU	>014E		SHOW: the record shown
APR	EQU	>0150		ASK: the prompt
AMAX	EQU	>0152		ASK: the largest value
DEFV	EQU	>0154		ASK: the value now, shown in [ ]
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
	AORG	>D000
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
	BL	@CRLF
	BL	@SLTLN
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
* (decision 97: blocks A and B chosen by name; each screen says what its
* choices do. Decision 98: the entries are presets, the slots preset blocks)
SETUP	LI	R10,STACK
	BL	@PAGE
SPROMT	LI	R10,STACK
	LI	R1,MCMD
	BL	@GETCMD			a key and a return
	MOV	R0,R0			a bare return: the banner and the page
	JNE	SC0			again, for a terminal opened late
SPAGE	LI	R10,STACK
	BL	@BANNER
	B	@SETUP
SC0	CI	R0,>3100		'1'-'4'
	JL	SC1
	CI	R0,>3400
	JH	SC1
	B	@EDIT
SC1	CI	R0,>4400		'D'
	JNE	SC2
	LI	R1,MDLYX
	BL	@PUTS
	MOV	@SET+6,@DEFV
	LI	R0,9
	MOV	R0,@AMAX
	LI	R1,MDLY
	BL	@ASK
	JNE	SPROMT
	MOV	R0,@SET+6
	SETO	@DIRTY
	B	@SETUP
SC2	CI	R0,>5300		'S'
	JNE	SC3
	LI	R1,MSVQ
	BL	@GETAB
	MOV	R8,R8
	JEQ	SC2X
	BL	@SAVE
	B	@SPROMT
SC2X	B	@SPROMT
SC3	CI	R0,>4C00		'L'
	JNE	SC4
	LI	R1,MLDQ
	BL	@GETAB
	MOV	R8,R8
	JEQ	SC3X
	MOV	R8,R0
	BL	@SLADR
	BL	@RDREC
	JNE	SCE
	BL	@TAKE
	MOV	R8,@CURSLT
	CLR	@DIRTY
	B	@SETUP
SC3X	B	@SPROMT
SCE	LI	R1,MSLE
	BL	@PUTS
	B	@SPROMT
SC4	CI	R0,>5600		'V'
	JNE	SC5
	LI	R1,MVWQ
	BL	@GETAB
	MOV	R8,R8
	JEQ	SPROMT
	MOV	R8,R0
	BL	@SLADR
	BL	@RDREC
	JNE	SCE
	LI	R1,MVW1
	BL	@PUTS
	BL	@PSLOT
	LI	R1,MVW2
	BL	@PUTS
	LI	R3,RDBUF
	BL	@SHOWR
	B	@SPROMT
SC5	CI	R0,>4200		'B'
	JNE	SC6
	LI	R1,MBWHI		which entry (decision 95)
	LI	R2,4
	BL	@GETDIG
	JEQ	SC5A
	CLR	R0			a bare return: the first that boots
SC5A	BL	@BOOT
	B	@SPROMT
SC6	CI	R0,>5200		'R'
	JNE	SC7
	BL	@DEFLT
	CLR	@CURSLT
	SETO	@DIRTY
	B	@SETUP
SC7	CI	R0,>4800		'H'
	JNE	SC8
	LI	R1,MHLP
	BL	@PUTS
	B	@SPROMT
SC8	LI	R1,MHELP
	BL	@PUTS
	B	@SPROMT
*
* PAGE: the setup page: what happens at power-up, the slots, the
* settings, the commands
PAGE	DECT	R10
	MOV	R11,*R10
	LI	R1,MSETUP
	BL	@PUTS
	BL	@SLTLN
	LI	R1,MWK			where the settings shown came from
	BL	@PUTS
	MOV	@CURSLT,R8
	JNE	PG1
	LI	R1,MWKD
	BL	@PUTS
	JMP	PG2
PG1	LI	R1,MWKS
	BL	@PUTS
	BL	@PSLOT
PG2	MOV	@DIRTY,R0
	JEQ	PG3
	LI	R1,MWKC
	BL	@PUTS
PG3	BL	@CRLF
	BL	@SHOW
	LI	R1,MMENU
	BL	@PUTS
	MOV	*R10+,R11
	RT
*
* GETAB: the prompt at R1, then A or B and a return: R8 = 1 or 2; 0 for a
* bare return. Anything else prints '?' and asks again. Uses R0-R8.
GETAB	DECT	R10
	MOV	R11,*R10
	MOV	R1,R7
GA1	MOV	R7,R1
	BL	@GETCMD
	CLR	R8
	MOV	R0,R0
	JEQ	GA2
	SRL	R0,8
	AI	R0,->40
	MOV	R0,R8
	JLT	GA3
	JEQ	GA3
	CI	R8,2
	JLE	GA2
GA3	LI	R1,MHELP
	BL	@PUTS
	JMP	GA1
GA2	MOV	*R10+,R11
	RT
*
* PSLOT: print slot R8's letter and ' (save N)'. Keeps R7-R9.
PSLOT	DECT	R10
	MOV	R11,*R10
	MOV	R8,R0
	AI	R0,>40
	SWPB	R0
	BL	@PUTC
	LI	R1,MSAVEN
	BL	@PUTS
	MOV	R8,R1
	SLA	R1,1
	MOV	@SEQS-2(R1),R0
	BL	@PNUM
	LI	R0,>2900		')'
	BL	@PUTC
	MOV	*R10+,R11
	RT
*
* EDIT: edit entry R0 ('1'-'4' in the left byte)
EDIT	SRL	R0,8
	AI	R0,->30
	MOV	R0,R8			R8 = the entry number
	DEC	R0
	SLA	R0,2
	AI	R0,SET+8
	MOV	R0,R9			R9 = the entry
	SETO	@DIRTY
	LI	R1,MEDH
	BL	@PUTS
	MOV	R8,R0
	BL	@PDIG
	LI	R1,MEDH2
	BL	@PUTS
	LI	R1,MPERSL		the personality
	BL	@PUTS
	MOVB	*R9,R0
	SRL	R0,8
	MOV	R0,@DEFV
	LI	R0,7
	MOV	R0,@AMAX
	LI	R1,MEPERS
	BL	@ASK
	JNE	ED1
	SWPB	R0
	MOVB	R0,*R9
ED1	LI	R1,MDEVL		the device
	BL	@PUTS
ED1A	MOVB	@1(R9),R0
	SRL	R0,8
	MOV	R0,@DEFV
	LI	R0,3
	MOV	R0,@AMAX
	LI	R1,MEDEV
	BL	@ASK
	JNE	ED2
	CI	R0,2			2 and 3: a 99115A entry only
	JL	ED1B
	CB	*R9,@KC4
	JEQ	ED1B
	LI	R1,MDEVW
	BL	@PUTS
	JMP	ED1A
ED1B	SWPB	R0
	MOVB	R0,@1(R9)
ED2	BL	@EDMAP			the device map
	CB	*R9,@KC4		a 99115A entry: MID mode, mapper, options
	JNE	ED6
	MOV	R8,R7			R7 = its setup byte, SET+24+entry-1
	AI	R7,SET+23
	LI	R1,MMIDL
	BL	@PUTS
	MOVB	*R7,R0
	SRL	R0,8
	ANDI	R0,1
	MOV	R0,@DEFV
	LI	R0,1
	MOV	R0,@AMAX
	LI	R1,MEMID
	BL	@ASK
	JNE	ED5
	MOVB	*R7,R3
	SRL	R3,8
	ANDI	R3,>00FE		keep the mapper and the options
	SOC	R0,R3
	SWPB	R3
	MOVB	R3,*R7
ED5	LI	R1,MMAPL		the mapper
	BL	@PUTS
	MOVB	*R7,R0
	SRL	R0,9
	ANDI	R0,3
	MOV	R0,@DEFV
	LI	R0,2
	MOV	R0,@AMAX
	LI	R1,MEMAPR
	BL	@ASK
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
	BL	@CRLF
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
ED6	B	@SETUP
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
LH3	CI	R3,>F800		not >D000->F7FF
	JHE	LH4
	CI	R5,>D000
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
* SLADR: slot R0 (1 A, 2 B) -> its flash address R1:R2 (>3FE000, >3FF000)
SLADR	LI	R1,>003F
	LI	R2,>D000
	SLA	R0,12
	A	R0,R2
	RT
*
* SCAN: read both slots; SEQS = their save numbers, 0 if empty or bad.
* Keeps R7, R9.
SCAN	DECT	R10
	MOV	R11,*R10
	LI	R8,1
SN1	MOV	R8,R0
	BL	@SLADR
	BL	@RDREC
	JEQ	SN2
	CLR	R0
	JMP	SN3
SN2	MOV	@RDBUF+4,R0
SN3	MOV	R8,R1
	SLA	R1,1
	MOV	R0,@SEQS-2(R1)
	INC	R8
	CI	R8,3
	JL	SN1
	MOV	*R10+,R11
	RT
*
* NEWEST: R0 = the slot with the newest save (1 A, 2 B), 0 if both empty
NEWEST	CLR	R0
	MOV	@SEQS,R1
	MOV	@SEQS+2,R2
	C	R2,R1
	JH	NW2
	MOV	R1,R1
	JEQ	NW3
	LI	R0,1
	RT
NW2	LI	R0,2
NW3	RT
*
* LOAD: scan the slots and take the newest save into SET, or the defaults
LOAD	DECT	R10
	MOV	R11,*R10
	BL	@SCAN
	BL	@DEFLT
	CLR	@CURSLT
	CLR	@DIRTY
	BL	@NEWEST
	MOV	R0,R8
	JEQ	LD1
	BL	@SLADR
	BL	@RDREC
	BL	@TAKE
	MOV	R8,@CURSLT
LD1	MOV	*R10+,R11
	RT
*
* SLTLN: the two preset blocks, and which one power-up uses (decision 98:
* 'Preset blocks: A used at power-up; B backup')
SLTLN	DECT	R10
	MOV	R11,*R10
	LI	R1,MSLT
	BL	@PUTS
	LI	R8,1
	LI	R1,MSLS
SL1	BL	@PUTS
	MOV	R8,R0
	AI	R0,>40
	SWPB	R0
	BL	@PUTC
	MOV	R8,R1
	SLA	R1,1
	LI	R7,MSLX
	MOV	@SEQS-2(R1),R0
	JEQ	SL2
	LI	R7,MBKUP
	BL	@NEWEST
	C	R0,R8
	JNE	SL2
	LI	R7,MPWR
SL2	MOV	R7,R1
	BL	@PUTS
	LI	R1,MSLS2
SL3	INC	R8
	CI	R8,3
	JL	SL1
	BL	@CRLF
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
* SAVE: write SET to slot R8 (1 A, 2 B) as the newest save, and read it
* back
SAVE	DECT	R10
	MOV	R11,*R10
	MOV	@SEQS,R0		the next save number
	C	@SEQS+2,R0
	JLE	SV0
	MOV	@SEQS+2,R0
SV0	INC	R0
	MOV	R0,@SET+4
	LI	R3,SET
	BL	@CRC
	MOV	R1,@SET+42
	MOV	R8,R0
	BL	@SLADR
	MOV	R1,R6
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
	MOV	R8,R1
	SLA	R1,1
	MOV	@SET+4,@SEQS-2(R1)
	MOV	R8,@CURSLT
	CLR	@DIRTY
	LI	R1,MSAVED
	BL	@PUTS
	BL	@PSLOT
	LI	R1,MSAVD2
	BL	@PUTS
	MOV	*R10+,R11
	RT
SV2	MOV	R8,R1			the slot is now unknown: scan again
	BL	@SCAN
	LI	R1,MSVERR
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
* SHOW: the boot delay and the entries of SET; SHOWR: of the record at R3
SHOW	LI	R3,SET
SHOWR	DECT	R10
	MOV	R11,*R10
	MOV	R3,@REC
	LI	R1,MDLY2
	BL	@PUTS
	MOV	@REC,R9
	MOV	@6(R9),R0
	BL	@PNUM
	LI	R1,MSECS		and the table's header
	BL	@PUTS
	AI	R9,8
	LI	R8,1
SH1	LI	R0,>2000
	BL	@PUTC
	MOV	R8,R0
	BL	@PDIG
	LI	R1,MSP3
	BL	@PUTS
	MOVB	@1(R9),R0
	JNE	SH2
	LI	R1,MEMPTY
	BL	@PUTS
	JMP	SH4
SH2	MOVB	*R9,R0
	SRL	R0,8
	BL	@PNAME
	LI	R1,MSP4
	BL	@PUTS
	MOVB	@1(R9),R1
	SRL	R1,8
	CI	R1,3
	JLE	SH2A
	LI	R1,4
SH2A	SLA	R1,1
	MOV	@MDEVN(R1),R1
	BL	@PUTS
	MOV	@2(R9),R0
	JNE	SH3
	LI	R1,MSTD
	BL	@PUTS
	JMP	SH3A
SH3	LI	R1,MCUST
	BL	@PUTS
	MOV	@2(R9),R0
	ANDI	R0,>1FFF
	BL	@PHEX
SH3A	CB	*R9,@KC4		99115A: its setup on a second line
	JNE	SH4
	BL	@CRLF
	MOV	@REC,R7
	A	R8,R7
	MOVB	@23(R7),R7
	SRL	R7,8
	LI	R1,MP99A
	BL	@PUTS
	LI	R1,MTRAP
	MOV	R7,R0
	ANDI	R0,1
	JEQ	SH3B
	LI	R1,MMACR
SH3B	BL	@PUTS
	LI	R1,MP99B
	BL	@PUTS
	MOV	R7,R1
	SRL	R1,1
	ANDI	R1,3
	SLA	R1,1
	MOV	@MMAPN(R1),R1
	BL	@PUTS
	LI	R1,MP99C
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
* as a numbered list of its fields, now and standard; a field number asks
* for its value (decisions 95, 97). A change stores >8000 + the value.
* Keeps R8, R9.
EDMAP	DECT	R10
	MOV	R11,*R10
	LI	R1,MMEXP
	BL	@PUTS
EM1	LI	R1,MMHD
	BL	@PUTS
	MOVB	*R9,R0
	SRL	R0,8
	BL	@PNAME
	BL	@CRLF
	BL	@MAPV			R6 = the map now
	LI	R1,MM1
	BL	@PUTS
	MOV	R6,R0
	BL	@PCON
	BL	@MAPD			R7 = the standard map
	MOV	R7,R0
	BL	@PCON
	BL	@CRLF
	LI	R1,MM2			console level, value bits 4-7
	BL	@PUTS
	LI	R0,4
	BL	@PLV2
	LI	R1,MM3			disk level, bits 8-11
	BL	@PUTS
	LI	R0,8
	BL	@PLV2
	LI	R1,MM4			line clock level, bits 0-3
	BL	@PUTS
	CLR	R0
	BL	@PLV2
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
	CLR	@2(R9)			the standard map
	JMP	EM1
EM5	BL	@MAPV
	CI	R0,1
	JNE	EM6
	MOV	R6,R0
	SRL	R0,12
	ANDI	R0,1
	MOV	R0,@DEFV
	LI	R0,1
	MOV	R0,@AMAX
	LI	R1,MMCON
	BL	@ASK
	JNE	EM1
	BL	@MAPV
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
EM7	MOV	R6,R0
	MOV	R7,R1
	JEQ	EM7B
EM7A	SRL	R0,1
	DEC	R1
	JNE	EM7A
EM7B	ANDI	R0,>000F
	MOV	R0,@DEFV
	LI	R0,15
	MOV	R0,@AMAX
	LI	R1,MMLVL
	BL	@ASK
	JNE	EM1
	BL	@MAPV			(ASK changes R6)
	LI	R1,>000F		clear the field: >000F shifted
	MOV	R7,R7
	JEQ	EM8
	MOV	R7,R2
EM7C	SLA	R1,1
	SLA	R0,1
	DEC	R2
	JNE	EM7C
EM8	SZC	R1,R6
	SOC	R0,R6
EM9	ANDI	R6,>1FFF
	ORI	R6,>8000
	MOV	R6,@2(R9)
	B	@EM1
EMX	MOV	*R10+,R11
	RT
*
* MAPV: R6 = the device map of entry R9: its own, or its personality's
* standard (codes 1 and 2 >1D65, the others >0D85; spec 10.4).
* MAPD: R7 = the standard. Both keep the other registers.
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
MAPD	LI	R7,>0D85
	CB	*R9,@KC1
	JEQ	MD2
	CB	*R9,@KC2
	JNE	MD3
MD2	LI	R7,>1D65
MD3	RT
*
* PCON: the console of map R0, padded to 20 columns
PCON	LI	R1,MM9902
	ANDI	R0,>1000
	JEQ	PC2
	LI	R1,MMEIA
PC2	B	@PUTS
*
* PLV2: the level field at shift R0 of the map now (R6) and the standard
* (R7), each padded to 20 columns, then CRLF. Keeps R6-R9.
PLV2	DECT	R10
	MOV	R11,*R10
	DECT	R10
	MOV	R0,*R10			the shift
	MOV	R6,R0
	MOV	*R10,R1
	BL	@PLVS
	MOV	R7,R0
	MOV	*R10+,R1
	BL	@PLVS
	BL	@CRLF
	MOV	*R10+,R11
	RT
*
* PLVS: the level (R0 >> R1) & >F, 0 as 'off', padded to 20 columns.
* Keeps R6-R9.
PLVS	DECT	R10
	MOV	R11,*R10
	MOV	R1,R1
	JEQ	LV2
LV1	SRL	R0,1
	DEC	R1
	JNE	LV1
LV2	ANDI	R0,>000F
	MOV	R0,R5
	JNE	LV3
	LI	R1,MOFF
	BL	@PUTS
	LI	R5,17
	JMP	LV5
LV3	BL	@PNUM
	LI	R0,19
	CI	R5,10
	JL	LV4
	DEC	R0
LV4	MOV	R0,R5
LV5	LI	R0,>2000
	BL	@PUTC
	DEC	R5
	JNE	LV5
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
* ASK: print the prompt at R1, then ' [' the value now (DEFV) ']: ', and
* read a number from 0 to AMAX (one or two digits) and a return: EQ and
* R0 = its value; NE for a bare return, which keeps the value. Anything
* else prints '?' and asks again (decision 97). Uses R0-R6.
ASK	DECT	R10
	MOV	R11,*R10
	MOV	R1,@APR
AS1	MOV	@APR,R1
	BL	@PUTS
	LI	R1,MBRA
	BL	@PUTS
	MOV	@DEFV,R0
	BL	@PNUM
	LI	R1,MBRB
	LI	R3,2
	BL	@GETLN
	JEQ	AS4
	CLR	R6			value
	LI	R3,LBUF
AS2	CLR	R0
	MOVB	*R3+,R0
	SRL	R0,8
	AI	R0,->30
	JLT	AS3
	CI	R0,9
	JH	AS3
	MOV	R6,R1			R6 x 10 + the digit
	SLA	R6,2
	A	R1,R6
	SLA	R6,1
	A	R0,R6
	DEC	R4
	JNE	AS2
	C	R6,@AMAX
	JH	AS3
	MOV	R6,R0
	MOV	*R10+,R11
	C	R0,R0			EQ
	RT
AS3	LI	R1,MHELP
	BL	@PUTS
	JMP	AS1
AS4	MOV	*R10+,R11
	C	@KONE,@KZERO		NE
	RT
*
* PNUM: print R0 in decimal. Uses R0, R2-R4; keeps R5-R9.
PNUM	DECT	R10
	MOV	R11,*R10
	CLR	R4			digits
	MOV	R0,R3
NU1	CLR	R2
	DIV	@K10,R2			R2 = R2:R3 / 10, R3 = the remainder
	DECT	R10
	MOV	R3,*R10
	INC	R4
	MOV	R2,R3
	JNE	NU1
NU2	MOV	*R10+,R0
	BL	@PDIG
	DEC	R4
	JNE	NU2
	MOV	*R10+,R11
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
MDEVN	DATA	MDN0,MDN1,MDN2,MDN3,MDN4	device names, padded
MMAPN	DATA	MMN0,MMN1,MMN2,MMN3	mapper names
K10	DATA	10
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
	TEXT	'                                TMS-99xxx BIOS 0.5'
	BYTE	>0D,>0A
	TEXT	'                Copyright (C) 2026 Metaforest, all rights reserved.'
	BYTE	>0D,>0A
	BYTE	>0D,>0A
	TEXT	'Current Core ID >'
	BYTE	0
MPERS	BYTE	>0D,>0A
	TEXT	'Supported personalities:'
	BYTE	0
MWAIT	TEXT	'Any key for setup '
	BYTE	0
MHELP	TEXT	'?'
	BYTE	>0D,>0A,0
MNONE3	TEXT	' none'
	BYTE	0
MBS	BYTE	>08,>20,>08,0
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
MSETUP	BYTE	>0D,>0A
	TEXT	'SETUP'
	BYTE	>0D,>0A
	TEXT	'At power-up the BIOS waits the boot delay for a key, then boots the first'
	BYTE	>0D,>0A
	TEXT	'preset it can boot. It tries 1 to 4. A change here lasts until the next reset'
	BYTE	>0D,>0A
	TEXT	'unless saved to a block.'
	BYTE	>0D,>0A
	BYTE	>0D,>0A
	BYTE	0
MSLT	TEXT	'Preset blocks:'
	BYTE	0
MSLS	TEXT	' '
	BYTE	0
MSLS2	TEXT	'; '
	BYTE	0
MSLX	TEXT	' empty'
	BYTE	0
MSAVEN	TEXT	' (save '
	BYTE	0
MPWR	TEXT	' used at power-up'
	BYTE	0
MBKUP	TEXT	' backup'
	BYTE	0
MWK	TEXT	'Shown below: '
	BYTE	0
MWKD	TEXT	'the built-in defaults'
	BYTE	0
MWKS	TEXT	'block '
	BYTE	0
MWKC	TEXT	', changed and not saved'
	BYTE	0
MMENU	BYTE	>0D,>0A
	TEXT	' 1-4 edit preset     B boot preset now     D boot delay'
	BYTE	>0D,>0A
	TEXT	' S save to block     L load block          V view block'
	BYTE	>0D,>0A
	TEXT	' R restore defaults  H help                Return: refresh page'
	BYTE	>0D,>0A
	BYTE	0
MCMD	TEXT	'Cmd?: '
	BYTE	0
MDLY2	TEXT	'Boot delay: '
	BYTE	0
MSECS	TEXT	' s'
	BYTE	>0D,>0A
	BYTE	>0D,>0A
	TEXT	' #   Personality Boot from     Device map'
	BYTE	>0D,>0A
	BYTE	0
MSP3	TEXT	'   '
	BYTE	0
MSP4	TEXT	'    '
	BYTE	0
MEMPTY	TEXT	'-'
	BYTE	0
MSTD	TEXT	'standard'
	BYTE	0
MCUST	TEXT	'custom >'
	BYTE	0
MP99A	TEXT	'      MID opcodes: '
	BYTE	0
MTRAP	TEXT	'trap'
	BYTE	0
MMACR	TEXT	'Macrostore'
	BYTE	0
MP99B	TEXT	'; mapper: '
	BYTE	0
MP99C	TEXT	'; options:'
	BYTE	0
MDN0	TEXT	'nothing       '
	BYTE	0
MDN1	TEXT	'SD card       '
	BYTE	0
MDN2	TEXT	'flash image   '
	BYTE	0
MDN3	TEXT	'boot ROM      '
	BYTE	0
MDN4	TEXT	'unknown       '
	BYTE	0
MMN0	TEXT	'990/10A'
	BYTE	0
MMN1	TEXT	'TIM99610'
	BYTE	0
MMN2	TEXT	'none'
	BYTE	0
MMN3	TEXT	'reserved'
	BYTE	0
MDLYX	BYTE	>0D,>0A
	TEXT	'Boot delay: the seconds the BIOS waits at power-up for a key before it boots.'
	BYTE	>0D,>0A
	TEXT	'0 boots at once; any key during the wait gives this setup page.'
	BYTE	>0D,>0A
	BYTE	0
MDLY	TEXT	'Boot delay, 0-9 seconds'
	BYTE	0
MBRA	TEXT	' ['
	BYTE	0
MBRB	TEXT	']: '
	BYTE	0
MSVQ	TEXT	'Save the settings shown to block A or B (Return: cancel): '
	BYTE	0
MLDQ	TEXT	'Load block A or B into the settings shown (Return: cancel): '
	BYTE	0
MVWQ	TEXT	'View block A or B (Return: cancel): '
	BYTE	0
MSLE	TEXT	'That block is empty or unreadable.'
	BYTE	>0D,>0A
	BYTE	0
MVW1	TEXT	'Block '
	BYTE	0
MVW2	TEXT	' (L loads it, to change or boot it):'
	BYTE	>0D,>0A
	BYTE	0
MSAVED	TEXT	'Saved to block '
	BYTE	0
MSAVD2	TEXT	'. Power-up uses it from now on.'
	BYTE	>0D,>0A
	BYTE	0
MSVERR	TEXT	'Save failed: the block read back differs.'
	BYTE	>0D,>0A
	BYTE	0
MBWHI	TEXT	'Boot which preset, 1-4 (Return: the first that can boot): '
	BYTE	0
MEDH	BYTE	>0D,>0A
	TEXT	'Preset '
	BYTE	0
MEDH2	TEXT	'. Return keeps the value in [ ].'
	BYTE	>0D,>0A
	BYTE	>0D,>0A
	BYTE	0
MPERSL	TEXT	'Personality: the computer the CPU acts as, for the software it boots.'
	BYTE	>0D,>0A
	TEXT	' 0 990/10A  9902 console at CRU >1700. Boots V6 Unix for the 990/10A.'
	BYTE	>0D,>0A
	TEXT	' 1 990/12   990/12 instructions and floating point; EIA console at >0000.'
	BYTE	>0D,>0A
	TEXT	'            Boots V6 Unix for the 990/12.'
	BYTE	>0D,>0A
	TEXT	' 2 990/10   990/10 instructions only; EIA console at >0000. Boots V6 Unix'
	BYTE	>0D,>0A
	TEXT	'            for the 990/10.'
	BYTE	>0D,>0A
	TEXT	' 4 99115A   TMS99105A and 99110A, with Macrostore. Boots a 99115A boot'
	BYTE	>0D,>0A
	TEXT	'            image (tools/bootimg.py), not a 990 operating system.'
	BYTE	>0D,>0A
	TEXT	' 3, 5-7     reserved: never boot.'
	BYTE	>0D,>0A
	BYTE	0
MEPERS	TEXT	'Personality'
	BYTE	0
MDEVL	BYTE	>0D,>0A
	TEXT	'Boot from:'
	BYTE	>0D,>0A
	TEXT	' 0 nothing      skip this preset'
	BYTE	>0D,>0A
	TEXT	' 1 SD card      the disk on the SD card (written with tools/sdimg.py)'
	BYTE	>0D,>0A
	TEXT	' 2 flash image  a 99115A boot image in the flash at >3C0000 (99115A only)'
	BYTE	>0D,>0A
	TEXT	' 3 boot ROM     the 990 boot ROM, copied to RAM >FC00 (99115A only; tests)'
	BYTE	>0D,>0A
	BYTE	0
MEDEV	TEXT	'Boot from'
	BYTE	0
MDEVW	TEXT	'Only a 99115A preset boots from 2 or 3.'
	BYTE	>0D,>0A
	BYTE	0
MMEXP	BYTE	>0D,>0A
	TEXT	'Device map: the console the software uses and each device''s interrupt level'
	BYTE	>0D,>0A
	TEXT	'(1 highest priority to 15 lowest; 0 no interrupt). Software works only with'
	BYTE	>0D,>0A
	TEXT	'the map it was built for. The standard map suits V6 Unix; DX10 and DNOS want'
	BYTE	>0D,>0A
	TEXT	'the EIA console at level 6, standard for the 990/10 and 990/12.'
	BYTE	>0D,>0A
	BYTE	0
MMHD	TEXT	'                      now                 standard for '
	BYTE	0
MM1	TEXT	' 1 console            '
	BYTE	0
MM9902	TEXT	'9902 at CRU >1700   '
	BYTE	0
MMEIA	TEXT	'EIA at CRU >0000    '
	BYTE	0
MM2	TEXT	' 2 console level      '
	BYTE	0
MM3	TEXT	' 3 disk level         '
	BYTE	0
MM4	TEXT	' 4 line clock level   '
	BYTE	0
MM5	TEXT	' 5 back to the standard map'
	BYTE	>0D,>0A
	BYTE	0
MOFF	TEXT	'off'
	BYTE	0
MMCHG	TEXT	'Change which, 1-5 (Return: done): '
	BYTE	0
MMCON	TEXT	'Console: 0 9902 at CRU >1700, 1 EIA at CRU >0000'
	BYTE	0
MMLVL	TEXT	'Interrupt level, 0-15'
	BYTE	0
MMIDL	BYTE	>0D,>0A
	TEXT	'MID opcodes: the opcodes the 99105A leaves undefined.'
	BYTE	>0D,>0A
	TEXT	' 0 trap        the illegal-opcode trap, level 2: a 99105A with no Macrostore'
	BYTE	>0D,>0A
	TEXT	' 1 Macrostore  Macrostore code runs for them first, as on a 99110A; the boot'
	BYTE	>0D,>0A
	TEXT	'               image loads it (a table word of 0 still traps)'
	BYTE	>0D,>0A
	BYTE	0
MEMID	TEXT	'MID opcodes'
	BYTE	0
MMAPL	BYTE	>0D,>0A
	TEXT	'Memory mapper:'
	BYTE	>0D,>0A
	TEXT	' 0 990/10A   the 990''s segment mapper: LMF, LDS and LDD as on a 990/10A'
	BYTE	>0D,>0A
	TEXT	' 1 TIM99610  the 99000 family''s mapper chip, with the options below'
	BYTE	>0D,>0A
	TEXT	' 2 none      no mapping: the 64 KB the CPU addresses is memory as it is'
	BYTE	>0D,>0A
	BYTE	0
MEMAPR	TEXT	'Mapper'
	BYTE	0
MOPTH	BYTE	>0D,>0A
	TEXT	'Options (1-4 act with mapper 1 only):'
	BYTE	>0D,>0A
	TEXT	' 1 protection          map registers can mark segments not valid or read-only'
	BYTE	>0D,>0A
	TEXT	' 2 I/D separation      separate maps for code and data: 64 KB of each'
	BYTE	>0D,>0A
	TEXT	' 3 LDS/LDD to I space  LDS and LDD reach the code map, to load user code'
	BYTE	>0D,>0A
	TEXT	' 4 mapped supervisor   a third map for the supervisor: a kernel above 64 KB'
	BYTE	>0D,>0A
	TEXT	' 5 restartable faults  a mapping fault saves the PC of the faulting'
	BYTE	>0D,>0A
	TEXT	'                       instruction, so it can be run again'
	BYTE	>0D,>0A
	TEXT	'Now on:'
	BYTE	0
MEOPT	TEXT	'Options on, as numerals (15 for 1 and 5; 0 none; Return keeps): '
	BYTE	0
MHLP	BYTE	>0D,>0A
	TEXT	'What to boot:'
	BYTE	>0D,>0A
	TEXT	' V6 Unix     the disk made for the personality: 990/10A, 990/12 or 990/10,'
	BYTE	>0D,>0A
	TEXT	'             with the standard device map.'
	BYTE	>0D,>0A
	TEXT	' DX10, DNOS  not tried on this board. They want the EIA console at level 6:'
	BYTE	>0D,>0A
	TEXT	'             990/10 or 990/12 with the standard map, or a 990/10A preset'
	BYTE	>0D,>0A
	TEXT	'             with the map changed.'
	BYTE	>0D,>0A
	TEXT	' 99115A      a boot image made with tools/bootimg.py, on the SD card or in'
	BYTE	>0D,>0A
	TEXT	'             the flash.'
	BYTE	>0D,>0A
	TEXT	'Preset blocks: two saved copies of these settings in the flash. Power-up'
	BYTE	>0D,>0A
	TEXT	'uses the newest save; the other is the backup. V shows a block, L loads one'
	BYTE	>0D,>0A
	TEXT	'to change or boot it, S saves to either one. Saving to the backup block keeps'
	BYTE	>0D,>0A
	TEXT	'the settings now used for power-up as a fallback.'
	BYTE	>0D,>0A
	BYTE	0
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
