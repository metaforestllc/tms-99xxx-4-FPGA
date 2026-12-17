	IDT	'T99BLK'
* RTL-only checks of the disk controller on a block volume (decision 80;
* spec §11.2), under the 99115A, on the BLK image of mkdisk.py: 2048
* blocks of 512 bytes, word i of block n is (n & >FF) << 8 | i.
*  1. a read of 600 bytes from block 5: all 256 words of block 5, then 44
*     of block 6; the next word is untouched;
*  2. a write of 4 bytes to block 7, read back whole: the rest of the
*     block was written as zeros;
*  3. W2:W3 is one 32-bit block number: >0001:>0005 is past the volume,
*     so the read ends with an error and a data error; no cylinder, head
*     or sector checks (W0 stays 0);
*  4. store registers reports 512-byte sectors.
* Log at >0200 (R10): W7 and W0 after each command.
* MODEL 99115A
* DISK BLK
* DUMP >0200 1280
* EXPECT >0200 >C000
* EXPECT >0202 >0000
* EXPECT >0204 >C000
* EXPECT >0206 >0000
* EXPECT >0208 >C000
* EXPECT >020A >0000
* EXPECT >020C >E040
* EXPECT >020E >0000
* EXPECT >0210 >C000
* EXPECT >0212 >0000
* EXPECT >0400 >0500
* EXPECT >0402 >0501
* EXPECT >05FE >05FF
* EXPECT >0600 >0600
* EXPECT >0656 >062B
* EXPECT >0658 >5A5A
* EXPECT >0800 >1234
* EXPECT >0802 >5678
* EXPECT >0804 >0000
* EXPECT >09FE >0000
* EXPECT >0A00 >2000
* EXPECT >0A02 >2000
* EXPECT >0A04 >0840
* EXPECT >0A06 >5A5A
	COPY	../core/regs.inc
LOG	EQU	>0200
	AORG	>FC00
START	LI	R10,LOG
	LI	R1,>0400		sentinels >0400->0BFF
	LI	R2,>5A5A
FILL	MOV	R2,*R1+
	CI	R1,>0C00
	JL	FILL
* 1. read 600 bytes from block 5 to >0400
	LI	R1,>0200
	CLR	R2
	LI	R3,5
	LI	R4,600
	LI	R5,>0400
	BL	@CMD
* 2. write 4 bytes to block 7 from DATA, read block 7 back to >0800
	LI	R1,>0300
	CLR	R2
	LI	R3,7
	LI	R4,4
	LI	R5,WDAT
	BL	@CMD
	LI	R1,>0200
	CLR	R2
	LI	R3,7
	LI	R4,512
	LI	R5,>0800
	BL	@CMD
* 3. block >00010005: past the volume
	LI	R1,>0200
	LI	R2,1
	LI	R3,5
	LI	R4,512
	LI	R5,>0B00
	BL	@CMD
* 4. store registers, 6 bytes to >0A00
	CLR	R1
	CLR	R2
	CLR	R3
	LI	R4,6
	LI	R5,>0A00
	BL	@CMD
	IDLE
*
* CMD: W1-W5 from R1-R5, W6 unit 0, start; wait; log W7 and W0
CMD	LI	R12,>9F42
	LDCR	R1,11
	LDCR	R2,11
	LDCR	R3,11
	LDCR	R4,11
	LDCR	R5,11
	LI	R6,>0800
	LDCR	R6,11
	CLR	R6
	LDCR	R6,0			W7: start, no interrupt
CW	STCR	R6,0
	MOV	R6,R6
	JGT	CW
	JEQ	CW
	MOV	R6,*R10+
	LI	R12,>9F40
	STCR	*R10+,0
	RT
*
WDAT	DATA	>1234,>5678
*
	AORG	>FFFC
	DATA	>0100,START
	END
