	IDT	'TINT'
* Maskable levels through intctl (spec §6.4), RTL only, with the
* simulation test device at CRU >0C00 (SBO n holds a request on level n).
* Handlers log their level to a list at >0200 (pointer at >01FE), clear
* their request and return. Checks: nothing above the mask is taken; the
* lowest-numbered level goes first; a handler runs at mask n-1 and is
* preempted by a higher-priority level; a level equal to the mask is taken.
* DUMP >0200 16
* EXPECT >0200 >0001	marker: mask 8, levels 9 and 15 held, none taken
* EXPECT >0202 >0009	LIMI 9: level 9 taken
* EXPECT >0204 >0003	level 3 raised inside the level-9 handler preempts it
* EXPECT >0206 >0099	back in the level-9 handler
* EXPECT >0208 >0002	marker: level 15 still waits at mask 9
* EXPECT >020A >000F	LIMI 15: level 15 taken
* EXPECT >020C >000F	raised again at mask 15: equal to the mask, taken
* EXPECT >020E >0003	marker
	COPY	../core/regs.inc
	AORG	>FC00
START	LI	R1,>0200
	MOV	R1,@>01FE
	LI	R1,>0180		level 3
	MOV	R1,@>000C
	LI	R1,H3
	MOV	R1,@>000E
	LI	R1,>01A0		level 9
	MOV	R1,@>0024
	LI	R1,H9
	MOV	R1,@>0026
	LI	R1,>01C0		level 15
	MOV	R1,@>003C
	LI	R1,H15
	MOV	R1,@>003E
	LI	R12,>0C00
	SBO	15
	SBO	9
	LIMI	8
	LI	R2,>0001
	BL	@LOG
	LIMI	9
	LI	R2,>0002
	BL	@LOG
	LIMI	15
	SBO	15
	LI	R2,>0003
	BL	@LOG
	LIMI	0
	IDLE
* LOG: append R2 to the list (main workspace)
LOG	MOV	@>01FE,R1
	MOV	R2,*R1+
	MOV	R1,@>01FE
	B	*R11
H3	LI	R12,>0C00
	MOV	@>01FE,R1
	LI	R2,>0003
	MOV	R2,*R1+
	MOV	R1,@>01FE
	SBZ	3
	RTWP
H9	LI	R12,>0C00
	MOV	@>01FE,R1
	LI	R2,>0009
	MOV	R2,*R1+
	MOV	R1,@>01FE
	SBO	3			preempted by level 3 here
	MOV	@>01FE,R1
	LI	R2,>0099
	MOV	R2,*R1+
	MOV	R1,@>01FE
	SBZ	9
	RTWP
H15	LI	R12,>0C00
	MOV	@>01FE,R1
	LI	R2,>000F
	MOV	R2,*R1+
	MOV	R1,@>01FE
	SBZ	15
	RTWP
	AORG	>FFFC
	DATA	>0100,START
	END
