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

- **Baseline: clocks for V6 to take one character from the 9902** (measured 2026-12-13; the yardstick for the three speed items below).
  - **Setup:**
    - Commit f564dfa plus the uncommitted M4 work.
    - `tb_core_v6` on Verilator with `SRAM_WAIT` = 1 (8-bit SRAM, 2 byte cycles per word).
    - V6 at the `Year:` prompt, with "2" received at clock 95,075,749.
  - **Method:** a debug copy of `tb_core` logged each instruction start (PC, WP, ST), each core memory request and acknowledge, each 9902 receive and transmit, and each CRU write to 9902 bit 18 (RIENB). PCs were named from `v6/unix.map`.

    | Phase | Clocks |
    |---|---|
    | Character arrives; the CPU is finishing a transmit interrupt (`acaxint` for the prompt's ":") | 2,448 |
    | Interrupt entry code in `low.s` (>01FA to `tty0int` at >02AC) | 772 |
    | `tty0int` dispatch: `TB RBINT`, `SBZ RIENB`, switch to the kernel stack, call `acarint` | 1,639 |
    | `acarint`: read the character (`stcr8`), `SBO RIENB`, call `ttyinput` | 2,191 |
    | `ttyinput` and the echo: `ttyoutput`, `putc`, `acastart`, `getc`, `ldcr8` loads the transmit buffer, `SBO XIENB` | 17,318 |
    | A level-5 clock interrupt nested inside (18 instructions) | 586 |
    | Returns back out of the C calls | 2,350 |
    | Handler exit; the console can interrupt again | 234 |
    | **Arrival to the console being interruptible again** | **27,538** |
    | **Of that, the receive handler itself (interrupt entry to exit)** | **25,090** |

  - **Inside the handler:**
    - 628 instructions (40 clocks each);
    - 1,533 word reads and 591 word writes (3.4 per instruction);
    - 17,232 of the 25,090 clocks (69%) with a core memory request waiting.
  - **C call overhead:**
    - 7 calls, each with `csv` (about 800 clocks: `STST`, `LIMI 2`, nine `MOV Rn,*R1+` at about 61 clocks each, `LST`) and `cret` (about 720);
    - 3 `spl7`/`splx` pairs at about 1,000 clocks each.
    - Together about 13,500 clocks, more than half the handler.
  - **What it means in time:** at a 100 MHz core clock, 275 µs per character. A character takes 1.04 ms at 9600 baud and 87 µs at 115,200.
  - **The core clock is not fixed at 100 MHz** (user, 2026-12-13). The FPGA's PLL can run the core faster than the 12 MHz reference, and the user expects the core to exceed 100 MHz on the hardware. `SRAM_WAIT`, `RTC_DIV` and `UART_DIV` already follow the core clock (spec §3, parameter table). The limit is the clock the synthesized core reaches on the Cmod A7's Artix-7, which isn't known until the first synthesis. Two effects:
    - Clocks spent in the core and in handshakes shrink in time as the clock rises.
    - Time on the SRAM doesn't, because its access time is fixed in nanoseconds and `SRAM_WAIT` must grow with the clock. Today about half of each SRAM read is the bytes themselves.
    - So a faster clock and the items below compound: block RAM and the workspace cache move accesses off the SRAM, and then the clock rate counts in full.
  - **Repeat** with the same window after any change from the items below and compare.
- **Tighten the memory handshake in the HDL** (parked 2026-12-13; Claude's estimates, not measured). Decision 47 allows it: timing doesn't have to be cycle-exact.
  - **Now, at `SRAM_WAIT` = 1:**
    - **Read: 8 clocks.** That is one clock in memsys `M_IDLE`, one in `sram16` `S_IDLE`, 2 × (`S_R0`, `S_R1`), then `S_ACK` and memsys `M_DONE`. The SRAM needs 4 of them.
    - **Write: 12 clocks.** The same 4 handshake clocks plus 2 × (`W0`–`W3`). About 4–6 would do.
    - **Core time between an acknowledge and the next request:** 3.7 clocks on average (2 at least, up to 6).
  - **Possible changes:**
    - start the SRAM cycle in the clock memsys accepts the request;
    - acknowledge with the last byte instead of two states later;
    - overlap the write states (address and data setup with the previous byte's hold);
    - let the core issue its next request in the acknowledge clock.
  - **Estimate:** about 12.8 → 7 clocks per access on V6's mix (72% reads), about 1.8 times faster overall.
  - **Limits:** this doesn't change V6's instruction count, and the 8-bit SRAM still needs 2 byte cycles per word. Block RAM or the workspace cache (below) attack those.
  - **Checks:** the SRAM timing checks in `sram8.v` (Icarus) must stay clean at `SRAM_WAIT` 1 and 3. Every differential test and M2–M4 must still pass.
- **Workspace cache: measured cost of the memory-to-memory architecture in RTL 1** (measured 2026-12-13, V6 at the date prompt).
  - **RTL 1 now has a write-through workspace cache** (decision 57, spec §9.1, 2026-12-14). Still open: the 990/12-style write-back form (Claude's proposal in the decision log), which would also save the register writes; the items below apply to it.
  - **Measured in V6's console interrupt path:**
    - 417 instructions took 16,600 clocks, about 40 clocks each.
    - There were 1,403 memory word accesses (3.4 per instruction). A read takes about 8 clocks and a write about 12: two byte cycles on the 8-bit SRAM plus overhead.
    - A core memory request was waiting in 69% of the clocks.
    - C function entry and exit (`csv` and `cret`, which save and restore nine registers with `MOV Rn,*R1+` at about 61 clocks each) took 46% of the time.
    - One received character with its echo took about 24,000 clocks with the console interrupt blocked. That caused the lost console input (resolved by decision 54, under Resolved).
  - **To settle when it is taken up:**
    - Its size and BRAM use on the Cmod A7.
    - Write-back against DMA: the disk controller's DMA would have to see the cache (decision log notes on decisions 45 and 46).
    - Context switches: BLWP, RTWP and interrupts change WP, which means a flush or a multi-context cache.
    - Measure again with the same V6 run (an instruction and memory-request trace from the arrival of the "0" to the console interrupt, about clock 95,087,750 to 95,104,300 on the V6 testbench) to compare.
- **Block RAM as main memory on the Cmod A7 test platform** (raised by the user 2026-12-13, after the measurement above).
  - **Why:** a BRAM access is one clock for a 16-bit word. The 8-bit SRAM takes about 8 clocks to read a word and 12 to write one. Every instruction fetch, operand and register access would speed up, not only register traffic.
  - **Budget:** the XC7A35T has 50 × 36 Kb = 225 KB of BRAM. The boot ROM uses 1 KB; the rest of RTL 1 isn't known to infer any yet (check at the first synthesis).
  - **What V6 needs:**
    - V6 divides memory into 64 KB slots, counted up from physical 0 until one fails (`clearimg` in `v6/main.c`), so memory must be contiguous from 0.
    - Slot 0 is the kernel; its text and data end at >7E4C, then bss.
    - Each process gets a slot, up to 56 KB (`MAXMEM`).
    - Today the 512 KB SRAM gives 8 slots: the kernel and 7 processes.
  - **Options (Claude's sketch, not decided):**
    - (a) **All BRAM, 192 KB (3 slots):** the kernel and two processes. The fastest, but heavy swapping to the SD card.
    - (b) **BRAM for slot 0 or 0–1 (64 or 128 KB) at physical 0, SRAM above:** 8 slots in all, with the lower SRAM half hidden or re-addressed. The kernel, its interrupt handlers and workspaces, and `csv`/`cret` would run at full speed. User code would stay on the SRAM.
    - (c) **BRAM as a cache in front of the SRAM:** the most general, and the most logic.
  - **Overlap with the workspace cache item above:** with (b), kernel workspaces are already fast; with (a), the cache gains little. Measure both on the same V6 run.
  - **Notes:**
    - memsys already decodes by physical address (spec §9), so a BRAM region is a decode change plus a second memory port.
    - The Cmod A7 is only a test platform (decision 50), not the target. The memory layout chosen here serves testing and needn't match the target's.
  - **Measured 2026-12-14** (spec §17.17): the all-block-RAM perf build (`perfbram`, 128 KB, option (a) at 2 slots) runs V6 at 22.2 clocks per instruction against 49.9 on the SRAM with the cache. Options (b) and (c), and a normal (non-perf) build with 192 KB, are still open.

- **Board bring-up items** (parked 2026-12-14, from step 8; all Claude's notes):
  - **Confirm the SRAM part and its access time** on the board. The build assumes 10 ns; the decision 50 entry has 8 ns from a third-party copy, not verified. `SRAM_WAIT` and the read budget in `board/cmoda7/README.md` depend on it.
  - **A faster core clock.** At 100 MHz the setup slack is +0.5 ns. The critical path is MPY through the DSP block to the status flags, so a faster clock needs that path registered (a second MPY cycle) or the DSP's own pipeline registers. The MMCM steps that fit 600 MHz are 120 and 150 MHz.
  - **Boot from the board's flash.** The bitstream is loaded over JTAG and lost at power-off. Writing it to the Cmod A7's SPI configuration flash would make the board start on its own.
  - **`tb_core` and `tms99k_top` repeat the same wiring.** `tb_core` needs the trace, the testbench CRU device and the byte-level console, so it keeps its own copy. A change to the system wiring has to be made in both places until they are merged (for example, `tms99k_top` with options for the testbench parts).
  - **SD card detect** (PmodMicroSD pin 9) is not used. Taking out the card while V6 runs is not handled.
  - **`dcheck` never finishes** (parked 2026-12-14). `dcheck /dev/dsk0` prints `/dev/dsk0:` and gives no prompt, on the board and under sim990 3.6.0 alike, on a fresh image too; Ctrl-C does not stop it. So it is in this V6 port (the program or the kernel), not the RTL. Look at `dcheck.c` and where it sleeps if a full filesystem check is wanted on the board; `icheck` works.
  - **LDS and LDD are a fifth of V6's time on the board** (measured 2026-12-14, spec §17.16; Claude's notes). Each reads its six map words from memory (116 clocks, 8 accesses). V6's cross-map copy loop at >07B0 does an LDS and an LDD per word copied, about 400 clocks a word. Ideas: remember the last map block loaded and its six words, reloading only after a write to those addresses (the same snoop as the workspace cache); or speed up the loop's memory traffic generally (handshake, BRAM). Check against the LDS/LDD design note and the 990/12 LDS cache bug first.
  - **RGB LED yellow while the disk was idle** (parked 2026-12-14). During the `dcheck` hang the LED stayed yellow (a read request within the last 50 ms), but ILA snapshots found `b_req` low and `disk.v` and `sdspi` idle. The LED logic and pins in `cmoda7_top.v` look right. Next time: an ILA build that also probes `s_rd`, `disk_busy` and `disk_write` in the wrapper.

## Waiting on the user

(nothing at present)

## Resolved

- **Console input lost characters sent back to back** (found 2026-12-13, resolved the same day by decision 54). V6 clears RBRL before reading the character, and its receive handler kept the console blocked for about 25,000 clocks (baseline above). Flow control was ruled out by the user. The console bridge now buffers input and offers a character only once the last one has been read (spec §10.5).

- **RAM on the module** (raised 2026-12-10, resolved 2026-12-11 by decision 49). An optional "sidecar" SRAM on the module, on the FPGA side of the external bus's own address, data and strobe lines (×16, no byte selects; a 256K × 16 part uses the low 18 word-address lines). One extra FPGA pin: the SRAM chip select, from a combinational decode of the address pins that works whether they are outputs or inputs, **gated with MEM**; its **address select is a metaregister setting**, defaulting to where 990 software expects RAM and remappable. Its accesses are ordinary external bus cycles, and an external master can reach it during HOLD. Given up: running code from it during a HOLD. On larger FPGA packages it can have its own bus instead (build choice). Details in `external-bus.md` §4a. FPGA evaluation and pricing continue outside this project.

## Project scope note

The user doesn't discuss budgeting, pricing or similar hardware matters in this project unless they directly affect the HDL (2026-12-10).
