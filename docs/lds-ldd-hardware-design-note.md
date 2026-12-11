# Implementing LDS and LDD in Hardware

Design note for the TMS99105A FPGA core.

> **Recovered copy.** Recovered on 2026-12-09 from the chat "TI TMS9900 FPGA implementation" (originally the Claude Doc https://claude.ai/artifact/SEsjEKpBPNQWJCs3TfX2rP). Decision by the user: support LDS and LDD directly in hardware rather than through MID/Macrostore. The opcode encodings were checked against Appendix B on 2026-12-09.

> **Update 2026-12-10: the 990 LDS/LDD are a different instruction.** The 990/10 and 990/12 Assembly Language Reference Manual (§3.74–3.75) defines LDS/LDD with a general source operand that points to six words, which are loaded into **map file 2**; the next instruction's source or destination is then mapped through map file 2. The 99110A form described below (no operand, invert PSEL) is only the special case with operand R0. This note's design gives 99110A compatibility but **not** 990/12 binary compatibility. See `990-family-reference-findings.md` §3 and the "Decision needed" section below.

Implementing LDS and LDD directly in hardware is cheap. In the 99110A they are Macrostore-emulated only because on-chip ROM is the place to add instructions to that part. In our core, mapper selection is a few gates in the address path.

## What the hardware needs (99110A form)

- **Two flags,** one for LDS and one for LDD. Each clears when the following instruction completes, and both clear on any context switch. Appendix B's chaining rules fall out of two independent flags. LDD then LDS (or the reverse) makes both operands long-distance. In LDS then LDS, the first LDS has no effect, and the same holds for LDD then LDD.
- **Opcode decode:** LDS = >0780 and LDD = >07C0 (**verified**: Appendix B bits 0–9 are 0000011110 and 0000011111). Table 7 says these opcodes must not be used as MID opcodes, so hardware decode removes them from the MID list.
- **Interrupt inhibit:** interrupts are held off until the following instruction has finished. (Same on the 990.)
- **Privilege:** in user mode (ST7=1), LDS and LDD raise the privileged-opcode violation. (Same on the 990.)

## How the flags act on the mapper

In the original, a long-distance access inverts PSEL during the source or destination operand cycle. In our mapper this becomes "use the user map set for this operand access" while the CPU is in kernel mode. This is the PDP-11 MFPI/MTPI behavior.

- Only operand cycles (SOP and DOP) are affected. Instruction fetches and the immediate and symbolic address words are not.
- Register-direct operands are unaffected.
- With indirect or autoincrement addressing, the register is read from the kernel workspace, and only the operand access goes through the user map.
- For single-operand instructions, the operand counts as the source, so LDS applies and LDD does nothing.

## The 990 form (from the Asm Ref, 2026-12-10)

- Encoding: Format 6, >0780 / >07C0 with Ts and S fields. `LDS @SIXWD` is >07A0 followed by an address word.
- Action: read six words at the effective address into map file 2 in the order L1, B1, L2, B2, L3, B3 (one's-complement limits, 11-bit bias; protect bits 14–15 in the limit words). Then map the next instruction's source (LDS) or destination (LDD) through map file 2.
- Not applied when the next operand is register direct; for LDS, also not when the next instruction is B, BL or BLWP (the 990/10A, emulating in Macrostore, does map BLWP's source).
- Requires map enable (CRU >1FA0 bit 4).
- 990/12 chaining: the six-word fetch of a second LDS/LDD is itself long-distanced by the first (the 99110A manual's footnotes on LDS-LDS and LDS-LDD-LDS).
- 990/12 hardware LDS reads map file 2 via a dedicated signal (LDIST) on the SMI board.

## Decision needed

1. **Which form does the hardware implement?** Options:
   - **99110A only** (this note's design). 990 binaries using LDS/LDD with an operand trap to MID and need a Macrostore or MID-RAM routine, as on the 990/10A.
   - **990 only**: needs a 990-style map file 2 and is incompatible with 99110A software that uses the operand-less form… although the operand-less form is just `LDS R0`, which under 990 rules loads the map from R0–R5 and is then a no-op for register-direct operands, so 99110A code would silently misbehave.
   - **Both, chosen by a mode bit** (e.g. a "990 mapper mode" that also enables LMF and the 990 segment mapper).
2. This ties to decision 8 (990/10–12 binary support) and to the mapper design: 990 binaries expect the 990 three-segment map files 0/1/2 and LMF, not a page mapper.

## Interactions to keep

- **Precise faults:** the saved PC must point at the start of the prefix chain. A hardware register records the address of the first prefix. This mirrors the manual's Macrostore convention, which saves the first prefix address + 2 at Macrostore >0004.
- **MID-emulated instructions after a prefix:** the flags appear in WR3 bits 0–2 on Macrostore entry, using the manual's encoding (111 none, 110 source, 011 destination, 010 LDD then LDS, 000 LDS then LDD, 100 LDS twice). The flags clear on exit via >0380 or >0382 and persist on >0384.
- **Macrostore accesses:** SOP and DOP cycles from Macrostore get the user map when a flag is active (needed for EVAD-based emulation).
- **Workspace cache, if adopted:** the 990/12 had a documented bug where LDS addressing R8 or above dumped the workspace cache into the instruction stream. Test LDS/LDD with every operand mode against the cache.

## Open items

- The form decision above.
- Decide whether the first-prefix address register is architecturally visible or internal only.
