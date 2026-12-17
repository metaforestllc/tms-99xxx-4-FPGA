	IDT	'HELLO99'
*
* hello99.asm - a 99115A boot image (decision 74; the format is in
* docs/disk-programming.md and spec 6.9). The BIOS loads it from sector 0
* of the SD card (device 1) or from the configuration flash at >3C0000
* (device 2), whole, at its load address, puts the header's WP and PC at
* >FFFC, and restarts into code 4.
*
* It prints a line on the 9902 console (CRU >1700) and stops. The text is
* past the first 288-byte sector, so it only appears if the whole image
* was loaded.
*
* Make the image (the bytes from >2000 for the header's length):
*   asm990 -m 12 -o hello99.obj hello99.asm
*   python3 boot10a/obj2rom.py hello99.obj hello99.img 0x2000 LENGTH
* with LENGTH = 2 x the header's word count (the listing shows it at >2004).
*
	AORG	>2000
HDR	DATA	>9915			magic
	DATA	HDR			load address
	DATA	(IEND-HDR)/2		length in words, header included
	DATA	>3000			WP
	DATA	ENTRY			PC
*
ENTRY	LIMI	0
	LI	R12,>1700		9902
	LI	R1,MSG
NEXT	MOVB	*R1+,R0
	JEQ	DONE
WAIT	TB	22			XBRE: the transmit buffer is empty
	JNE	WAIT
	LDCR	R0,8
	JMP	NEXT
DONE	TB	23			XSRE: the last character has gone
	JNE	DONE
	IDLE
*
	BSS	300			past the first sector
MSG	BYTE	>0D,>0A
	TEXT	'Hello from the 99115A boot image'
	BYTE	>0D,>0A,0
	EVEN
IEND	EQU	$
	END
