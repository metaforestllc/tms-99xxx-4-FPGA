# The first BIOS

The BIOS that a hard reset starts on the board (decision 64 step 2). Hardware and behaviour: `docs/rtl1-core-spec.md` §10.8; how it fits the boot design: `docs/boot-sequence.md`, "Personalities and the BIOS". The design is Claude's.

| File | What |
|---|---|
| `bios.asm` | The BIOS, asm990 (`-m 10A`), for the overlay at >D000–>F7FF and >FC00–>FFFF (decision 97) |
| `mkbios.py` | Object file to the overlay image `bios.hex` (3,584 words, `$readmemh`); fails if anything lands in >F800–>FBFF, the device window |

Build: `tools/setup-toolchain.sh` makes `bios.hex`, as does every `board/cmoda7/build.sh` build, and `sim/Makefile` makes its own copy in `sim/build/bios/`.

To try the setup screens by hand: `tools/biosui.py` runs the BIOS in sim990 on your terminal (Ctrl-C, then `q` and return, to quit). Only the console works there: no settings flash (both preset blocks empty, S fails), no personalities, nothing to boot, and the key that stops the countdown is swallowed by sim990's 9902, so press a second one.

Tests: `make -C sim bios-tests` runs the BIOS on the core testbench with the flash model: defaults, a setup session that saves to block A, then B, loads each and views A, the bare-return page, backspace and rejected answers (`keys`), and a restart from the saved settings. `make -C sim top-bios` boots V6 to "Year:" through the BIOS on the system top.

## On the console

At power-up:

```
                                TMS-99xxx BIOS 0.5
                Copyright (C) 2026 Metaforest, all rights reserved.

Current Core ID >3C1C
Supported personalities: 990/10A  990/12   990/10   99115A

Preset blocks: A used at power-up; B backup
Boot delay: 5 s

 #   Personality Boot from     Device map
 1   990/10A     SD card       standard
 2   990/12      SD card       standard
 3   -
 4   -
Any key for setup ...
Boot 1: 990/10A  from the SD card
```

The setup page (the layout is the user's drawing, decision 98):

```
SETUP
At power-up the BIOS waits the boot delay for a key, then boots the first
preset it can boot. It tries 1 to 4. A change here lasts until the next reset
unless saved to a block.

Preset blocks: A used at power-up; B backup
Shown below: block A (save 5)
Boot delay: 5 s

 #   Personality Boot from     Device map
 1   990/10A     SD card       standard
 2   990/12      SD card       standard
 3   -
 4   -

 1-4 edit preset     B boot preset now     D boot delay
 S save to block     L load block          V view block
 R restore defaults  H help                Return: refresh page
Cmd?:
```

The four boot entries are **presets** and the two settings copies in the flash are **preset blocks** A and B (decision 98; BIOS 0.4 called them entries and slots). Power-up uses the block with the newest save; the other is the backup.

A key during the dots enters setup; a bare return there also prints the banner page again (at the user's request, 2026-12-15).

In setup every answer ends with a return, a command key included (decision 93): backspace or DEL erases, a bare return keeps the value shown (or, at the command prompt, prints the page again), and a wrong answer prints `?` and asks again. Console lines fit 80 columns.

Every screen explains its choices and what they mean for the software booted, and shows the value now in brackets (decision 97).

| Command (then return) | Does |
|---|---|

| 1–4 | edit that preset: personality (0 990/10A, 1 990/12, 2 990/10, 4 99115A), device (0 none, 1 SD card; for personality 4 also 2 flash image, 3 boot ROM), the device map for the setup register >7FA0 as a numbered list of its fields with their values (1 console, 9902 at >1700 or EIA at >0000; 2, 3, 4 the console, disk and line clock interrupt levels, 0 off; 5 back to the personality's default; decision 95), a number to change one, CR when done; for personality 4 also the MID mode (0 trap, 1 Macrostore first), the mapper (a numbered list: 0 10A, 1 99000-style, a TIM99610, decision 81, 2 none) and its options (a numbered list, below), the 99115A setup fields at >7F40 (decision 73) |
| D | boot delay, 0–9 seconds (0 boots without waiting; 5 by default, decision 93) |
| S | save the settings shown to block A or B (asks which); power-up uses the newest save (decision 97) |
| L | load block A or B into the settings shown |
| V | view block A or B without loading it |
| R | restore the built-in defaults (not saved until S) |
| H | help: what each personality boots, the device map for DX10 and DNOS, how the preset blocks work |
| B | boot: asks which preset, 1–4 (decision 95); a bare return boots the first preset with a device whose personality this build accepts, as the countdown does |
| CR | the banner page and the setup page again, for a terminal opened after the BIOS started |

## Notes

- Each preset's 99115A setup value is a byte of the record (bytes 24–27, which older records leave at 0, the defaults). The list shows it for a personality 4 preset on a second line, `MID opcodes: trap; mapper: none; options: none`; the boot writes it to >7F40 after the personality code, whose write resets the field. The options are asked for after the mapper as numerals for the options to turn on (decisions 83, 85, 93: 1 protection, 2 I/D separation, 3 LDS/LDD to the instruction space, 4 mapped supervisor, all four for mapper 1; 5 restartable faults, either mapper; `0` alone for none), shown first as a list with the ones now on, and listed as `options: 1 5`. They are bits 4–7 of the byte, and bit 3 for the restartable faults; the boot writes >7F40 bits 0–8 (LDCR 9: bits 0–2, bits 4–7, bit 8 from the byte's bit 3, and bit 3, the Macrostore lock, always 0), so the options act at once and a preset without them turns them off.
- A personality 4 preset (decision 74) is loaded by the BIOS before the hand-over, as the 99115A has no >F800 window and takes its LOAD vector from RAM: device 1 reads a boot image from the SD card's sector 0 on, device 2 one from the flash at >3C0000, device 3 copies the resident boot ROM to RAM >FC00. A boot image has a 5-word header (>9915, load address, length in words, WP, PC), or with magic >9916 two more words, a Macrostore address and length, whose section the BIOS sends through the load port at >7F00/>7F20 before the hand-over (decision 78); it may not touch >0100–>0FFF or >D000–>F7FF (decision 97); the BIOS writes its WP and PC to >FFFC. Format and rules: `docs/disk-programming.md` §8; example `sw/board/hello99.asm`. A refused image prints `no boot image`, a failed read `disk error`, and the next preset is tried.
- Settings live at flash >3FE000 (block A) and >3FF000 (block B), far above the bitstream. A save erases one 4 KB sector and programs 44 bytes; its save number is one more than the larger of the two blocks'.
- R0 can't be an index register on the 990: `@TABLE(R0)` assembles as `@TABLE`.
- `STCR` with a count of 8 or less puts the byte in the register's left half: the flash status's WIP bit is then bit 7, which `SLA R0,8` pushes out into carry, not into the sign.
- MOV sets the status bits, so a routine that returns a result in EQ restores R11 from the stack before its last compare.
