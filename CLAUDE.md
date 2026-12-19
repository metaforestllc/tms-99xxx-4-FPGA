# TMS99105A in an FPGA

A modern FPGA implementation of the TI TMS99105A **without the multiplexed TMS99000 pinout**, with features that reduce the cost of the memory-to-memory architecture and improve the CRU I/O architecture. The core leans into **990 behaviour and binary compatibility** (990/10A first), with a metaregister for features where the 990 and the 99000 conflict.

This repo was exported on 2026-12-11 from the claude.ai Project "TMS99105A in a FPGA". The design docs in `docs/` are the project's working record; keep them up to date as work proceeds here.

## Where things are

| Path | What |
|---|---|
| `docs/design-decision-log.md` | **Read first.** Numbered user decisions (1–97), Claude's unconfirmed proposals, superseded items, open questions. Decisions win over every other doc. |
| `docs/rtl1-core-spec.md` | **Current work item:** specification for the first RTL (990/10A personality, 990 segment mapper, V6 Unix target, Icarus Verilog). Milestones M1–M4 and order of work in §1 and §14. |
| `docs/tomorrow.md` | Deferred items. Park things here rather than raising them now. |
| `docs/external-bus.md` | 64-pin module pinout, bus semantics and timing (99000 rules, non-multiplexed), HOLD/snoop, sidecar SRAM |
| `docs/compatibility-modes.md` | 990 vs 99000 conflicts, CRU rules, metaregister placement (CRU >7FE0) and reset behaviour |
| `docs/boot-sequence.md` | BIOS-style boot firmware (stage 0/1, settings, boot order, platform ROMs) |
| `docs/first-target-platform.md`, `docs/v6-boot-contract.md` | The 990/10A + V6 Unix target and what the boot path must provide |
| `docs/other-os-support.md` | What DX10, DNOS, TX990 and the floppy systems need beyond V6 (Claude's findings from sim990) |
| `docs/disk-programming.md` | How software drives the disk controller: registers, memory placement (>F800) and CRU placement (99115A, >9F40), DMA, interrupts, examples, the 99115A boot image |
| `docs/resource-usage.md` | FPGA resources by build and module, measured against the alternate platform, a Trion T35F256 (decision 86; the T20 before it) |
| `docs/sim990-reference-model.md` | sim990 3.6.0 as the executable reference, its known differences (privilege violations) |
| `docs/990-family-reference-findings.md`, `docs/tms99000-flowchart-decisions.md`, `docs/lds-ldd-hardware-design-note.md`, `docs/macrostore.md`, `docs/tms99105a-consolidated-design-plan.md` | Background findings and earlier plans (the decision log overrides them where they conflict) |
| `docs/mid-development.md` | A worked example of decision 87: a MID instruction (CRC16) proved in main memory, then loaded into Macrostore; also checks decision 85. `sw/board/middev.asm`, BIOS scenario `x99v` |
| `docs/mapper99.md` | Design note for the 99115A's 99000-style mapper (setup field mapper 1): a TIM99610 inside the core; open questions for the user |
| `docs/99110a-macrorom.md`, `docs/macrorom.bin`, `docs/macrorom.txt` | The 99110A's Macrostore ROM (binary and disassembly) and Claude's reading of it: what the 99115A personality must do in hardware |
| `boot10a/` | Our 990/10A boot ROM (asm990), ROM converter, V6 patch, sim990 test drivers. See `boot10a/README.md`. |
| `bios/` | The first BIOS (asm990): setup menu, boot entries with a personality, settings in the SPI flash; runs from the BIOS overlay after a hard reset. See `bios/README.md`. |
| `sim990-tests/` | `privtest.asm` privilege-violation probe and its runner |
| `reference/` | Scans from the TMS99105A data manual: Figure 4 flowchart pages, timing figures 10–30, privileged-mode textbook pages. Local only: TI material is kept out of git (`.gitignore`) |
| `rtl/` | RTL 1 (Verilog-2001); module list and status in `docs/rtl1-core-spec.md` §3 and §17 |
| `tb/`, `sw/core/`, `sw/rtl/` | Testbench and models, unit tests, test programs (sim990-compared and RTL-only) |
| `sim/` | Makefile and test runners. **`sim/README.md`: how to run the tests** |
| `board/cmoda7/` | Cmod A7 board build (decision 55: Vivado 2022.2 here, `~/settings64.sh`): wrapper, XDC, build and program scripts, netlist simulation. See its `README.md` |
| `tools/sdimg.py` | SD host tool: writes a sim990 disk image onto a raw SD card in the board's layout (decisions 52, 53; block volumes, decision 80), reads it back, verifies |
| `tools/biosui.py` | Runs the BIOS setup screens in sim990 on this terminal, to try the console UI by hand (console only: no flash, personalities or boot) |
| `tools/bootimg.py` | 99115A boot images: makes them from asm990 source or objects, checks them as the BIOS does, puts them into a disk image (block or legacy volume) or a flash file (`board/cmoda7/build.sh flashimg`) |
| `tools/efx_synth.sh` | Efinity synthesis (no place and route) of `tms99k_top` for the Trion T35F256 (or another Trion device, third argument), 10A, x12 or x12nf (no FPU); results in `docs/resource-usage.md` |
| `tools/setup-toolchain.sh` | Rebuilds asm990, lnk990, sim990 into `~/ti990/bin` and the boot ROM; `--v6` also builds the V6 Unix 10A disk image, the 990/12 one (personality 1) and the 990/10 one (personality 2) |

The TMS99105A/TMS99110A Preliminary Data Manual (Nov 1982, scan with an OCR text layer) is in `docs/`, local only like `reference/`. Not in the repo: the V6 Unix README (in the V6 source tarball), and the 990 manuals on bitsavers (paths in `docs/990-family-reference-findings.md`).

## Environment

- First time on a machine: `tools/setup-toolchain.sh` (add `--v6` for the V6 disk image), then `export PATH=~/ti990/bin:$PATH`.
- The setup script checks `boot10a.rom` against SHA-256 `e8371b0f…21ec9`.
- Test drivers find sim990 through `$SIM990` or `PATH`.
- RTL: Verilog-2001, Icarus Verilog 12+ (`iverilog -g2005 -Wall`), lint with `verilator --lint-only -Wall`. Rules in `docs/rtl1-core-spec.md` §2: one clock domain, no latches, no internal tri-states, inferred memories, no vendor primitives in the core.

## Conventions

- TI notation: bit 0 = MSB; hex written `>XXXX`; CRU addresses as software writes them in R12 (bit address × 2).
- Behaviour is ISA-exact; timing is not cycle-exact (decision 47), except on the external bus and the real-time clock.
- When a doc records something, say whether **the user decided** it (cite the decision number) or it is **Claude's proposal**. Add new user decisions to the decision log with the next number and the date.
- Authority order for 990 behaviour: decision log, then the 990/10–12 Assembly Language Reference, then the TMS99105A manual, then sim990 3.6.0.

## Working preferences (from the user)

- Don't bring up budgeting, pricing or similar hardware-purchasing matters unless they directly affect the HDL.
- Items parked for later go in `docs/tomorrow.md`.
- Plain, direct writing in the docs; no marketing tone.
