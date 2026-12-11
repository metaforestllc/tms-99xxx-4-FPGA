# TMS99105A FPGA Core: Consolidated Design Plan

Core architecture, variants, target platforms, memory model, mapper and compatibility.

> **Recovered copy.** Recovered on 2026-12-09 from the chat "TI TMS9900 FPGA implementation", where it was created as the Claude Doc https://claude.ai/artifact/AFTz6sMc2eZY4q8FB2yUE9. The text below is the plan as written then, with corrections from the 2026-12-09 review marked **[Correction]** or **[Open]**, and later resolutions marked **[Resolved]**. LDS and LDD have their own note (`lds-ldd-hardware-design-note.md`). See `design-decision-log.md` for who decided what. Some sections (mapper, 990 compatibility) predate decisions 12–13 (990-first, 990 segment mapper); where they conflict, the decision log wins.

## Corrections and open conflicts (2026-12-09 review)

- **[Resolved 2026-12-10, decision 16] Bus pinout: not multiplexed.** The user decided against the multiplexed TMS99000 pinout. The external bus is non-multiplexed, as this plan assumes. Reason (user): a multiplexed 99105A clone gives nothing over buying a real 99105A and building a 12 MHz system that can't run any legacy software; the point of the FPGA is performance and 990 binary compatibility. The project description now says "without the multiplexed pinout".
- **[Correction] T20 resources.** Checked against Efinix: the T20 has 19,728 logic elements, 1,044.48 Kbit of embedded RAM in 204 blocks of 5 Kbit (about 128 KB, **not** ~160 KB), and 36 18×18 multipliers. The LQFP144 package has 97 I/O. So the ~128 KB budget is the whole part, with no headroom, and block **count** (204) is a constraint as well as bytes.
- **[Correction] Source material.** `tms99105a_data_manual_final.pdf` turned out to be a second, lower-quality scan of the same Nov 1982 *Preliminary* manual, not a later edition. It gives the machine-state time as 0.167 µs throughout, which settles the 0.107/0.167 typo (167 ns matches the key-features list). The flowchart PDF has text only. Arrows were read from PNG screenshots in the chat "Reading a flow diagram" (see `tms99000-flowchart-decisions.md`).
- **[Verified] LDS = >0780 and LDD = >07C0** (Appendix B, bits 0–9 = 0000011110 and 0000011111).
- **[Gap]** The two goals in the project description are underdeveloped here. The Phase 2 register-access work is deferred (see Microarchitecture), so reducing memory-to-memory overhead currently rests on fast on-chip workspace RAM alone. Improving the CRU I/O architecture goes no further than attaching on-chip peripherals.

## Goals

- A Verilog reimplementation of the TMS99105A, using an unmultiplexed bus and on-chip memory, with much better performance than the original.
- Preserve the 99105A feature set and programming model: the full instruction set, privileged mode, XOP, MID traps, Macrostore, the CRU I/O space, and the 16 prioritized interrupts.
- Two variants built from one core: a broken-out core for development, and an enhanced 99105 that integrates memory and I/O.
- A memory-management design that supports a PDP-11 style Unix, and ideally user-mode binary compatibility with the TMS990/10 and /12.
- Portable RTL, with device-specific features confined to a thin wrapper layer.

Non-goals: a 9900 hardware-compatible bus mode (existing FPGA 9900 implementations already cover that), a pin-compatible replacement for the physical 99105A, and the multiplexed TMS99000 bus (decision 16).

## Source material caveats

(See the corrections above; the original text follows.)

The preliminary manual has inconsistencies to settle before committing to RTL:

- The machine-state time example uses both 0.107 µs and 0.167 µs. (Resolved: 0.167 µs.)
- The error-status I/O addresses in Table 4 (>1FC8, >1FDA, >1FDC) don't fully match the text about writing >1FC0–1FC7, >1FD3 and >1FD4.
- Section cross-references are off in several places, such as the "Section 10.5.19" MID list that is actually 10.5.18.

## Compatibility policy

- **ISA-exact (required):** every opcode, the status-bit results from Tables 15 and 16 (including oddities like DIVS overflow leaving ST0–2 undefined), the context-switch semantics, and the interrupt and mask behavior.
- **Cycle-exact (optional parameter):** the Table 16 state counts and wait-state behavior. This is only for running 99105-era software with timing loops, and it is low priority. The default is as fast as the fabric allows.

