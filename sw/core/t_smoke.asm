	IDT	'TSMOKE'
* Smoke test: a few instructions, then IDLE with mask 0 (sim990 stops there).
	AORG	>FC00
START	LI	1,>1234
	MOV	1,2
	A	1,2
	AI	2,>0001
	INC	3
	LIMI	0
	IDLE
	AORG	>FFFC
	DATA	>0100,START
	END
