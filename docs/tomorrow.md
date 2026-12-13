# Tomorrow file: deferred checks and pending items

Things parked on purpose, to pick up when they start to matter. Newest at the bottom of each list. Decisions are in `design-decision-log.md`.

## Deferred until the core is well along

- **V6 clock rate: HZ = 60 vs a 120 Hz clock** (parked 2026-12-10). The 990 real-time clock runs at twice the line frequency: 120 Hz on 60 Hz mains, 100 Hz on 50 Hz (990/10 HW Ref; 10A General Description §1.5.5.5); sim990 3.6.0 delivers 120 Hz (`simclock.c`, `clocktask`). The V6 Unix 1.3.1 port has `#define HZ 60` (`v6/param.h`), inherited from the PDP-11's 60 Hz line clock, and its clock interrupt in `v6/low.s` counts every interrupt and calls C `clock()` once every HZ interrupts, which advances `time` by one second. At 120 Hz that would make the time of day run twice as fast, unless the port compensates somewhere not yet found.
  - Check: boot V6 in sim990, compare `date` before and after a timed `sleep` against the wall clock.
  - If it is double speed, the fix is in the port's configuration (HZ = 120), not the core. The result also decides the default rate of our 990 real-time clock timer (decision 41: 100 or 120 Hz, divided from the master clock).
  - Context: tick rate doesn't limit V6 interactive response (wakeups preempt at the end of the waking interrupt); it only paces once-a-second rescheduling of CPU-bound processes. The user doesn't plan to change kernel timing; a faster-tick or real-time OS is left to others.
- **99105A ID code** (parked 2026-12-13). The 99105A is the other personality we mimic, at least as far as software sees. We don't know of an ID code for it: none is recorded in our docs, and as far as Claude knows the 99000 parts have no CPU ID register (the 990's CPU ID is in bits 0–1 of the error register at >1FC0, a CPU-board feature). Software usually tells a 99105A from a 99110A by trying a 99110A-only instruction.
  - Check in the TMS99105A data manual: what bits 0–3 of >1FC0 read in a 99105A system, and whether bits 2–3 are ever set there (the core ID signature >000C, decision 51, assumes not).
  - If the manual gives no ID, choose the code the 99105A personality shows in >1FC0 bits 0–1, distinct from the 990's 00 (/10), 10 (/10A) and 01 (/12), with decision 51's numbering. Our core ID (>7FC0) and metaregister (>7FE0) already let software tell personalities apart; a real 99105A has neither.
  - Affects: spec §10.1, `compatibility-modes.md` conflict 6, and the 99105A preset of the metaregister.

## Waiting on the user

(nothing at present)

## Resolved

- **RAM on the module** (raised 2026-12-10, resolved 2026-12-11 by decision 49). An optional "sidecar" SRAM on the module, on the FPGA side of the external bus's own address, data and strobe lines (×16, no byte selects; a 256K × 16 part uses the low 18 word-address lines). One extra FPGA pin: the SRAM chip select, from a combinational decode of the address pins that works whether they are outputs or inputs, **gated with MEM**; its **address select is a metaregister setting**, defaulting to where 990 software expects RAM and remappable. Its accesses are ordinary external bus cycles, and an external master can reach it during HOLD. Given up: running code from it during a HOLD. On larger FPGA packages it can have its own bus instead (build choice). Details in `external-bus.md` §4a. FPGA evaluation and pricing continue outside this project.

## Project scope note

The user doesn't discuss budgeting, pricing or similar hardware matters in this project unless they directly affect the HDL (2026-12-10).