## Variants

One core with clean, separate ports, wrapped by two shells:

- **Variant A, broken-out core.** The core with its memory, I/O and Macrostore ports exposed through a synchronous bus (Wishbone or AXI-Lite style). External memory and peripherals attach at the port level. This is the development and test platform.
- **Variant B, enhanced 99105.** The same core with memory and I/O integrated on-chip. It is the spiritual replacement: it keeps the 99105A feature set and adds performance and I/O, with the carrier board deciding the pinout.

Top-level parameters: Macrostore mode (standard, prototyping or baseline) and cycle-exact timing on or off. The core is verified once, and the shells are thin.

## Core interface

The multiplexed AD bus, ALATCH and the MEM/BST1–3 encoding exist only to save pins. The core instead exposes three explicit ports:

| Space | Ports | Replaces |
|---|---|---|
| Main memory | address, `seg` (instr/data), `din`, `dout`, byte enables, `rd`, `wr`, `ready`, `seq` | AD bus plus MEM and BST decode |
| I/O (CRU) | bit address, `bit_in`/`bit_out`, word/byte data, `rd`/`wr` | the I/O status code, AO/DOIN, PSEL/D15/OUT |
| Macrostore | its own address and data port | the AUMS/AUMSL overload |

Byte enables remove the read-modify-write that byte instructions would otherwise imply. The `seq` output marks sequential accesses, so a DRAM controller can use page-mode or burst cycles. The bus status code is still emitted as a sideband output, because it carries MPILCK, the IAQ signal an attached processor watches, and the MID code. The ready interface supports different latencies per region: zero wait states on-chip, variable externally.

**[Resolved, decision 16]** No multiplexed pin shell. The external pins carry a non-multiplexed bus derived from these ports.

## Target platforms

### Development: Digilent Cmod A7 (figures from memory, not yet verified)

- Available as a 15T (about 10K LUTs, roughly 100 KB of block RAM) and a 35T (about 20K LUTs, roughly 200 KB). Both have more block RAM than the final target, so the budget has to be enforced deliberately.
- 12 MHz oscillator, USB-UART, and a 512 KB asynchronous SRAM with an 8-bit data path.
- About 44 pins reach the headers, so a full 16-bit address and 16-bit data bus can't be exposed. Pin-level checks of the broken-out bus need a narrowed or serial test configuration.

### Eventual target: Efinix Trion T20, LQFP144

- 19,728 logic elements (4-input LUT plus register) and 1,044 Kbit of block RAM in 204 blocks of 5 Kbit (about 128 KB) **[Corrected]**. LUT4 counts are not comparable with the Cmod's LUT6s, so an early, recurring Efinity synthesis is the area check.
- 36 18×18 multipliers **[Verified]**, without accumulate or pre-adder (from memory). Believed to have no LUTRAM, so small memories either take a whole block or become flip-flops.
- I/O is configured in Efinity's Interface Designer. The RTL exposes separate input, output and output-enable signals.
- 97 I/O pins (stated by the user; matches the distributor listing), minus the SPI boot-flash pins, leaving roughly 90–93 usable.

## Portability rules

- Infer everything from behavioral templates: block RAM, LUTRAM, multipliers and dividers. No vendor primitives, IP cores or hard blocks in the core.
- One thin wrapper layer holds the unavoidable device-specific parts: clock generation (PLL/MMCM), tri-state pin buffers, and reset synchronization.
- Single clock domain, synchronous resets, no latches, no internal tri-states. The core exposes `dout`, `din` and `oe`.
- A small set of memory wrapper modules (simple dual-port, true dual-port, small multi-port), parameterized by width, depth and read latency.
- A generic, pipelined multiplier and divider with a latency parameter. On the T20, the 16×16 and 32×32 products are built from several multiplier blocks, and the divider is multi-cycle.
- Vendor-neutral verification (Verilator or cocotb), and the design should also build with any open toolchain the final part supports.

## Memory model

