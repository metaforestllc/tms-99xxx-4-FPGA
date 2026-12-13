	IDT	'TCRUSY'
* crusys devices at mask 0 and 1, privileged (spec §10): error register bits
* set by SBO and by a mapping error, cleared by SBZ and LDCR 16; map control
* bit 4 clears the mapping error; RSET clears the error bits and the mask;
* panel writes; single bits at an address with no device.
* Avoided (sim990 differs, spec §13.4): LDCR fields shorter than 16 at
* >1FC0, fields that span two devices, raising the mask with error bits set,
* reads that fault (sim990 sets ST from >FFFF), arithmetic faults at mask < 2
* (sim990 doesn't record them), STCR where no device answers (sim990 >FFFF).
* DUMP >0200 32
	COPY	regs.inc
	AORG	>FC00
START	LI	R5,>0200
	LI	R12,>1FC0
* error bit 4 set by SBO at mask 0
	SBO	4
	STCR	*R5+,0			>0012
	SBZ	4
	STCR	*R5+,0			>0002
* SBO sets an error bit, LDCR 16 clears them all
	SBO	5
	SBO	15
	STCR	*R5+,0			>8022
	CLR	R1
	LDCR	R1,0
	STCR	*R5+,0			>0002
	TB	1			CPU ID bit
	STST	R6
	MOV	R6,*R5+
* mapping error at mask 0: segment 1 is la >0000->0FFF, nothing beyond
	LI	R1,MAP0
	LMF	R1,0
	LI	R12,>1FA0
	SBO	3
	CLR	@>2000			mapping error on a write (no status change)
	LI	R12,>1FC0
	STCR	*R5+,0			>0802
	LI	R12,>1FA0
	TB	3			map enable reads back
	STST	R6
	MOV	R6,*R5+
	SBO	4			clear the mapping error
	SBZ	3
	LI	R12,>1FC0
	STCR	*R5+,0			>0002
* RSET at mask 1 with an error pending
	LI	R1,>0001		mask 1
	LST	R1
	SBO	4
	STCR	*R5+,0			>0012
	RSET
	STST	R6			mask 0
	MOV	R6,*R5+
	STCR	*R5+,0			>0002
* panel: a 16-bit field and single bits (write only)
	LI	R12,>1FE0
	LI	R1,>A5C3
	LDCR	R1,0
	SBZ	0
	SBO	2
* no device at >0100: writes ignored, reads 0
	LI	R12,>0100
	SBO	0
	TB	0
	STST	R6
	MOV	R6,*R5+
	LIMI	0
	IDLE
* map file 0: L1 B1 L2 B2 L3 B3 (limits one's complement; la <= >0FFF)
MAP0	DATA	>F01F,>0000,>F01F,>0000,>F01F,>0000
	AORG	>FFFC
	DATA	>0100,START
	END
