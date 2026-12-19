# Resource usage

FPGA resources used by the builds, by module, kept current as work proceeds. The alternate platform is an Efinix Trion T35F256 with the x12 build, FPU included (decision 86, 2026-12-17); before that the user weighed a T20 in the same BGA256 (2026-12-16), and the T20 sections below are kept as the record. The numbers are Vivado's, on the Cmod A7's Artix-7 35T, after routing (`board/cmoda7/build/<step>/util_hier.rpt`). The T20 estimates are Claude's and need an Efinity synthesis run to be trusted.

## The T35 (decision 86)

From Efinix's T35 product page and data sheet (DST35 v3.6): 31,680 logic elements, 1,475 Kbit of embedded memory in 288 blocks, 120 multipliers (family figures; the data sheet's package table for the F256 was not checked). The T35F256 is the same 256-ball BGA as the T20F256.

`tools/efx_synth.sh <dir> [10a|x12|x12nf] [device]` defaults to the T35F256. Synthesis maps the design the same on the T35 as on the T20 (the same LUT4, ADD, FF, RAM and multiplier counts), so only the share changes:

| Build | ADD | LUT4 | LEs | Of the T35 | FFs | RAM blocks | Multipliers |
|---|---|---|---|---|---|---|---|
| x12, FPU included (2026-12-17, after decision 83) | 1,676 | 22,494 | 24,170 | 76 % | 5,174 | 38 | 5 |
| 10A | 503 | 8,166 | 8,669 | 27 % | 2,977 | 22 | 4 |
| x12, after decision 85 (2026-12-17) | 1,676 | 23,640 | 25,316 | 80 % | 5,585 | 38 | 5 |
| 10A, after decision 85 | 503 | 8,107 | 8,610 | 27 % | 2,977 | 22 | 4 |
| x12, after decision 88 (2026-12-18) | 1,819 | 26,150 | 27,969 | 88 % | 5,952 | 38 | 5 |
| x12, ROM path merged into `fpu` (2026-12-18) | 1,761 | 25,763 | 27,524 | 87 % | 5,716 | 38 | 5 |
| x12, ROM path removed (decision 89, 2026-12-18) | 1,676 | 23,640 | 25,316 | 80 % | 5,585 | 38 | 5 |
| x12, decision 90: the 99110A path in `fpu` (2026-12-18) | 1,761 | 25,826 | 27,587 | 87 % | 5,707 | 38 | 5 |

Decision 85 added 1,146 LEs and 411 FFs to the x12: the mapper's supervisor set went from 1,146 LUT4 / 795 FFs to 1,805 / 1,020, the core from 16,174 / 2,335 to 16,492 / 2,518 (the undo log, 4 × 32 bits, and the saved WP and ST), crusys by 25 LUT4. The 10A build has none of it (the restart logic sits under `ISA12`, the supervisor set under the TIM99610).