Decided by the user: there is no on-board SRAM on the T20 target. This resembles TMS9990-era systems, where fast SRAM held the workspaces and bulk memory sat behind it. Here the bulk memory is user-defined external memory on the external bus, and the mapper banks it into the logical 64K space.

- **On-chip BRAM** is split into fast RAM (vectors, workspaces, stack), boot ROM and MID RAM. MID RAM is a writable on-chip Macrostore. It plays the role of the 99110's MROM region (>0800–0BFE) and the external region at >1000+, so users can load their own macros. In effect, prototyping mode is made permanent. The >AAAA marker check at >1000 (Section 7.3.6) can stay as a convention.
- **All memory is mappable** (decided by the user, for compatibility with a PDP-11 style Unix). On-chip memories sit at fixed physical addresses, decoded after the mapper, and map registers point at them. The reset state is an identity map with logical page 0 pointing at the boot ROM, and a CRU-controlled bit unmaps the boot ROM overlay after boot.
- **Starting sizes, to be tuned:** 64 KB fast RAM, 8 KB boot ROM and 16 KB MID RAM. **[Correction]** That is 88 KB of the part's ~128 KB total, leaving about 40 KB, or about 64 blocks, for everything else.
- **Leftover BRAM** can become an optional instruction cache or line buffer.
- **The boot ROM** is initialized behaviorally (`$readmemh`).

## Mapper design

(Superseded as the primary mapper by the 990 segment mapper, decisions 12–13; kept as a possible page mode.)

The TIM99610 has no protection bits and doesn't distinguish kernel from user, so the on-chip mapper is our own design.

- 16 entries covering 4K pages, with separate map sets selected by mode (ST7) and by instruction versus data (the IAQ/IOP segment signal), and optionally also by ST8.
- Each entry holds a frame number plus valid and write-protect bits, and optionally accessed and dirty bits.
- Interrupts, XOP and RESET switch to the kernel map, instead of using the original "PSEL high means bypass" behavior. The vectors at >0000–007F and the NMI vector at >FFFC need defined reset-state mappings. Physical address bits above 15 need a supervisor base register that defaults to zero.
- A fault status register and a fault address register sit in the CRU error-status area (>1FC0–1FDF), with a new error bit alongside PRIVOP, ILLOP and AF.
- On the T20, about 64 entries of roughly 16 bits is about 1K flip-flops, with a combinational lookup.

## Restartable faults

The manual says the PC saved for a level 2 error points to the instruction after the one that faulted (Section 4.4). Autoincrement registers are modified before the operand fetch (Table 17). Proposed:

- Map faults are a distinct, precise trap.
- Every operand address is translated and permission-checked before the instruction commits any write, including autoincrements.
- The saved PC points at the start of the faulting instruction, or at the start of an LDS/LDD prefix chain.
- Faults on prefetched instructions are tagged and raised only if the instruction executes.
- Multi-word operations (AM, SM, SLAM, block-style LDCR) have all their addresses checked up front.

[Open] Swapping Unix (V6/V7, imprecise faults acceptable) or demand-paged Unix (precise faults required)? (First target V6, a swapping Unix: decision 13.)

## Unix support

- **Kernel and user modes.** ST7 is the privileged-mode bit.
- **System calls.** XOP traps into a privileged routine.
- **I/O protection.** Privileged CRU ranges (>1C00–7FFE and >9C00–FFFE) and privileged opcodes.
- **Split I and D space.** Uses the IAQ/IOP distinction.
- **Copyin and copyout.** LDS and LDD in hardware, equivalent to MFPI and MTPI.
- **Fast context switch.** Map registers are loaded with a parallel LDCR and WR12 auto-increment.
- Devices are on the CRU, so a Unix port needs its own drivers.

## TMS990/10 and /12 binary compatibility

Three levels of compatibility: (1) user-mode binary compatibility, which is the realistic target; (2) a kernel port, which is the route to actually booting Unix; (3) the original kernel binary, which is not a goal. (Later superseded in part: V6 Unix 1.3.1 for the 990/10A boots unmodified apart from one build fix; see `first-target-platform.md`.)

