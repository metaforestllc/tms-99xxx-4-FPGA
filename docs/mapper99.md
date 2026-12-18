# The 99000-style mapper (99115A, mapper setting 1)

Design note, 2026-12-17. Mapper setting 1 is a setup field under code 4 (decision 73, spec §6.9). **The user decided (decision 81):** the faithful TIM99610 of section 2, its registers on the CRU at >9F80–>9F9E, no instruction/data split for now, and notes on later modes for protection and instruction/data separation (section 6). The rest of the detail is Claude's design. Built: spec §8.7.

## 1. What TI's 99000 systems did

The TMS99105A and TMS99110A have no mapper. The data manual (DM §3.2.3, B.3) gives three ways to reach past 64 KB, all outside the chip:

- **Paging on PSEL.** PSEL is ST8 inverted on every memory cycle (decision 79 keeps it on our bus). Used as a 17th address bit it gives two 64 KB pages. RTWP, XOP, interrupts and I/O force PSEL high; LDS and LDD invert it for the next instruction's source or destination operand.
- **Functional segmentation.** The bus status codes tell instruction fetches (IAQ, IOP) from data accesses, so a board can split instruction and data space.
- **The TIM99610 (SN74LS610) mapper**, DM §3.2.3.3 and Figure 14:
  - 16 map registers of 12 bits, selected by the processor's top four address lines A0–A3;
  - the selected register's 12 bits replace A0–A3, giving a 24-bit address on 4 KB pages (16 MB);
  - its map-mode input MM is wired to PSEL: with PSEL low (ST8 = 1) it maps, and with PSEL high (ST8 = 0, vectors, XOP, interrupts) it passes A0–A3 through unchanged, the upper 8 output bits 0, so the address lands in the first 64 KB;
  - the board decodes the 610's registers wherever it likes, and they are read and written over the data bus;
  - no protection, no fault, one set of registers.

LDS and LDD on the 99110A exist for this arrangement (DM B.3): supervisor code runs unmapped (ST8 = 0), and an LDS or LDD makes one operand go through the user's map (PSEL inverted).

The current setting 0 already follows the same PSEL rule, with 990 map files in place of the 610's registers: code 4 uses map file 0 when ST8 = 0 and map file 1 when ST8 = 1, and LDS and LDD switch to the other one (spec §6.9, §8.6).

## 2. Proposal: a TIM99610 inside the core

Setting 1 becomes a model of a 74LS610 wired as in DM Figure 14.

