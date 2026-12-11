# TMS99000 flowchart (Figure 4): working notes

Source: the data manual (Nov 1982), Figure 4. The five flowchart pages are now in the project as `tms99105a_flow_chart-01..05` (01–03 JPG, 04–05 PDF).

**Verification status (2026-12-10):** pages 2 and 3 (manual pp. 6–7) re-checked against the uploaded scans. Pages 1, 4 and 5 are still as read from the earlier screenshots.

## Main loop

- **B (page 2):** fetch the next instruction (PC ← PC+2), then complete the current instruction (write results).
- **D** (attached-processor return) joins just after the write-back, so it goes straight into the arithmetic-fault check.
- **C** (fetch using a new PC, i.e. after a context switch or trap) joins **below** the arithmetic-fault and interrupt checks, at the privileged-opcode check. A newly loaded context is not checked for an arithmetic fault or a pending interrupt before its first instruction starts. *(Verified on page 2.)*
- **Arithmetic fault** (ST4 AND ST10): set EIST4. Trap only if interrupt mask ≥ 2 (the "mask < 2?" NO branch). If the mask is < 2 the flag is set, but execution continues. Trap path goes through PC−2, then E. *(Verified.)*
- **Active interrupt request** (locked in on the previous pass through A): YES → PC−2 → E. *(Verified.)*
- **Privileged opcode violation:** set EIST14. Trap only if mask ≥ 2, otherwise continue. This path joins the left trunk **below** the PC−2 box, so the PC is not backed up. *(Verified.)*
- **MID opcode, or APP true during instruction fetch:** YES → F. NO → A.

## Interrupt sampling (page 3, connector A → B)

Start execution: update PC if jump, fetch operands. Then, in order:

1. Exiting Macrostore without checking interrupts (>0384)? YES → straight to B.
2. Exiting Macrostore with ILLOP? YES → **lock in** an interrupt request directly (no mask test).
3. NMI active? YES → go straight to the request test, skipping the XOP/BLWP/X test.
4. XOP, BLWP or X? YES → straight to B (no sampling).
5. NMI, external or internal interrupt request? NO → IDLE test.
   YES → "Enabled by interrupt mask?" — **as drawn, NO → lock in, YES → continue without locking in.** *(Verified that this is how it's drawn.)*
6. IDLE instruction? YES → loop back to step 5 (stall until a request). NO → B.

So: an active NMI is still taken after XOP, BLWP or X. *(Verified.)*

## Interrupt entry (priority order as drawn, from the earlier screenshots)

| Source | Vector | New mask |
|---|---|---|
| Reset | >0000 | 0 |
| NMI | >FFFC | 0 |
| Internal (level 2) | >0008 | 1 |
| External level 0 | >0000 | 0 |
| External levels 1–15 | 4 × IC0–3 | level − 1 |

The context switch reads the new WP and PC, saves the old WP, PC and ST in WR13–15, clears ST7–11 and loads the new mask. Reset also clears ST and the error flags. After a Reset or ILLOP trap, NMI is checked before the first handler instruction.

## MID / attached processor / Macrostore (pages 4–5, not yet re-checked)

- The attached processor gets the first chance at a MID, then Macrostore (if enabled).
- In Macrostore, >0380 exits with interrupts checked, >0384 exits without checking, and >0382 sets ILLOP (EIST13).
- A 32-bit opcode with an illegal second word does PC−2 before entry.
- The attached-processor return rejoins at D, so a status it modified can raise an arithmetic fault.

## Decisions for the FPGA model (Claude's recommendations, not verified on silicon)

1. **Page 3 "Enabled by interrupt mask?" branches are an erratum.** Implement **YES = lock in, NO = ignore** (Section 4.1). Confirmed that the scan itself has them reversed, so this is a drawing error, not a misreading.
2. **Privileged-opcode violation — model per Section 4.4.4.** Evidence reviewed 2026-12-10 (details in `990-family-reference-findings.md` §4):
   - TMS99105A §4.4.4 (primary, most specific): the offending instruction "is permitted to complete any operand fetches it requires", all further writes to the I/O space are inhibited, and the level-2 trap follows when the instruction completes, unless the mask is 0 or 1.
   - TMS99105A §6 and §10.5, the flowchart, the 990 manuals, and a third-party TMS99000 textbook (§7.16, "fetched and decoded but not executed") all describe the same visible result in coarser terms: the privileged effect doesn't happen and a level-2 trap follows.
   - Model: operand fetches and their address side effects (autoincrement) happen; I/O writes and privileged state changes (interrupt mask, ST, map) are suppressed; PRIVOP (EIST14) is set; the trap is mask-gated; the saved PC points to the next instruction (no PC−2).
   - The only observable difference from "aborted" is autoincrement on an LDCR source operand (e.g. `LDCR *R3+` to a privileged address in user mode). Worth one silicon test if a real 99105A is ever available.
3. **Arithmetic-fault and privilege traps are mask-gated (mask ≥ 2).** With mask 0 or 1 the EIST flag is set and execution continues; the trap fires later, when the mask is raised. Model the EIST bits as a pending internal level-2 request, not as an immediate trap.
4. **Connector C skips the fault/interrupt checks** for the first instruction after a context switch. Preserve this: it guarantees one handler instruction (typically LIMI) runs before re-entry.