- Any 990 instruction missing from the core raises a MID trap and is emulated in MID RAM. LDS and LDD are done in hardware instead (the user's decision).
- Documented corner cases form the compatibility test list.
- If the 990 map is base-and-limit at a finer granularity than 4K, the options are: a page mapper only, an added base-and-limit mode, or emulating map-file loads in MID RAM. (Resolved by decisions 12–13: 990 segment mapper.)
- The LDS, LDD, LDS chaining rule differs between the 99110 and the 990/12, so it may need a parameter.

## Microarchitecture

1. **Phase 1: simple multi-cycle FSM.** ISA correctness first.
2. **Phase 2: faster register access.** The replicated 2R1W memory was dropped because of the BRAM budget and the lack of LUTRAM. Alternatives: true dual-port RAM with a deeper pipeline, memory clocked at twice the core rate, or a small write-through workspace cache. Revisit once Phase 1 shows where the cycles go.
3. **Phase 3: prefetch queue and decode pipeline.** This matters more with external memory as the bottleneck.
4. **Dedicated arithmetic hardware** for MPY, DIV, MPYS and DIVS (23–60 cycles in the original).

## Unusual address spaces

### Macrostore (64K, logically separate)

- The 32-byte MRAM at >0000–001E is the workspace on entry, with WP forced to 0.
- The MID trap, the entry-point table (>0800–0812), the WR3 and WR5 population, and the RTWP variants (>0380, >0381, >0382, >0384) need exact implementation.
- EVAD is a candidate for a hardware address-generation unit.
- The standard, prototyping and baseline modes are parameters, or a register sampled at reset.
- Table 9 per-register routing (R2, R3, R6–R10 and R12–R14 go to main memory with specific bus codes; R0, R1, R4, R5, R11 and R15 go to Macrostore) is implemented as an explicit table.

### Floating point

Implement AR, SR, MR, DR, LR, STR, CIR, CER, CRI, CRE, NEGR, CR and MM in hardware behind the same entry vectors, using the Appendix B format (radix-16 exponent, bias >40, 6-digit hex mantissa). This is optional, for the enhanced variant.

### CRU / I/O space

- 32K serial bits and 32K parallel words, with privileged ranges at >1C00–7FFE and >9C00–FFFE.
- External-instruction addresses (>1EC4–1ECE) and error-status bits.
- Internal bit-addressable bus for on-chip UART, SPI, I2C, GPIO and timers. Word peripherals use the parallel space.
- Interrupt levels map to internal peripherals. An internal attached-processor interface is provided for accelerators.

## Pins and buses (non-multiplexed; decision 16)

| Group | Pins (estimate) |
|---|---|
| Unmultiplexed bus: ~23 address, 16 data, 2 byte enables, 6–8 control | ~50 |
| Interrupts and control | ~8 |
| Serial and misc | ~6 |
| **Total** | **~65** |

Against roughly 90–93 usable pins. Still to check: Trion bank-voltage rules and simultaneous-switching limits.

## Verification

A Verilator or cocotb testbench runs random and directed instruction streams against a software reference model and compares registers, ST and memory writes after every instruction. The 9900 subset can be checked against an existing 9900 emulator. The 99000-specific features need a model built from the manual. For 990 behaviour, sim990 3.6.0 is the reference (`sim990-reference-model.md`).

## Suggested order of work

1. Instruction decode table and status-bit rules (Tables 15 and 16).
2. Software reference model.
3. Phase 1 core with flat memory, plus an early Efinity synthesis.
4. Interrupts, XOP and the context switch.
5. CRU space and on-chip peripherals.
6. Macrostore and MID, with the boot ROM and MID RAM.
7. Mapper, LDS/LDD and precise faults.
8. Performance work.
9. 990/10 and /12 compatibility, once the documentation is available.

## Open questions

- Final sizes for fast RAM, boot ROM and MID RAM, against the full ~128 KB / 204-block budget.
- Swapping or demand-paged Unix.
- Base-and-limit mapping mode.
- Instruction cache, and separate instruction and data maps.
- Hardware floating point in the first release.
- Trion T20 LQFP144 pinout, bank voltages and flash pin count.
- ~~Multiplexed vs non-multiplexed external pinout~~ — resolved: non-multiplexed (decision 16).
- ~~Privileged-violation semantics~~ — resolved by decision 11.
- ~~Which 990 Unix port~~ — V6 Unix 1.3.1 (decision 13).
