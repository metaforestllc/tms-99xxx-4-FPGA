# 990 family reference findings (bitsavers, OCR'd 2026-12-10)

Findings from TI documents on bitsavers that bear on the FPGA design. The scans have no text layer; they were OCR'd in a Claude session. Page references are the manual's own page numbers.

## Sources read

| Doc | Bitsavers path (mirror: www.mirrorservice.org/sites/www.bitsavers.org/) |
|---|---|
| 990/12 LR General Description, 2268239-9701, Oct 1983 | pdf/ti/990/990-12/2268239_990-12Descr_Oct83.pdf |
| 990/12 LR CPU Depot Theory and Maintenance, 2268241-9701, Feb 1983 | pdf/ti/990/990-12/2268241_990-12CPU_DepoRepair_Feb83.pdf |
| 990/10 and 990/12 Assembly Language Reference Manual, 2270509-9701A, Nov 1982 | pdf/ti/990/assembler/2270509-9701A_AsmRef_Nov82.pdf |
| 990/10A General Description, 2302633-9701A, Feb 1984 | pdf/ti/990/990-10/2302633A_990-10A_GenDescr_Feb84.pdf |
| "The 990/10A: Squeezing Five and a Half Boards Down to One", Purvis, TI-MIX Apr 1983 | pdf/ti/990/990-10/99010A_paper_Apr83.pdf |
| 990/10 Hardware Reference, 0945417-9701B, Nov 1980 | pdf/ti/990/990-10/0945417-9701B_990-10_HWRef_Nov80.pdf |
| 990 CRU/TILINE Expansion, 2272075-9701A, Mar 1984 | pdf/ti/990/2272075A_CRU-TILINE_Expansion_Mar84.pdf (skimmed only) |
| TMS9995 data manual | components/ti/TMS9900/TMS9995.pdf (OCR'd, not yet reviewed) |
| Third-party TMS99000 textbook, ch. 7 §7.16–7.17 (pp. ~189–190), 3 pages supplied by the user | project files `99000-privileged-mode01.png`, `99000-privileged mode02.png`, `99000-privilege-mode03.png` |

Also in the same assembler folder, not fetched: *Model 990/12 Assembly Language Programmer's Guide* (2250077-9701A, May 1979).

## 1. Fast memory on the 990/10 and 990/12: two different things

- **990/10 cache controller (memory board, not CPU).** One memory-board option was a "cache controller": 64 KB primary memory plus **2 KB of two-bank (LRU) cache**, sitting on the TILINE side. Diagnostic controls via TPCS: disable, invalidate, restrict to upper 32 KB, force bank (990/10 HW Ref §3.3.4, pp. 3-137–3-139). This is the "small block of fast SRAM" kind of speed-up: transparent, no architectural change.
- **990/12 workspace cache (CPU).** A real register cache: "a 16-register bipolar memory located on the AU board" (Gen. Descr. pp. 1-4, 3-6; Depot manual §1.3.3.14, p. 1-20).
  - **Structure:** four 16×4 bipolar RAMs = one 16-bit word per register, plus a "dirty control RAM" that acts as a 17th bit per register (Depot p. 1-19). Register number comes from the instruction register, a counter, or the S/D latches.
  - **Demand fill.** A register not yet loaded in the current context is fetched by a "demand-fill microcycle"; the AU raises NPRES, and the SMI board's mapper takes the low address bits straight from the register number (Depot pp. 1-5, 1-68, 1-72). So the cache has per-register presence, filled lazily — not a 16-word block load on WP change.
  - **Write-back with dirty tracking.** "When the workspace pointer is changed, all workspace registers that were written into are copied into TILINE memory" (Depot p. 1-20). A context switch costs 3 stores + 3 fetches plus one store per dirty register (Gen. Descr. p. 3-6).
  - **Coherence for CPU writes by address:** "When the processor performs a memory write to physical memory locations that correspond to current workspace, both memory and workspace are updated" (Depot p. 1-20). So the SMI board compares write addresses against the current workspace and updates the cache too.
  - **Not documented in the text:** whether a *read* by address of a dirty register returns the cached value, and what happens when a DMA device writes the current workspace over TILINE. The logic diagrams don't survive OCR.
  - **Only register-direct access benefits** (Gen. Descr. p. 3-6).
  - **CACHINHB**: certain level-2 errors inhibit writes to memory *and* the cache until the next instruction-register load (Depot p. 1-4).
  - **Known bug:** on the 990/12, "an LDS instruction immediately addressing workspace register eight or above causes the workspace cache to be dumped into the program starting at the instruction following the LDS" (Asm Ref §3.75 note). Evidence that the cache/LDS interaction was hard to get right.

**Design takeaway:** the 990/12 is direct precedent for a WP-tagged, lazily filled, write-back register cache with per-register valid and dirty bits, snooping CPU writes to the workspace address range. In our design we also need to define the read-by-address and DMA cases, which TI's text doesn't cover. Simplest safe rule: any memory access (CPU or DMA) to the current workspace range is serviced from or written through the cache.

## 2. 990/10A: the closest real system to this project

- Built on the **TMS 99000** plus custom LSI: MAP chip (15-bit word logical → 20-bit physical, 2 MB), ECC "correction control chip", CRU chip, TILINE control chip (Purvis paper pp. 2–7).
- Internal **synchronous** memory bus for on-board DRAM, bridged to the asynchronous TILINE; off-board memory is always slower (paper p. 4; Gen. Descr. §1.5.1). Same structure as our "fast local bus, slower external bus" split.
- Timing: memory cycle 350 ns, access 200 ns, CPU cycle 600 ns; 30–70% faster than the 990/10 (paper p. 10).
- New instructions over the 990/10: **BIND, DIVS, MPYS, LST, LWP**, all as defined for the 990/12 (Gen. Descr. §4.2.1).
- **LMF, LDS, LDD are run from on-chip Macrostore** as macroinstructions. Undefined opcodes enter Macrostore, which checks for these three; anything else returns with an illegal-instruction interrupt pending (§4.2.2). TI notes these run *slower* than on the 990/10.
- **Compatibility quirk:** "a BLWP instruction preceded by an LDS instruction has its source operand mapped via map file two on a 990/10A but not on a 990/10" (§4.2.2). The 990 Asm Ref confirms the intended rule: map file 2 is *not* used when the instruction after LDS is B, BL or BLWP (§3.75).
- **Illegal-opcode trap ("macroinstruction decode trap") is not maskable and does not change the interrupt mask** (§1.5.5.3). Matches flowchart page 3, where exiting Macrostore with ILLOP locks in an interrupt with no mask test.
- **Interrupt sampling window:** "All interrupts are tested during prefetch of the next instruction. Interrupts are sampled beginning at the first state of the prefetch cycle until one state prior to the end of the destination write cycle" (§1.5.5).
- **Power-up sequencing:** RESET → level-0 trap completes its context switch, but an NMI forced by the CRU chip preempts the first instruction, so the NMI handler (in ROM) runs self-test first (§1.5.5.1).
- **Error status register at CRU >1FC0** (same on 990/10, 10A, 12): bit 15 TILINE timeout, 14 privilege violation, 13 illegal opcode, 12 memory error, 11 mapping error, 4 arithmetic overflow; bits 0–1 are a CPU ID (00 = 990/10, 10 = 990/10A, 01 = 990/12) (Table 1-3). Software uses the ID to detect features; our core needs an ID value.
- ST bit 9 (memory protect) is not implemented on the 990/10 or 10A; ST10 (overflow interrupt enable) is on the 10A and 12; ST11 enables Macrostore for XOP on the 10A (Fig. 4-1).
- 128 × 16 scratch-pad RAM at logical >FA00–>FAFF, enabled only for self-test by CRU >FAFE bit 2 (§1.5.2.4). It's not a performance feature.

## 3. LDS and LDD: the 990 and the TMS99110A define them differently

Same opcode base, different instructions.

| | 990/10, 10A, 12 (Asm Ref §3.74–3.75) | TMS99110A (data manual App. B.3) |
|---|---|---|
| Encoding | Format 6: >0780 / >07C0 **plus a general source operand** (Ts, S) | >0780 / >07C0 exactly, low six bits zero, no operand |
| Action | Loads **six words at the operand address into map file 2** (L1, B1, L2, B2, L3, B3), then maps the next instruction's source (LDS) or destination (LDD) through map file 2 | Inverts PSEL during the next instruction's source/destination operand cycles (i.e. "use the user map") |
| Not applied when | Next operand is register direct; for LDS, next instruction is B, BL or BLWP; for LDD, next instruction has no destination | Next operand is register direct |
| Privilege | Privileged; needs map enable (CRU >1FA0 bit 4) | Privileged |
| Interrupts | Inhibited until the next instruction completes | Same |

Consequences:
- **The 99110A form is the 990 form with operand R0 register direct.** A 990 binary `LDS @SIXWD` (>07A0 + address word) is not a 99110A instruction; on a 99110A it falls through to MID/Macrostore, which is how the 990/10A emulated it.
- **Implementing only the 99110A semantics does not give 990/12 binary compatibility for LDS/LDD**, contrary to the earlier LDS/LDD note.
- For 990 binaries the core needs a **map file 2** (three limit/base pairs) loadable by LDS/LDD, as well as LMF for map files 0 and 1. That's a 990-style segment mapper, not the 74LS610-style page mapper the 99110A assumes.
- The 99110A manual's "990/12 version" footnotes on LDS-LDS and LDS-LDD-LDS chaining refer to this: in the 990/12 form, the *operand fetch of the second LDS/LDD itself* (the six-word read) is long-distanced by the first.

## 4. Privilege violations

- **TMS99105A §4.4.4 (primary, most specific):** "The offending instruction is permitted to complete any operand fetches it requires, but following detection of the violation, all further attempts to write to the I/O address space are inhibited. As soon as the offending instruction completes execution, a level 2 interrupt takes place unless the interrupt mask value is 0 or 1." With mask 0 or 1, PRIVOP stays set and the trap fires when the mask is raised.
- **TMS99105A per-instruction text (§10.5):** LDCR to a privileged I/O address "inhibits writes to the I/O … for the duration of the instruction"; SBO/SBZ: "the I/O write is inhibited"; STCR: the violation occurs "after execution of the instruction". The general statement in §6 ("abortion of the instruction") is coarser.
- **990 manuals:** a privileged instruction in user mode "causes an error condition and a trap through interrupt level 2 (except for instruction RTWP)", flagged by PRIVOPSET at **instruction fetch** (990/10 HW Ref pp. 3-11, 3-42; 990/12 p. 3-11). LIMI in user mode: "an error interrupt occurs and the interrupt mask is not loaded" (Asm Ref §3.78). Privileged CRU output on the 990/10: "the instruction is not executed".
- **Third-party textbook (§7.16):** "The instruction is fetched and decoded but not executed"; PRIVOP set; level-2 context switch. Secondary source; it doesn't mention mask gating or operand fetches, and it has errors elsewhere on these pages:
  - says ST7 = 1 *enables* the privileged mode (TI: ST7 = 0 is privileged);
  - says LST/RTWP are limited to bits 0–5 and 10 "in the privileged mode" (should be user mode), and omits the ST6 clear;
  - gives the PRIVOP I/O address as >1FD4, which matches a line in TI's own (inconsistent) text but not TI Table 4 (>1FDC = >1FC0 + 2×14);
  - says RSET resets the status register (TI: RSET clears the interrupt mask).
- **Conclusion:** all sources agree on the visible result (privileged effect suppressed, PRIVOP set, level-2 trap). Model per §4.4.4: operand fetches and their address side effects (autoincrement) happen; I/O writes and privileged state changes are suppressed; trap is mask-gated; saved PC = next instruction. The only observable difference from "not executed" is autoincrement on an LDCR source operand.
- **User-mode ST loads differ slightly:**
  - 990 RTWP in user mode loads ST bits 0–6 and 10 (Asm Ref §3.106). 990 LST loads bits 0–5 and 10 (§3.82).
  - 99105A RTWP and LST in user mode both load bits 0–5 and 10 **and clear ST6** (data manual §10.5.13–14).
  - So RTWP's handling of ST6 (XOP-in-progress) differs. Pick the 99105A behaviour by default; make the 990 behaviour a compatibility option only if 990 software turns out to care.

## 5. 990/12 features worth knowing about (not adopted)

- Four map sets: 0 OS, 1 user, 2 long-distance, 3 microcode-only. Each has 3 base/limit pairs; limit words carry protect bits (14,15: RWX / R-X / RW- / R--). Mapping error and write/execute violations go to level 2 (Gen. Descr. pp. 3-21–3-25).
- Hardware breakpoint register (CRU >1F80), 16-entry error-interrupt trace memory (20-bit address + 12 status bits), 12 ms test clock for profiling (pp. 3-14–3-17). The breakpoint register and trace memory are cheap in an FPGA and useful for bring-up.
- 1K × 64 writable control store, entered by XOP with ST11 set (p. 1-4).
- CRU: outputs at 3 MHz; inputs at 3 MHz below CRU base >0400 and 2 MHz above, to allow for an expansion chassis (p. 3-13).
- Instruction sets: Asm Ref §3.5.3 tags each instruction A (990/10, 10A, 12, S300), B (10A, 12, S300) or C (990/12 only). A full list of set-C instructions is the checklist for 990/12 binary compatibility.