- **Registers:** 16 page registers, R0–R15. Bits 4–15 are the 12-bit frame, physical address bits 23–12. Bits 0–3 are reserved: they read back as 0 and are ignored on write (section 5, question 2 asks whether to use them).
- **Translation when mapping:** physical = frame(R[A0–A3]) << 12 | A4–A15.
- **When it maps:** map enable on (CRU >1FA0 bit 3, the same bit as for setting 0), and PSEL low for that cycle, i.e. the cycle's effective ST8 = 1 after the PSEL rules (forced high for vectors, XOP and I/O, inverted by LDS and LDD). That is the same signal as the PSEL pin on the external bus (decision 79), so a board's external 610 and the internal one would agree.
- **Pass-through:** with map enable off or PSEL high, physical = logical, bits 23–16 zero (the 610's pass mode).
- **No mapping errors.** A frame with no memory behind it gives a TILINE timeout, as any missing address does (spec §9). A frame with bits 23–21 set reaches nothing in this RTL (21-bit physical space), as with the disk's DMA (decision 75).
- **Registers in the CRU** at the map-chip range used by setting 0: R*n* at R12 = >9F80 + 2*n* (>9F80–>9F9E), parallel word transfers (LDCR/STCR with R12 bit 0 set, as in spec §8.6), privileged from >9C00 up. Setting 0's map files sit at >9F80–>9FAA, so the two layouts overlap; only one applies at a time. Under setting 1 a write to >9FA0–>9FAA reaches nothing.
- **Reset:** registers cleared by a hard reset; a restart under code 4 keeps them (the BIOS doesn't touch them). With all registers 0 and mapping on, every user page maps to physical page 0, so software loads the registers before turning mapping on.
- **LMF** stays a MID under code 4 (DM §10.5.18), and the 990's map file 2 is unused, as now.

### Cost

16 × 12 flip-flops (192) or one small distributed RAM, a 16-way 12-bit multiplexer on A0–A3, and the CRU decode. It shares the mapper's output path with setting 0. Expect a few hundred LUTs.

### What it is for

- 99000 software written for a TIM99610 board runs unchanged.
- An OS for the 99115A gets the 99000's model: an unmapped 64 KB supervisor and a mapped user space of 16 × 4 KB pages placed anywhere in 16 MB, with LDS and LDD for copyin and copyout.

What it does not give: protection. A user program can't reach the registers (CRU >9C00 and up is privileged) or turn mapping off, but every page it maps is readable, writable and executable, and a frame with no memory gives a timeout rather than a fault the OS can recover from.

## 3. What changes

| Where | Change |
|---|---|
| `rtl/mapper.v` | a 610 mode: the page registers, the A0–A3 lookup, the PSEL condition; chosen by `s99_map` = 1 |
| `rtl/core.v` | the CRU decode of >9F80–>9F9E for setting 1 (the existing map-chip path, spec §8.6) |
| `rtl/crusys.v` | nothing new (it already gives `s99_map`) |
| tests | `sw/rtl/t_99map.asm`: register write and readback; user-mode mapping through each register; pass-through for vectors, XOP and ST8 = 0; LDS and LDD from supervisor to a user page; map enable off; a timeout from an empty frame |
| docs | spec §6.9 and a new §8.7; `bios/README.md` (mapper 1 now differs from 0); decision log once the user decides |

## 4. Things this leaves alone

- The 10A mapper (setting 0) and the 990 personalities.
- PSEL on the pin (decision 79): unchanged in every setting.
- Mapper setting 2 (none).
- Functional segmentation (instruction and data spaces from IAQ/IOP). It could be added later as a second set of 16 registers for instruction fetches.

## 5. Questions put to the user (answered by decision 81)

1. **Faithful 610, or extended?** The proposal is the faithful one: one set of 16 registers, mapped only when PSEL is low, no protection. The alternative adds what a protected OS needs: a valid bit and a write-protect bit per page (in bits 0–3), a mapping error on a violation, and perhaps a second set for the supervisor so it can be mapped too. The extension can be added later in the reserved bits without breaking 610 software, as long as a register with bits 0–3 = 0 behaves as the 610.
2. **Register place.** >9F80–>9F9E (the map-chip range, CRU, decision 74's style) as proposed, or memory-mapped as many 99000 boards did?
3. **Instruction and data spaces** (DM §3.2.3.2): leave out for now, as proposed, or include a second register set selected by instruction fetches?

## 6. Later mapper modes (notes, at the user's request)

**Decided (decision 83):** protection (6.1, without restartable faults and without the mapped supervisor) and instruction/data separation (6.2, with an "LDS/LDD to I space" bit) are options of mapper setting 1, at >7F40 bits 4–6; the design as built is in `rtl1-core-spec.md` §8.7. Restartable faults and a mapped supervisor followed as decision 85 (BIOS-selectable options, >7F40 bits 7 and 8; spec §8.7, §8.8). The notes below are the proposals the decision was made from.

Both would be new values of the mapper setting (bits 1–2 of >7F40 have one value left, 3; a wider field would need a layout change) or options of setting 1. Either way a register whose new bits are 0 must behave as the 610's, so 610 software keeps running.

### 6.1 Protection

What a protected OS (a Unix with demand paging or just memory protection between processes) needs that the 610 lacks:
- **Per-page bits** in the reserved bits 0–3: valid (V), write-protect (W), and perhaps execute-protect (X, using the IAQ/IOP distinction the core already has). With the polarity chosen so that 0 means allowed (for example bit 0 = not valid, bit 1 = write-protect), a 610 register with bits 0–3 = 0 maps as now.
- **A fault** on a violation: the 990's mapping error (error register bit 11, level 2) is already there, with the 990's handling: the instruction is abandoned and no later write happens (spec §8.4). The handler needs the faulting logical address and the kind of access: a fault address register and a status word at spare control-block addresses.
- **Restartable faults** for demand paging: the saved PC must point at the faulting instruction (or its LDS/LDD prefix), with autoincrements undone or not yet done. This is the costly part, the same open item as spec §8.4 and §8.5 "precise behaviour"; protection without demand paging doesn't need it.
- **A mapped supervisor** (optional): a second set of 16 registers used when PSEL is high, so the kernel need not live in the first 64 KB physical. The vectors at >0000 and the LOAD vector need fixed mappings or a rule (the 610's pass-through for vector fetches) to keep reset and interrupts safe.
- Cost: 4 more bits per register (or 64 more flip-flops), a check beside the lookup, and the fault registers. A second set doubles the registers.

### 6.2 Instruction and data separation

The DM's functional segmentation (§3.2.3.2): instruction fetches (IAQ, and IOP for the instruction's immediate words) and data accesses go to different spaces.
- **As a 610 extension:** a second set of 16 registers for instruction fetches while mapping (PSEL low); data accesses use the first set. A program then gets 64 KB of code and 64 KB of data, as a PDP-11 with separate I and D space, which V6 and V7 Unix know how to use.
- **What decides "instruction":** the core's access kind (`m_kind` IAQ or IOP) is already on every memory request; the mapper would take it as an input. Immediate operands (IOP) count as instruction space, as on the 99000 bus.
- **LDS and LDD** go to the data set. A way to write into instruction space (for loading programs) is then needed: either the supervisor's pass-through, or an "LDD to I space" control bit.
- Cost: 16 more registers and a select on the access kind.
