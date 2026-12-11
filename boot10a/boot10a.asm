	IDT	'BOOT10A'
	TITL	'990/10A-style disk boot ROM for the TMS99105A FPGA project'
*
* BOOT10A - Minimal LOAD ROM for a 990/10A-compatible system.
*
* Replaces the (lost) 990/10A loader ROM. Implements only the disk path of
* the 990 "universal ROM loader" protocol, as used by V6 Unix 1.3.1:
*
*   1. Restore the TILINE disk at >F800, unit 0 (select >0800).
*   2. Read the controller registers (heads, sectors/track).
*   3. Read sector 0 of cylinder 0 (the volume header).
*   4. From the header: >18 = load point, >1A = length,
*      >24 = boot program track address.
*   5. Read the boot program to >00A0.
*   6. Enter it with R0 = >ABC0, R1 = >F800, R2 = >0800, WP = >0080,
*      after an RSET, by branching to the load point.
*
* Based on the 990/10 universal ROM loader (disassembly by R. Nabet,
* bitsavers bits/TI/990/tiDissams/TI990_10_universal.txt) and on what
* V6 Unix's track-1 loader expects (host/fsutil/uboot.asm).
*
* Not implemented: programmer panel functions, MDU and tape boot,
* self-test, alternate boot program (header >0E/>1C/>1E).
*
* On error: error code on the front panel (CRU >1FE0), FAULT LED on,
* IDLE. Error codes in R3:
*   >D001 restore failed       >D002 store registers failed
*   >D003 read format failed   >D004 read header failed
*   >D005 boot length is zero  >D006 read boot track format failed
*   >D007 read boot program failed
*
* Workspace: >0080 (from the LOAD vector). Scratch buffer: >0200.
*
R0	EQU	0
R1	EQU	1
R2	EQU	2
R3	EQU	3
R4	EQU	4
R5	EQU	5
R6	EQU	6
R7	EQU	7
R8	EQU	8
R9	EQU	9
R10	EQU	10
R11	EQU	11
R12	EQU	12
R13	EQU	13
R14	EQU	14
R15	EQU	15
*
ROMWP	EQU	>0080		ROM workspace (LOAD vector WP)
LOADPT	EQU	>00A0		Boot program load area
SCRBUF	EQU	>0200		Scratch buffer for header and controller data
DSKADR	EQU	>F800		TILINE disk controller address
DSKUNT	EQU	>0800		Unit 0 select bit
PNLCRU	EQU	>1FE0		Front panel CRU base
*
* Disk commands (WD900 / DS-series TILINE controller)
*
CMSTRG	EQU	>0000		Store registers
CMREAD	EQU	>0200		Read data
CMRDUF	EQU	>0400		Read unformatted (returns format info)
CMREST	EQU	>0700		Restore
ERRMSK	EQU	>21FF		Error bits in the controller status word
*
	AORG	>FC00
*
* LOAD entry. WP = >0080.
*
LOAD	LIMI	0
	LI	R14,DSKADR	R14 = controller address
	LI	R5,DSKUNT	R5  = unit select
	LI	R12,DSKCMD	R12 = disk command routine
*
* 1. Restore (wait for the unit's attention bit as well as done).
*
	LI	R0,CMREST
	CLR	R1
	CLR	R2
	CLR	R3
	LI	R4,SCRBUF
	LI	R13,>D001
	SETO	R9		R9 <> 0: wait for attention
	BL	*R12
*
* 2. Store registers: 6 bytes, heads in bits 0-4 of word 2.
*
	CLR	R0
	CLR	R9
	LI	R3,6
	LI	R13,>D002
	BL	*R12
	MOV	@SCRBUF+4,R10
	SRL	R10,11		R10 = heads
	JEQ	FAIL
*
* 3. Read unformatted, cylinder 0, head 0: format of track 0.
*
	LI	R0,CMRDUF
	CLR	R2
	LI	R13,>D003
	BL	*R12
*
* 4. Read sector 0 (volume header) into the scratch buffer.
*
	LI	R0,CMREAD
	CLR	R1
	MOVB	@SCRBUF+2,R1	Sectors per record, sector 0
	MOV	@SCRBUF+4,R3	Sector length in words
	SLA	R3,1		-> bytes
	LI	R13,>D004
	BL	*R12
*
* 5. Locate the boot program.
*
	MOV	@SCRBUF+>1A,R3	Length
	LI	R13,>D005
	MOV	R3,R3
	JEQ	FAIL
	MOV	@SCRBUF+>24,R15	Track address
	BL	@TRKCYL		-> R2 = cylinder, R6 = head
*
	LI	R0,CMRDUF	Read format of the boot track
	SOC	R6,R0
	LI	R3,6
	LI	R13,>D006
	BL	*R12
	MOV	@SCRBUF+2,R1	Format/sector word for the read
*
	MOV	@SCRBUF+>18,R15	Load point: take it now, the boot program
*				 is long enough to overwrite SCRBUF
	LI	R0,CMREAD	Read the boot program
	SOC	R6,R0
	MOV	@SCRBUF+>1A,R3	Length in bytes
	LI	R4,LOADPT
	LI	R13,>D007
	BL	*R12
*
* 6. Hand over.
*
	LI	R0,>ABC0
	MOV	R14,R1		Controller address
	CLR	R2
	MOVB	R5,R2		Unit select (>0800 for unit 0)
	RSET
	B	*R15
	PAGE
*
* TRKCYL - flat track address in R15 -> R2 = cylinder, R6 = head.
* R10 = heads. Uses R7.
*
TRKCYL	CLR	R6
	MOV	R15,R7
	DIV	R10,R6		R6 = quotient, R7 = remainder
	MOV	R6,R2		Cylinder
	MOV	R7,R6		Head
	B	*R11
*
* DSKCMD - issue a command to the TILINE disk controller.
*   R0 = command | head, R1 = sector/format, R2 = cylinder,
*   R3 = byte count, R4 = buffer, R5 = unit select,
*   R9 <> 0: also wait for the unit's attention bit (seek/restore),
*   R13 = error code to report, R14 = controller address.
* Returns via R11 on success; goes to FAIL on error. Uses R7, R8.
*
DSKCMD	MOV	R14,R7
	CLR	*R7+		W0: clear attention
	MOV	R0,*R7+		W1: command | head
	MOV	R1,*R7+		W2: sector / format
	MOV	R2,*R7+		W3: cylinder
	MOV	R3,*R7+		W4: byte count
	MOV	R4,*R7+		W5: buffer address
	MOV	R5,*R7+		W6: unit select
	CLR	*R7		W7: clear status -> start
DSKWT	MOV	*R7,R8		Wait for done (bit 0 of W7)
	JLT	DSKDON
	JMP	DSKWT
DSKDON	MOV	R9,R9
	JEQ	DSKCHK
	MOV	R5,R8		Attention bit for the unit = select >> 4
	SRL	R8,4
DSKATN	MOV	*R14,R15	W0: attention bits (R15 is free here:
	COC	R8,R15		 only restore waits for attention)
	JNE	DSKATN
DSKCHK	MOV	*R7,R8
	ANDI	R8,ERRMSK
	JNE	FAIL
	B	*R11
	PAGE
*
* FAIL - show R13 on the front panel, FAULT LED on, IDLE.
*
FAIL	MOV	R13,R3
	LI	R12,PNLCRU
	LDCR	R3,8
	SWPB	R3
	LDCR	R3,8
	SBO	11		FAULT LED
	SWPB	R3
FAILLP	IDLE
	JMP	FAILLP
*
* LOAD vector
*
	AORG	>FFFC
	DATA	ROMWP,LOAD
	END
