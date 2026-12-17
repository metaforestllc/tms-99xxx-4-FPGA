	IDT	'T12MW'
* 990/12 multiple-precision instructions on the word-step engine (spec
* §17.36): fields up to 16 bytes go through 16 bits at a time, from the
* least significant word. Carries and borrows through every word of a
* 16-byte field and across word boundaries at odd addresses; overflow;
* ANDM, XORM and ORM whose result is zero except in the low word, or zero;
* SWPM where only the low word decides, signed against unsigned, and
* equal 16-byte fields. Guard bytes (>AA) around the odd fields.
* Avoided (sim990 differs, spec §13.4): SM with a borrow into a most
* significant destination byte of >00 or >80.
* Fields are copied from INIT to >0300 first; status through R5 from >0200.
* MODEL 12
* DUMP >0200 296
	COPY	regs.inc
	AORG	>FC00
START	LI	R5,>0200
	LI	R1,INIT
	LI	R2,>0300
	LI	R3,168
CPY	MOV	*R1+,*R2+
	DEC	R3
	JNE	CPY
	CLR	R0			count from R0: 0 = 16 bytes
* AM, 16 bytes: a carry through every word
	AM	@>0300,@>0310
	STST	R6
	MOV	R6,*R5+
* AM, 16 bytes: carry out, result zero
	AM	@>0320,@>0330
	STST	R6
	MOV	R6,*R5+
* AM, 16 bytes: overflow
	AM	@>0340,@>0350
	STST	R6
	MOV	R6,*R5+
* AM, 6 bytes at odd addresses: the carry crosses words
	AM	@>0361,@>0369,6
	STST	R6
	MOV	R6,*R5+
* SM, 16 bytes: a borrow through every word
	SM	@>0380,@>0370
	STST	R6
	MOV	R6,*R5+
* SM, 8 bytes: negative minus positive overflows
	SM	@>0398,@>0390,8
	STST	R6
	MOV	R6,*R5+
* SM, 5 bytes at odd addresses: the borrow crosses words
	SM	@>03A9,@>03A1,5
	STST	R6
	MOV	R6,*R5+
* ANDM, 16 bytes: only the low word is not zero
	ANDM	@>03B0,@>03C0
	STST	R6
	MOV	R6,*R5+
* XORM, 16 bytes: equal fields give zero
	XORM	@>03D0,@>03E0
	STST	R6
	MOV	R6,*R5+
* ORM, 7 bytes at odd addresses
	ORM	@>03F1,@>0401,7
	STST	R6
	MOV	R6,*R5+
* SWPM, 8 bytes: equal but for the low word
	SWPM	@>0410,@>0418,8
	STST	R6
	MOV	R6,*R5+
* SWPM, 4 bytes: >80000000 against >00000001, unsigned and signed differ
	SWPM	@>0420,@>0424,4
	STST	R6
	MOV	R6,*R5+
	SWPM	@>0424,@>0420,4		and back
	STST	R6
	MOV	R6,*R5+
* SWPM, 16 bytes: equal
	SWPM	@>0430,@>0440
	STST	R6
	MOV	R6,*R5+
	IDLE
*
INIT	DATA	>0000,>0000,>0000,>0000,>0000,>0000,>0000,>0001	>0300
	DATA	>00FF,>FFFF,>FFFF,>FFFF,>FFFF,>FFFF,>FFFF,>FFFF	>0310
	DATA	>0000,>0000,>0000,>0000,>0000,>0000,>0000,>0001	>0320
	DATA	>FFFF,>FFFF,>FFFF,>FFFF,>FFFF,>FFFF,>FFFF,>FFFF	>0330
	DATA	>0000,>0000,>0000,>0000,>0000,>0000,>0000,>0001	>0340
	DATA	>7FFF,>FFFF,>FFFF,>FFFF,>FFFF,>FFFF,>FFFF,>FFFF	>0350
	DATA	>AA11,>2233,>44FF,>FFAA,>AA00,>0000,>0000,>01AA	>0360
	DATA	>1000,>0000,>0000,>0000,>0000,>0000,>0000,>0000	>0370
	DATA	>0000,>0000,>0000,>0000,>0000,>0000,>0000,>0001	>0380
	DATA	>8100,>0000,>0000,>0000,>0200,>0000,>0000,>0000	>0390
	DATA	>AA05,>0000,>0000,>AAAA,>AA00,>0000,>0001,>AAAA	>03A0
	DATA	>FFFF,>FFFF,>FFFF,>FFFF,>FFFF,>FFFF,>FFFF,>FFFF	>03B0
	DATA	>0000,>0000,>0000,>0000,>0000,>0000,>0000,>0001	>03C0
	DATA	>1234,>5678,>9ABC,>DEF0,>1111,>2222,>3333,>4444	>03D0
	DATA	>1234,>5678,>9ABC,>DEF0,>1111,>2222,>3333,>4444	>03E0
	DATA	>AA01,>0203,>0405,>0607,>AAAA,>AAAA,>AAAA,>AAAA	>03F0
	DATA	>AA10,>2030,>4050,>6070,>AAAA,>AAAA,>AAAA,>AAAA	>0400
	DATA	>1234,>5678,>9ABC,>0001,>1234,>5678,>9ABC,>0002	>0410
	DATA	>8000,>0000,>0000,>0001,>AAAA,>AAAA,>AAAA,>AAAA	>0420
	DATA	>0102,>0304,>0506,>0708,>090A,>0B0C,>0D0E,>0F10	>0430
	DATA	>0102,>0304,>0506,>0708,>090A,>0B0C,>0D0E,>0F10	>0440
*
	AORG	>FFFC
	DATA	>0100,START
	END
