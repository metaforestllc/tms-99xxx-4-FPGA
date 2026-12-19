# Programming the disk controller

This is a guide for people writing software that drives the module's disk controller: an operating system's driver, a boot loader, a test program. It covers the register set, the two ways the registers are reached, running a command, DMA and interrupts, with examples for both. The RTL specification is `rtl1-core-spec.md` §11.2 (the controller) and §6.9 (the 99115A's platform); where this guide and the specification disagree, the specification wins.

Who decided what: the controller's placement on the CRU under the 99115A is the user's decision 74, the 24-bit buffer address decision 75. The CRU addresses, the byte rules and the boot image format are Claude's design.

## 1. What the controller is

- A register-compatible model of the TI TILINE disk controller (the DS-series moving-head disks) as used by the 990's boot ROMs, V6 Unix and DX10, following sim990 3.6.0's `simdsk.c` where the specification doesn't say otherwise.
- One unit, unit 0. Its storage is an SD card (on the Cmod A7 board) or, in simulation, a sim990 disk image. The geometry (cylinders, heads, sectors per track) comes with the volume.
- Sectors are 288 bytes (144 words). Sectors are addressed by cylinder, head and sector; the flat sector number is (cylinder × heads + head) × sectors per track + sector.
- **That is a legacy requirement (decision 80).** The 990 software (V6 Unix, the 990 boot ROMs and `boot10a`, DX10 and the other TI systems) was written for the TI disks: 288-byte sectors, cylinder-head-sector addresses, the geometry read with store registers, and the end-of-cylinder and sector-out-of-range status. Their disk images (sim990's format) are laid out the same way. A volume made from such an image is a **legacy volume**, and the controller treats it exactly as TI's did.
- **The 99115A has a simpler mode, the block volume** (decision 80): a volume whose header gives 512-byte sectors. The controller then takes a 32-bit block number in W2:W3 and moves whole 512-byte blocks, with no geometry. Section 9 describes it. 99115A software should use block volumes.
- Data moves by DMA to and from **physical** memory, one word at a time, while the CPU keeps running.
- When a command ends it can raise an interrupt, on level 13 unless the device map says otherwise.

## 2. Where the registers are

The eight registers W0–W7 are the same in both placements; only the way to reach them differs.

| Register | 990 personalities (codes 0, 1, 2): memory word | 99115A (code 4): CRU, R12 = | CRU bit address |
|---|---|---|---|
| W0 | >F800 | >9F40 | >4FA0 |
| W1 | >F802 | >9F42 | >4FA1 |
| W2 | >F804 | >9F44 | >4FA2 |
| W3 | >F806 | >9F46 | >4FA3 |
| W4 | >F808 | >9F48 | >4FA4 |
| W5 | >F80A | >9F4A | >4FA5 |
| W6 | >F80C | >9F4C | >4FA6 |
| W7 | >F80E | >9F4E | >4FA7 |

### 2.1 The 990/10A, 990/12 and 990/10: memory words at >F800

- The registers are the words at logical >F800–>F80E with mapping off, or under map file 0: the mapper sends logical >F800–>FFFF to physical >1FF800–>1FFFFF (the TILINE peripheral control space) whatever the map file's limits say.
- Under map files 1 and 2, logical >F800 is mapped like any other address, so a user process doesn't see the controller unless its map puts physical >1FF800 in its space. That is the only protection: the controller doesn't check privilege.
- Any instruction that reads or writes memory works: MOV, MOVB, CLR, SOC and so on. A byte write changes one byte of the register (V6 writes >80 to W7's left byte to acknowledge an interrupt).

### 2.2 The 99115A: parallel CRU words at >9F40

- Under code 4 there is no >F800 window: logical >F800–>FFFF is ordinary RAM (`rtl1-core-spec.md` §6.9), and nothing answers at physical >1FF800.
- The registers are reached with the 99000's **parallel** (bit-parallel) CRU transfers: LDCR and STCR with R12's bit 0 (>8000) set, which every R12 value from >8000 up has. A count of 0 or 9–15 moves a whole word in one transfer; a count of 1–8 moves a byte.
- A word transfer moves the register as it is: the word's bit 0 (the MSB) is the register's bit 0. There is none of the serial CRU's bit-by-bit order.
- **Use word transfers.** A byte STCR returns the register's left byte; a byte LDCR is ignored.
- **Counts 3 and 11 step R12** after the transfer, by 1 or 2. LDCR or STCR with a count of 11 is a word transfer that then moves R12 to the next register, so a sequence of them walks W0, W1, W2 …
- The addresses are privileged (all CRU from >9C00 up): in user mode the transfer is suppressed and the privilege error is taken.

```
* 99115A: read W7 into R0, write R1 to W4
	LI	R12,>9F4E	W7
	STCR	R0,0		a word: R0 = W7
	LI	R12,>9F48	W4
	LDCR	R1,0		W4 = R1
```

## 3. The registers

Bits are numbered TI style, bit 0 the MSB; the masks give the same bits as values.

| Register | Contents |
|---|---|
| W0 | Status and attention. >8000 off line; >0800 end of cylinder (head out of range); >0400 seek incomplete (cylinder out of range); >0020 sector out of range. Attention bits >0080 (unit 0), >0040, >0020, >0010 (units 1–3, never set); attention mask >0008 (unit 0) … >0001. Reset value 0. |
| W1 | Command and head. >0700: the command, below; >0800 transfer inhibit (a read checks the sectors without storing them); >003F the head. |
| W2 | Sector, in the right byte (>00FF). |
| W3 | Cylinder (>07FF). |
| W4 | Byte count. Rounded up to even. |
| W5 | Buffer address, bits 15–0. Rounded up to even. |
| W6 | Unit select and the buffer address's high bits. >0800 unit 0 (>0400, >0200, >0100 select units 1–3, which don't exist). 990 personalities: >001F, address bits 20–16; bits >00E0 are ignored. 99115A: >00FF, address bits 23–16 (decision 75). |
| W7 | Control and completion status. >8000 idle (the controller is ready); >4000 complete; >2000 error; >1000 interrupt enable; >0100 abnormal completion; >0040 data error; >0001 unit error. Reset value >A100. |

Commands (W1 bits 5–7, written as W1 & >0700):

| W1 & >0700 | Command | What it does |
|---|---|---|
| >0000 | store registers | DMA up to 3 words to the buffer: words per track; sectors per track × 256 + overhead / 2; heads × 2048 + cylinders |
| >0100 | write format | completes, no effect |
| >0200 | read data | DMA from the disk to memory, W4 bytes |
| >0300 | write data | DMA from memory to the disk, W4 bytes; a short last sector is filled with zeros |
| >0400 | read unformatted | DMA up to 3 words: head × 2048 + cylinder; >0100 + sector; words per sector |
| >0500 | write unformatted | completes, no effect |
| >0600 | seek | checks the cylinder, no motion; sets the unit's attention bit |
| >0700 | restore | no motion; sets the unit's attention bit |

Writing any of W1–W6 clears W0 (the attention bits and mask with it), as sim990 does for DNOS.

## 4. Running a command

1. Wait until W7 shows idle (>8000). After a reset it does (>A100).
2. Write W1–W6. W0 is cleared by these writes; set the attention mask afterwards if you want attention interrupts.
3. Write W7 with bit 0 (>8000) clear. This starts the command if the controller is idle; with >1000 also set, the end of the command raises an interrupt. A write to W7 with bit 0 set starts nothing.
4. Wait for the end: poll W7 for idle (>8000), or take the interrupt.
5. Check W7: >2000 error. On an error, W0 and W7's low bits say why (section 6).

Don't write W1–W7 while a command runs: the controller has already taken its parameters, and the W7 it posts at the end replaces what you wrote.

## 5. DMA

- **Physical addresses.** The buffer address in W5 and W6 is physical; the mapper is not involved. Software that thinks in logical addresses must translate them first, as V6's `dskslot` does with its map. In the 99115A with mapper "none", physical is logical: W6's address bits are 0 for a buffer in the 64K.
- **Address width.** The 990 personalities have a 21-bit physical address (W6 >001F). The 99115A's buffer address is 24 bits (W6 >00FF, decision 75), but this RTL's physical space is 21 bits, so addresses with bits 23–21 not 0 have no memory behind them.
- **No memory, no error** (decision 75). A memory access has no acknowledge, so the controller can't tell whether memory answered. A read from the disk into a buffer with no memory behind it loses the data; a write to the disk from one sends zeros. The command still completes normally. Knowing the active physical address space is the programmer's job.
- **Long transfers** continue across sector, head and cylinder boundaries in the flat order. A count that ends inside a sector stops there; on a write the rest of that sector is filled with zeros.
- **The CPU keeps running.** The memory system takes DMA before the CPU, one access at a time. The workspace cache stays correct when DMA writes over registers.
- **The BIOS overlay** (while the BIOS runs) is seen by the CPU only; DMA always reaches RAM.

## 6. Completion, errors and interrupts

| End | W0 | W7 |
|---|---|---|
| Normal | attention bits if seek or restore | what was written \| >C000 (complete, idle), with the interrupt enable (>1000) cleared |
| Unit not 0, or no volume (no card) | \| >8000 off line | \| >A001 (idle, error, unit error); not complete |
| Cylinder out of range | \| >0400 | \| >E001 (idle, complete, error, unit error) |
| Head out of range | \| >0800 | \| >E000 |
| Sector out of range | \| >0020 | \| >E000 |
| Card error during the transfer | | error and data error (>2040) added; the transfer stops at that sector |

- **Interrupt** (level 13 by default; the device map's disk level can move it): the request is a level, high while (a) the command ended and its W7 had the interrupt enable set, or (b) an attention bit in W0 is set with its mask bit set.
- **Acknowledging:** any write to W7 clears request (a). In memory placement a byte write of >80 to W7's left byte is enough (V6). On the CRU, byte writes are ignored, so write the whole word: >8000 is safe (bit 0 set: no new command), but it replaces W7's status bits, so read W7 first. Clear an attention request by clearing its mask bit in W0.
- **Reset and RSET** put W0 = 0 and W7 = >A100.

## 7. Examples

All read one sector, cylinder 100, head 1, sector 5, to physical >012340, and poll.

### 7.1 990/10A, memory placement

```
DSK	EQU	>F800
RDSEC	LI	R1,DSK
WT0	MOV	@14(R1),R0	W7: wait for idle
	JLT	GO		bit 0 set: idle
	JMP	WT0
GO	CLR	*R1+		W0
	LI	R0,>0201	W1: read data, head 1
	MOV	R0,*R1+
	LI	R0,5		W2: sector 5
	MOV	R0,*R1+
	LI	R0,100		W3: cylinder 100
	MOV	R0,*R1+
	LI	R0,288		W4: one sector
	MOV	R0,*R1+
	LI	R0,>2340	W5: address bits 15-0
	MOV	R0,*R1+
	LI	R0,>0801	W6: unit 0, address bits 20-16 = >01
	MOV	R0,*R1+
	CLR	*R1		W7: start, no interrupt
WT1	MOV	*R1,R0
	JLT	DONE
	JMP	WT1
DONE	ANDI	R0,>2000	error?
	JNE	ERROR
```

Under an operating system with mapping on, run this with map file 0 (or put physical >1FF800 in the map) so that >F800 reaches the controller.

### 7.2 99115A, CRU placement

```
DSKC	EQU	>9F40		W0
RDSEC	LI	R12,DSKC+14	W7
WT0	STCR	R0,0		wait for idle
	JLT	GO
	JMP	WT0
GO	LI	R12,DSKC	W0, then W1 ... W7: count 11 steps R12 by 2
	LI	R2,CMD
	LDCR	*R2+,11		W0
	LDCR	*R2+,11		W1
	LDCR	*R2+,11		W2
	LDCR	*R2+,11		W3
	LDCR	*R2+,11		W4
	LDCR	*R2+,11		W5
	LDCR	*R2+,11		W6
	LDCR	*R2+,11		W7 = 0: start
	LI	R12,DSKC+14
WT1	STCR	R0,0
	JLT	DONE
	JMP	WT1
DONE	ANDI	R0,>2000
	JNE	ERROR
	...
CMD	DATA	>0000,>0201,5,100,288,>2340,>0801,>0000
```

W6 = >0801 gives the same buffer as in 7.1; for a buffer at physical >A12340 it would be >08A1 (and in this RTL that address has no memory).

### 7.3 99115A, interrupt on completion

Start the command with W7 = >1000 instead of 0 (the last word of `CMD`), set level 13's vector (>0034, >0036) and unmask it, and let the handler acknowledge:

```
LVL13	LI	R12,>9F4E	W7
	STCR	@DSTAT,0	keep the completion status
	LI	R1,>8000	acknowledge: a word write, bit 0 set
	LDCR	R1,0
	RTWP
```

## 8. Booting the 99115A from the disk or the flash

Under code 4 the BIOS loads the boot entry's device into RAM before the restart (decision 74; `rtl1-core-spec.md` §6.9, §10.8):

| Device | What the BIOS does |
|---|---|
| 1, SD card | reads the boot image from sector 0 on (cylinder 0, head 0, sector 0, then the flat order) by DMA; from block 0 on, 512 bytes a block, on a block volume (section 9) |
| 2, flash image | reads the boot image from the configuration flash at >3C0000 |
| 3, boot ROM | copies the resident boot ROM's 512 words to RAM >FC00 (with their own LOAD vector) |

A **boot image** is loaded whole, header included, at its load address. Header:

| Word | Contents |
|---|---|
| 0 | >9915 |
| 1 | load address (even) |
| 2 | length in words, the header included (at least 5) |
| 3 | WP |
| 4 | PC |

**With a Macrostore section** (decision 78; the format is Claude's design): magic >9916 instead of >9915, and two more header words:

| Word | Contents |
|---|---|
| 5 | Macrostore address of the section (even; normally >0800, the entry table) |
| 6 | length of the section in words (0 allowed) |

Word 2 still counts the header and the image's own words (at least 7). The section's words follow them in the file, are loaded after them in RAM (so the whole, image and section, must keep to the rules below), and the BIOS sends them through the Macrostore load port (CRU >7F00 address, >7F20 data; `rtl1-core-spec.md` §6.10) before the restart. Words beyond the build's Macrostore RAM (8 KB, >0000–>1FFE) are dropped. The BIOS loads the section whatever the entry's MID mode; only with MID mode 1 does a MID opcode reach it. A device 3 entry (the boot ROM) has no header and no section; a boot ROM program can fill Macrostore itself through the port. Example: `sw/board/hello99ms.asm`.

The BIOS puts the WP and PC at >FFFC and >FFFE, so the restart enters the image with them, under code 4 with mapping off and the setup fields of the entry. The image may not touch >0100–>0FFF (the BIOS's own RAM, in use while it loads) or >D000–>F7FF (hidden by the BIOS overlay while it loads; decision 97); the BIOS refuses an image that does, or has the wrong magic, and goes on to the next entry. A boot image on the disk usually loads the rest of its system itself, through the controller as in section 7.2.

`sw/board/hello99.asm` is a small example: it loads at >2000, prints a line on the console and stops. The BIOS tests in `sim/bios_rtl.py` boot it from a disk image (`x99d`) and from the flash model (`x99f`); `x99m` and `x99mf` do the same with `sw/board/hello99ms.asm`, whose Macrostore section supplies the routine for a MID opcode it runs.

**Making and placing an image: `tools/bootimg.py`.**

```
tools/bootimg.py make  sw/board/hello99ms.asm hello.img   # assemble (asm990 -m 12) or convert a .obj
tools/bootimg.py check hello.img                          # the BIOS's checks, and what the header says
tools/bootimg.py disk  hello.img hello.dsk                # a new block volume, 2048 blocks (--blocks N)
tools/bootimg.py disk  hello.img v6.dsk --into            # into an existing disk image, sector or block 0 on
tools/bootimg.py flash hello.img hello.bin                # the bytes for the flash at >3C0000
```

- `make` takes the image's words from the object file: the lowest address must hold the header, whose load address must be that address, and no word may lie past the length the header gives. The source needs only `AORG`.
- `check`, and every other command, refuse what the BIOS refuses: a wrong magic, a short length, an odd load or Macrostore address, an image that reaches >0100–>0FFF or >D000–>F7FF, or runs past >FFFF.
- `disk` writes a sim990-format disk image file (a block volume by default, a legacy volume with `--model DS31` and the other `sim/mkdisk.py` models). `tools/sdimg.py write` puts it on a card.
- `flash` writes the bytes; `board/cmoda7/build.sh flashimg hello.bin` writes them to the configuration flash at >3C0000 through Vivado, erasing only the sectors the image covers: the bitstream and the BIOS settings at >3FE000 stay as they are. It is a flash write; do it only when needed.
- The BIOS tests in `sim/bios_rtl.py` boot images and disks the tool made; `make bootimg` (in `sim/`) tests the tool itself.

## 9. Block volumes (decision 80)

A block volume is a volume whose header (the first block of the volume on the card, decision 53) gives 512 as the sector length. The controller works the same as for a legacy volume except:

| Register | On a block volume |
|---|---|
| W1 | the command and transfer inhibit as before; the head field is ignored |
| W2 | block number, bits 31–16 |
| W3 | block number, bits 15–0 |
| W4 | byte count, as before; a transfer longer than 512 bytes continues with the next block |

- Each block moves whole, 256 words. A write whose count ends inside a block fills the rest of that block with zeros, as on a legacy volume.
- There are no cylinder, head or sector checks, and W0 gets none of their bits. Reading or writing past the end of the card ends with W7 error and data error.
- Seek and restore complete and set the attention bit. Store registers and read unformatted report 512-byte sectors.
- Nothing selects the mode but the volume header: the same registers, in the same places (§2), on either kind of volume. The BIOS reads a 99115A boot image from block 0 on with the same commands as before (section 8).

Reading 1024 bytes from block 40 into physical >012000 on the 99115A:

```
	LI	R12,>9F42	W1
	LI	R0,>0200	read data
	LDCR	R0,11		W1, R12 to W2
	CLR	R0
	LDCR	R0,11		W2: block number bits 31-16
	LI	R0,40
	LDCR	R0,11		W3: block number bits 15-0
	LI	R0,1024
	LDCR	R0,11		W4
	LI	R0,>2000
	LDCR	R0,11		W5: address bits 15-0
	LI	R0,>0801
	LDCR	R0,11		W6: unit 0, address bits 23-16 = >01
	CLR	R0
	LDCR	R0,0		W7: start, no interrupt
WAIT	STCR	R0,0		W7
	MOV	R0,R0
	JGT	WAIT		idle (>8000) not yet set
	JEQ	WAIT
```