Decision 88 (the 99110A ROM's floating point, `fpu99.v`) added 2,653 LEs and 367 FFs to the x12. `fpu99` itself is 1,866 LUT4, 143 ADD and 311 FFs. The core with its submodules went from 16,492 to 19,215 LUT4 (+2,723); after `fpu99`, about 860 remain, which is the second unit's operand and result multiplexers, the CR and status changes, and run variation (about ±200). `fpu` is unchanged at 3,138 LUT4. The x12 now leaves 12 % of the T35. Merging `fpu99` into `fpu` (spec §17.48, at the user's request) saved 445 LEs (387 LUT4, 58 ADD) and 236 FFs; the x12 is 27,524 LEs, 87 % of the T35. `fpu` is now 5,196 LUT4, 446 ADD, 642 FFs, against 5,004 / 504 / 868 for the two units; the rest of the saving is the core's output and status multiplexers. Most of `fpu99`'s size was its own align, add, normalize and DR correction datapaths, which the 990/12 path cannot share because the two round and normalize differently, and on Efinix a shared register saves no LE.

Decision 89 removed the ROM path: the x12 is back to 25,316 LEs (80 % of the T35), the same as after decision 85; `fpu` is 3,196 LUT4, 361 ADD, 557 FFs. Decision 90 put the path back in the merged form, with MR's multiply at 24 steps and DR's correction at 16: 27,587 LEs, 87 % of the T35; `fpu` is 5,243 LUT4, 446 ADD, 641 FFs.

Place and route waits for a T35 board design.

## The T20

From Efinix's T20 data sheet (DST20) and distributor listings:

| Resource | T20 |
|---|---|
| Logic elements (a 4-input LUT and a flip-flop each) | 19,728 |
| Embedded memory | 204 blocks of 5 Kbit, 1,044 Kbit |
| Multipliers | 36, 18 × 18 |
| Global clocks | 16 |
| I/O, BGA256 | 195 (distributor figure, to check against the package table) |

The Artix-7 has 6-input LUTs and the T20 4-input ones. A LUT6 design usually needs 1.3 to 2 times as many LUT4s, and more where there are wide multiplexers (the core's register and operand selects, the F7/F8 muxes below). That ratio is a rule of thumb, not a measurement.

## Builds, 2026-12-16

| Build | LUTs | of which LUT RAM | FFs | Block RAM | DSP | Clock |
|---|---|---|---|---|---|---|
| Normal, 990/10A only (`build.sh`, `120mhz`) | 5,387 | 236 | 3,062 | 2 × RAMB36 + 1 × RAMB18 | 4 | 120 MHz |
| x12: /10A, /12, /10, 99115A (`80mhz_t99`, as x12 with another boot ROM) | 13,342 | 236 | 4,655 | the same | 4 | 80 MHz |
| x12 with the disk on the CRU (decisions 74, 75; `80mhz_x12`) | 13,269 | 236 | 4,668 | the same | 4 | 80 MHz, slack +0.381 ns |
| x12 after decision 88, the board build again (2026-12-18; `80mhz_x12`) | 15,176 | 104 | — | the same | — | 80 MHz, slack +0.667 ns |
| x12, decision 90 (2026-12-18; `80mhz_x12`, in the flash, decision 91) | 15,006 | — | — | the same | — | 80 MHz, slack +0.143 ns |
| x12, 100 MHz changes (2026-12-18; `100mhz_x12`, spec §17.48) | 15,098 | — | — | the same | — | 100 MHz, slack +0.018 ns, hold +0.042 ns |

Decisions 74 and 75 cost little: crusys grew by 57 LUTs and 21 FFs (the disk's register port), disk by 6 FFs; memsys came out 118 LUTs smaller after the decode changed, so the build is 73 LUTs smaller than the t99 build (placement varies by tens of LUTs between runs).

By module (LUTs / FFs, before decisions 74 and 75):

| Module | 10A build | x12 build | Notes |
|---|---|---|---|
| core, without the FPU | 1,944 / 555 | 7,375 / 1,578 | the /12 and 99115A instructions: about 5,400 LUTs |
| FPU (`fpu`) | — | 2,151 / 562 | /12 and 99115A floating point |
| muldiv | 333 / 100 | 322 / 100 | 1 DSP |
| alu, jcond | 237 / 0 | 237 / 0 | |
| memsys (with `sram16`) | 679 / 415 | 775 / 420 | the boot ROM and BIOS ROM block RAM; 104 LUT RAM (workspace cache) |
| sdbus (4-bit SD) | 932 / 570 | 907 / 568 | 132 LUT RAM (sector buffer) |
| crusys | 487 / 141 | 526 / 146 | |
| disk | 366 / 356 | 363 / 356 | 3 DSPs (the sector number) |
| mapper | 95 / 325 | 170 / 325 | |
| console (9902, EIA) | 230 / 192 | 247 / 192 | |
| con_uart | 92 / 130 | 94 / 130 | 1 RAMB18 |
| board wrapper, others | about 230 | about 240 | |

Memory is not a concern: the ROMs, caches and buffers are under 100 Kbit, about a tenth of the T20's. The `bram` build's 192 KB of block-RAM main memory (1.5 Mbit) would not fit; the module uses external SRAM anyway.

## Efinity synthesis for the T20, 2026-12-16

`tools/efx_synth.sh <dir> [10a|x12]` runs Efinity 2026.1's `efx_map` on `tms99k_top` for the T20F256: synthesis only, with no place and route, so no timing and no final packing. The board wrapper is left out, because it holds the Xilinx MMCM and STARTUPE2. The core's pins stay as top-level ports, so nothing is pruned.

| Build | LUT4 | Adder cells | FFs | 5 Kbit RAM | Multipliers |
|---|---|---|---|---|---|
| 990/10A only | 8,005 | 497 | 2,930 | 22 of 204 | 4 of 36 |
| x12 (`ISA12=1 PERS_OK=23`) | 20,037 | 2,011 | 4,483 | 22 of 204 | 4 of 36 |
| 990/10A, before the sdbus fix | 10,152 | 497 | 5,235 | 22 of 204 | 4 of 36 |
| x12, before the sdbus fix | 22,323 | 2,011 | 6,815 | 22 of 204 | 4 of 36 |

On a Trion, a logic element holds one LUT4 or one adder bit, with one flip-flop. So LUT4s plus adder cells is a floor on the LE count; place and route can only add to it.

| Build | LEs, at least | Of the T20's 19,728 |
|---|---|---|
| 990/10A only | 8,502 | 43 % |
| x12 | 22,048 | 112 % |

By module (LUT4 / FFs; the x12 build, with the 10A build where they differ; before the sdbus fix, except the sdbus row):

| Module | x12 | 10A | Vivado x12, LUT6 / FF |
|---|---|---|---|
| core, without the FPU | 11,767 / 1,653 | 3,038 / 558 | 7,360 / 1,569 |
| FPU | 3,063 / 557 | — | 2,148 / 562 |
| muldiv | 266 / 100 | 282 / 100 | 329 / 100 |
| sdbus | 1,442 / 571 (before the fix 3,602 / 2,874) | 1,424 / 571 | 912 / 568 |
| crusys | 1,136 / 183 | 1,070 / 152 | 583 / 167 |
| memsys with sram16 | 821 / 413 | 814 / 416 | 657 / 415 |
| disk | 608 / 386 | 600 / 386 | 362 / 362 |
| mapper | 497 / 325 | 233 / 325 | 170 / 325 |
| console | 314 / 192 | 312 / 192 | 245 / 192 |
| con_uart | 151 / 131 | 153 / 131 | 94 / 130 |

What this shows (Claude's reading):

- **The sdbus sector buffer** (`dbuf`, 144 × 16, `sdbus.v`) had a combinational read for the data engine besides the block port's registered one. The Trion has no LUT RAM and its RAM blocks read only on a clock edge, so Efinity kept one block for the registered read and built a second copy of the buffer in about 2,300 flip-flops for the other. Fixed 2026-12-16: one registered read port shared by both (the engine moves only on card-clock edges, so the read has time), and one more clock before the block port's word. That saved 2,150 LUT4s and 2,300 FFs in every build, with no effect on the Artix-7 builds' function.
- **The x12 core** is 11,767 LUT4s without the FPU, 1.6 times its Vivado LUT6 count; the FPU is 1.4 times. Together they are 61 % of the T20 on their own. That is the part to bring down for all four personalities to fit, or a T20 image leaves some out (`ISA12`, `PERS_OK`).
- **Memory and multipliers** are not a concern: 22 of 204 RAM blocks and 4 of 36 multipliers.
- Place and route would add LEs for routing and packing, and give the clock rate. It needs an Efinity project with the T20 pinout and the interface designer, which can wait for a T20 board design.

## Cost of the 990/12 and 99115A instruction groups, 2026-12-16

Efinity synthesis of the x12 build (after the sdbus fix) with one instruction group at a time removed from the core's decoder (`x12dec`), with `x12op`'s output filtered so the removed codes cannot appear. Run variation is about ±200 LEs, so the small rows are noise.

| Group removed | LEs saved | Instructions |
|---|---|---|
| Multiple-precision arithmetic | 1,823 | AM SM ANDM ORM XORM SWPM CNTO LTO RTO NRM SLAM SRAM |
| FPU decode | 1,262 | AR..STD, CRI..CED, CR: only part of the FPU; see below |
| Field and decimal | 1,196 | EP IOF INSF XV XF BDC DBC |
| Strings | 1,152 | CS SEQB MOVS MVSR MVSK POPS PSHS SNEB CRC TS |
| Bit tests | 139 | TMB TCMB TSMB |
| List searches | 99 | SLSL SLSP |
| 99115A MM | about 0 | MM |
| Simple | about 0 | STPC LIM BLSK MOVA EINT DINT SRJ ARJ |
| All of them | 6,255 | |

A group's row counts only its own logic: what the groups share stays until all are gone. Leaving out the /12 states (`core12.vh`) as well gives 9,536 LEs. Split of the x12's 22,048 (Claude's reading):

| Part | LEs |
|---|---|
| The 10A build | 8,502 |
| What `ISA12` adds outside the /12 states (99115A rules, personalities, decoder) | about 1,030 |
| The groups, removed together | 6,255 |
| Shared /12 machinery: the states, the 128-bit `mba`, `mbb`, `mmask`, `mbcd` and their load and store loops, the string engine's registers | about 4,050 |
| The rest of the FPU (still there with its decode removed) | about 2,200 |

## Trims, 2026-12-16

| Change | x12 LEs, at least | Of the T20 |
|---|---|---|
| After the sdbus fix | 22,048 | 112 % |
| One add/subtract unit for AM, SM and the BDC/DBC negations (spec §17.34) | 21,552 | 109 % |
| The same without the FPU (`FPU = 0`, step `x12nf`; spec §17.35) | 18,211 | 92 % |
| 16-bit word step for AM SM ANDM ORM XORM, SWPM's comparison, the BDC/DBC negations (spec §17.36) | 20,992 | 106 % |
| The same without the FPU (`x12nf`) | 17,144 | 87 % |
| BDC one digit per clock (spec §17.37) | 20,705 | 105 % |
| The same without the FPU (`x12nf`) | 17,058 | 86 % |
| Macrostore, 8 KB RAM (spec §17.38) | 22,541 | 114 % |
| The same without the FPU (`x12nf`) | 19,163 | 97 % |
| Block volumes and the TIM99610 mapper (decisions 80, 81; spec §17.40, §17.42), 2026-12-17 | 23,439 | 119 % |
| The same without the FPU (`x12nf`) | 19,314 | 98 % |
| TIM99610 protection and I/D separation (decision 83; spec §17.45), 2026-12-17 | 24,170 | 123 % |
| The same without the FPU (`x12nf`) | 21,288 | 108 % |

The 2026-12-17 run, by module (x12, LUT4 / FFs, against the table above): the mapper went from 497 / 325 to 793 / 517, which is the 16 × 12-bit TIM99610 page registers and their read and translate multiplexers; disk from 608 / 386 to 724 / 427 for the block number and block mode. sdbus is unchanged at 1,408 / 572: the 256-word buffer still fits in one RAM block. The 10A build is 8,811 LEs (45 %); it has no block mode or 610 mapper, so the change from the old 8,502 comes from earlier work. The x12 rose 898 LEs and the x12nf 151; the module changes account for about 450, and the rest is within run variation (about ±200) plus differences in how the FPU build packs.

The decision 83 run (2026-12-17; x12 1,676 ADD and 22,494 LUT4, x12nf 1,315 and 19,973, 10A 503 and 8,166, 8,669 LEs, 44 %): the mapper went from 793 / 517 to 1,146 / 795 (x12, LUT4 / FFs), which is the second set of 16 registers, bits 0–1 kept in every register, the fault registers and the wider readback multiplexer. crusys is 1,349 / 207. The x12 rose 731 LEs, about half of it in the mapper. The x12nf rose 1,974; its mapper is 1,635 LUT4 (it packs differently without the FPU) and its core 13,164. The x12nf no longer fits the T20 (108 %); the T20 is a reference water line only, so nothing is trimmed for it.

## To do

- Efinity place and route for the T20, once there is a T20 pinout (above).
- If the T20 is chosen: the 16-bit multiple-precision engine, then BDC one digit a clock; the FPU-less image is the fallback.
- Update these tables with each build.
