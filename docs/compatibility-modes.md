# Compatibility model: 990 first, with a mode register for conflicts

User decision (2026-12-10): the core should run 990 code as well as 9900 and 99000 code, so it leans into the 990 behaviour and hardware, with a "metaregister" to enable features where the 990 and the 99000 conflict.

Sources: `990-family-reference-findings.md`, the TMS99105A data manual, the 990/10A General Description (2302633-9701, Feb 84, OCR'd), the 990 Assembly Language Reference (2270509-9701A), sim990 source (1.5.0 read first; 3.6.0 used for tests, see `sim990-reference-model.md`).

## Where the families already agree (no mode needed)

- **9900 code** runs as-is: the 9900 instruction set is a subset of the 990/10. (9900 *systems* also depend on board hardware such as the TMS9901; that's outside the CPU, so decision 2 stands.)
- **99105A/99110A instructions are a subset of the 990/12's, with the same opcodes**, as far as checked:
  - 99110A single-precision floating point matches the 990/12 encodings (AR >0C40, CIR >0C80, SR >0CC0, MR >0D00, DR >0D40, LR >0D80, STR >0DC0; CRI >0C00, NEGR >0C02, CRE >0C04, CER >0C06). Checked against sim990's decoder.
  - BIND, DIVS, MPYS, LST, LWP, BLSK, TMB/TCMB/TSMB, AM/SM, SLAM/SRAM all exist on the 990/12 in sim990. Opcode-by-opcode verification is still to do.
  - 99110A CR (>0301) and MM (>0302) sit in the 990/12's *illegal* opcode range (Table 3-3: >0301–>030F), so they don't collide with anything.
- **Status register:** ST0–ST8 the same; ST8 is "map select" on both (the 99000 outputs it inverted on PSEL); ST10 overflow-interrupt enable on the 10A, 12 and 99000; ST11 enables Macrostore (99000, 990/10A) or WCS (990/12) for XOP.
- **Error status register at CRU >1FC0:** bit positions agree (AF bit 4 = >1FC8, ILLOP bit 13 = >1FDA, PRIVOP bit 14 = >1FDC). The 990 adds mapping error (11), memory error (12) and TILINE timeout (15); bits 0–1 are a CPU ID.
- **Vectors:** the 99000 NMI vector >FFFC is the 990 LOAD/restart vector. Level 2 = error interrupt on both.
- **Privileged I/O range:** the 990's "CRU ≥ >E00 bit address" (base ≥ >1C00) is the bottom of the 99000's >1C00–>7FFE range.
- **CRU instruction semantics** (see "CRU transfers" below): LDCR/STCR with byte operands for 1–8 bits and word operands for 9–16 are identical on the 990 and the 99000.

## CRU transfers

### Decided: single- or multiple-bit access, no bit-serial shifting (decision 24)

The core's CRU supports **single-bit and multiple-bit reads and writes as native operations**. It does not reproduce the original bit-at-a-time serial transfer. User's reasoning: since the core isn't copying the 99xx single-bit-only behaviour, questions about how the 990 sequenced serial transfers are moot.

- **SBO, SBZ, TB:** one bit, as always.
- **LDCR / STCR, 1–16 bits:** one CRU transaction carrying the whole field: base bit address (from R12), width (1–16), and the data. No shifting loop, no per-bit cycles.
- **99105A bit-parallel space (MSB of the address = 1):** byte and word transfers as on the 99105A; these are already one transaction.
- **Memory side unchanged:** operand is a byte for 1–8 bits and a word for 9–16; status and parity as the manuals say; autoincrement by 1 or 2. This is ISA behaviour, not I/O behaviour, so it stays exact. (The core follows the manual here, including for a 1-bit transfer.)
- **Bit order is preserved:** the operand's LSB goes to the lowest CRU address (R12), as on every 9900-family part, so software sees the same bit-to-address mapping.

Proposal: the compatibility rule for device models, internal and on the platform:
- **A multiple-bit write must leave the device as if the bits had arrived one at a time in ascending address order.** This matters for devices with side effects keyed to a particular bit. The TMS9902 is the first case: its control, interval and rate registers load through LDCR and its register-select flags clear automatically when the register's last bit is written. V6's 9902 driver (`drv_tty9902.c`) uses 8-bit and full-width LDCR for exactly this. An internal 9902 model receiving the whole field at once applies it in bit order; nothing visible changes.
- **A multiple-bit read samples all bits in the same transaction.** On the original, bits were read a few clocks apart. No 990 or 99000 software is known to depend on that skew.
- This is also a first step on the project goal of improving the CRU I/O architecture: platform devices can be designed as ordinary 1–16-bit registers on the CRU, read or written in one bus transaction, instead of shift-register logic.

### Background: what the originals did (checked 2026-12-10)

- **990/10 and 990/12: serial only.** LDCR/STCR moved 1–16 bits (count 0 = 16) one bit at a time between memory and consecutive CRU bits starting at R12. The CRU address is R12 bits 3–14, i.e. **12 bits (4096 CRU bits, bases >0000–>1FFE)**; the upper R12 bits are ignored (Asm Ref §3.73).
- **990/10A: 15-bit CRU, plus a bit-parallel space on the processor board only** (10A General Description §1.5.6): 32,768 output and 32,768 input bits like the 99000; with the address MSB = 1, LDCR/STCR transfer in parallel in two or three clocks over the on-board data bus (used for the map chip and diagnostics). **Off the board, only the 12 low CRU bits exist** and there are no parallel transfers. TI warns that R12 values with any of the three MSBs set "may cause erroneous results" because the 10A uses them internally.
- **99105A:** the same 15-bit serial space and bit-parallel space (MSB = 1) as the 10A, on the external bus. Byte transfers use CNT 0010/0011, words 1010/1011 (other CNT values reserved).
- In 990/10 and /12 personalities, external CRU devices should only see 12-bit addresses, as on the real machines (conflict 9).

### sim990 note (code reading, not run)

sim990 3.6.0 (`proc4op` in `simops.c`) uses a byte memory operand only for counts 2–8 and a **word operand for a count of 1**; the Asm Ref says 1–8 use a byte. The core follows the manual, so this only matters when comparing traces with sim990 (one-bit LDCR/STCR with a memory operand). Low priority; filter it in differential tests if it ever shows up.

## The 990/10A CRU map (10A General Description, Table 1-4)

| CRU base | 10A use |
|---|---|
| >0000–>02FE | Main chassis |
| >0400–>06FE, >0800–>0AFE, >0C00–>0EFE, >1000–>12FE, >1400–>16FE | Expansion chassis 1–5 |
| >1700–>173E | On-board asynchronous EIA port (TMS9902) |
| >1740, >1742, >174C, >174E | EIA port control: DTR / ring indicator, analog loopback, interrupt enable, comm enable |
| >1800–>1AFE | Expansion chassis 6 |
| — | *Writes above >1C00 are privileged* |
| >1C00–>1EFE | **Expansion chassis 7** |
| >1EC4–>1ECE | External instructions (overlap chassis 7) |
| >1FA6 | Map enable |
| >1FBF | CRU chip loopback mode |
| >1FC0–>1FDE | Error status register |
| >1FE0–>1FFE | Front panel |
| >7800–>781E | **Diagnostic loopback** (on-board, 15-bit space) |
| >9F80–>9FFE | **Map chip registers** (bit-parallel space) |
| >FAFE | Self-test register (input) / diagnostic control (output), bit-parallel; bit 2 enables the scratch-pad RAM at memory >FA00–>FAFF |

Notes:
- Chassis numbering and bases differ from sim990's expansion-chassis CRU registers at >1F00/>1F20; the 10A table is the authority for the 10A personality.
- **The 10A map chip is reachable directly through parallel CRU at >9F80–>9FFE.** The 10A's Macrostore implemented LMF/LDS/LDD by writing it. We implement those instructions in hardware (decision 9), so ordinary 10A software never needs the map chip registers. 10A diagnostics (and possibly 10A-specific system code) might. Open question: emulate the >9F80 map chip registers in the 10A personality, or leave them undefined until software turns up that uses them. The 99115A personality has them, with the 99000's bit-parallel I/O, as its way to load map files (decision 71; spec §8.6); the layout there is Claude's, so 10A software that writes the real chip may expect another.

## Real conflicts (candidates for mode bits)

| # | Feature | 990 behaviour | 99000 behaviour | Proposed default |
|---|---|---|---|---|
| 1 | LDS/LDD | Operand → six words into map file 2; next operand via map 2; not applied to B/BL/BLWP | No operand; invert PSEL (use other map) for next operand | 990 |
| 2 | Memory mapper | Map files 0/1/2 (three limit/bias segments each), LMF, map enable at CRU >1FA0 bit 3/4, TPCS >F800–>FBFF → top of TILINE under map 0, loader ROM at >FC00 | PSEL (= ¬ST8) to an external page mapper (74LS610) | 990, extended (see below) |
| 2a | Logical >F800–>FFFF (TPCS window) | Internal: TILINE-style devices and scratch RAM at >F800–>FBFF; boot ROM overlay or 990-style platform ROM at >FC00–>FFFF | Plain memory, including the NMI vector at >FFFC | **Decided (decision 30):** decoded in the 990 personalities only; the 99000 personalities get a clean 64K |
| 3 | Undefined opcodes | 990/12 extended instructions (string, BCD, double FP, CRC, XV/XF, etc.) execute; anything else is an illegal-op level-2 error | MID trap to Macrostore / attached processor, which can define custom instructions | 10A behaviour (MID) at reset; 990/12 set behind the /12 preset |
| 4 | Privileged-instruction violation | 990 manuals: privileged instruction not executed, PRIVOP set at fetch, level-2 trap. sim990 3.6.0 detail (not confirmed on hardware): non-CRU privileged instructions stop after the opcode word (no operand fetch, no autoincrement, saved PC = word after the opcode); CRU instructions fetch operands; PRIVOP always set, interrupt only if mask ≥ 2 and not raised later | Operand fetches complete; I/O writes suppressed; PRIVOP always set; trap when mask ≥ 2, or later when the mask is raised; saved PC = next instruction (decision 11) | 99000 (decision 11); 990 variant only if software needs it |
| 4a | User-mode CRU input at ≥ >1C00 | TB and STCR are both violations; the input is suppressed (sim990 3.6.0: TB leaves EQ alone, STCR stores 0) | **TB is not privileged.** STCR is a violation "after execution of the instruction" (§10.5.7): the input completes and is stored, then PRIVOP and the trap follow | **Metaregister bit (decision 15).** The bit decides TB, and whether STCR's input is suppressed or completed. Proposed: set by the 990 presets, clear by the 99105A/99110A presets |
| 5 | User-mode RTWP | Loads ST0–6, 10 (sim990 3.6.0 agrees) | Loads ST0–5, 10; clears ST6 | 99000 |
| 6 | CPU ID in >1FC0 bits 0–1 | 00 = /10, 10 = /10A, 01 = /12 (sim990 reads back >0000 / >0002 / >0001 in the low bits) | none in the DM; the 99115A reads 11, >0003 (decision 82) | Reflects selected personality; 10A at hard reset |
| 7 | 990/10A quirk: BLWP after LDS maps source via map 2 | 10A only | — | Off (follow /10 and /12), even in the 10A personality |
| 8 | Macrostore vs WCS on XOP with ST11 = 1 | 990/12: WCS microcode; 990/10A: Macrostore (no XOP routines) | Macrostore | Macrostore |
| 9 | CRU address width seen by external devices | /10, /12: 12 bits (wraps above >1FFE). /10A: 15 bits on board, 12 bits off board | 15 bits serial + 15 bits parallel, all external | Per personality; the core control block (>7F00–>7FFE) is never wrapped (decision 23) |
| 10 | LREX | 990/10A: raises NMI (restart) | User-defined external instruction (output at >1EC E) | LREX → NMI in the 990 personalities only (used for the 990 platform hand-over, `boot-sequence.md`) |

Item 3 is the one with real reach: a 99000 system that put its own macros on MID opcodes the 990/12 defines would break. A mode bit choosing "990/12 instruction set" or "MID trap" for that opcode range covers it.

Item 4 only matters to software that traps and resumes privileged instructions (an emulating supervisor). For ordinary operating systems, which treat a violation as fatal to the user process, the 990 and 99000 forms look the same.

### Item 4a: privileged CRU input bit (decision 15)

Corrected 2026-12-10: the 99105A does treat STCR to the privileged range as a violation (§10.5.7); only TB is unprivileged. The earlier note that the 99105A privileges "outputs only" was wrong for STCR.

- **Bit clear (99105A):** TB at any address runs normally in user mode. STCR at ≥ >1C00 reads the I/O, stores the result and sets status, then raises PRIVOP and the mask-gated trap (saved PC = next instruction).
- **Bit set (990):** TB and STCR at ≥ >1C00 in user mode are violations with the input suppressed: TB leaves EQ unchanged; STCR either leaves its destination unchanged or stores zero as sim990 does (open detail). Other handling per decision 11.
- Same >1C00 boundary as the output check, so one comparator serves both. With decision 24, the check is made once per transaction on the field's base address (and, proposal, its last bit, so a field that straddles >1C00 is still caught). (The 10A manual's map says only *writes* above >1C00 are privileged; for the 10A personality that matches the 99105A on TB, and the STCR rule needs checking against the 10A.)

## External bus and TILINE (decision 17)

- No TILINE on the external bus. The few surviving TILINE devices aren't worth the pins, and none would work with the 99105A-style bus anyway.
- 990 TILINE devices the software expects (first: the disk controller at TPCS >F800) are **internal peripherals**: register-compatible models that sit in the TPCS window (>F800–>FBFF under map 0, the top of the 990 physical space), raise their 990 interrupt levels, do their DMA into mapped memory over the internal bus, and are backed by modern storage (SD card). In the 99000 personalities the TPCS window is not decoded (decision 30), so these devices need another way in there if a 99000 platform wants them (open).
- The external bus is the non-multiplexed memory/I/O bus (decision 16). External memory provides the bulk RAM V6 needs (≥ 512 KB, so at least 19 byte-address bits; the 990's full physical space needs 21). External CRU transactions carry a whole 1–16-bit field (decision 24).

## Metaregister

### Placement (decisions 18 and 23)

The register sits in privileged CRU space, away from every known device (decision 18). Known users of the privileged serial range >1C00–>7FFE:

| CRU base | User |
|---|---|
| >1C00–>1EFE | 990/10A expansion chassis 7 |
| >1EC4–>1ECE | 99000 and 10A external instructions (IDLE, RSET, CKON, CKOF, LREX) |
| >1EE0–>1EFE | TMS9995 on-chip flag register (Powertran Cortex; V6 TI_CTX build) |
| >1F00, >1F20 | Expansion chassis CRU registers in sim990 |
| >1F40 | listed as used in the 990 notes (owner not recorded) |
| >1F80 | 990/12 breakpoint register |
| >1FA0 (>1FA6) | 990 map control / 10A map enable |
| >1FBF | 10A CRU chip loopback mode |
| >1FC0 | error status (990 and 99000) |
| >1FE0 | 990 front panel; 99000 "interrupt bits" |
| >2000–>77FE | outside the 990/10 and /12 CRU space (12-bit); unused on the 10A as far as its CRU map shows |
| >7800–>781E | **990/10A on-board diagnostic loopback** (15-bit space) |
| >7820–>7EFE | unused as far as known |

Corrected 2026-12-10: the earlier version of this table said nothing in the 990 family used >2000–>7FFE. That holds for the /10 and /12, but the 10A has a 15-bit CRU and uses >7800–>781E on board. The control block at >7F00–>7FFE still doesn't collide with anything listed.

**Decided (decision 23):** the core control block is **>7F00–>7FFE**, at the top of the privileged serial space, with the metaregister at the very top.

| Base | Register | Status |
|---|---|---|
| >7FE0 | **Metaregister** (bits >7FE0–>7FFE): personality preset and per-conflict bits, read/write | Decided |
| >7FC0 | Core ID, version and status, read-only; includes the "cold start" bit (`boot-sequence.md`) | Proposal |
| >7F00–>7FA0 | Reserved for core control: boot ROM overlay on/off, the 99000 platform hand-over command, workspace cache, internal peripherals, etc. | Reserved |

Software reaches the metaregister with an ordinary 16-bit LDCR/STCR, R12 = >7FE0, which is a single CRU transaction (decision 24). (">7FFF" is not a separate address: CRU addresses are even and R12 bit 15 is ignored, so it is the same as >7FFE, the metaregister's last bit.) Single-bit SBO/SBZ/TB on individual metaregister bits also work.

Rules that go with it (decision 23):
- **Decoded in every personality.** The core always forms a full 15-bit CRU address from R12, whatever the personality. A real 990/10 or /12 (and sim990, `devaddr & 0x1FFE`) keeps only 12 bits and so wraps >7F00–>7FFE onto >1F00–>1FFE. The core must **not** apply that wrap to the control block, or the register would vanish once a 990 personality is selected. Whether other addresses ≥ >2000 wrap in 990/10 and /12 personalities is a separate, low-stakes choice (proposal: don't wrap; only broken 990 software would notice).
- **No impact on legacy software.** 990, 9900 and 99000 software doesn't know the block exists and never addresses it. Only our boot ROM, storage loaders and platform ROMs use it.
- **Check before writing** (proposal). On a real 990/10 or /12, or sim990, the wrap sends the metaregister (>7FE0) to the **front panel at >1FE0** and the core ID (>7FC0) to the **error register at >1FC0**. (On a real 10A, >7F00–>7FFE is in its 15-bit space but unassigned; the result of reading it is unknown.) So code that writes the metaregister should first read the core ID and check its signature; elsewhere the check fails and the code skips the write.
  - **Signature rule:** the core ID word should have CRU bits 2 and 3 set, numbered as the 990/10A numbers its error register (decision 51): value >000C in an STCR 16. In the error register those two bits are never set: sim990 only ever puts the CPU ID (>0001 /12, >0002 /10A) in the low four bits. Still to confirm against the 990 and 99105A manuals that bits 2–3 are unused there too.
- **sim990 can't exercise the block** unless patched to decode >7F00–>7FFE before its 12-bit wrap. Needed before metaregister behaviour can be tested there.
- **Privileged access only** (it's in >1C00–>7FFE already); a user-mode STCR of it follows item 4a like any other privileged input.

### Reset and persistence (decisions 18, 19 and 30)

- **Hard reset (power-on, RESET pin) zeroes the metaregister, and zero = the 990/10A personality** (decision 19).
- **Reboot and warm start leave it as set** (decision 19): the 990 LOAD restart (= 99000 NMI, vector >FFFC), the RSET instruction, and any software-initiated reboot. The user's reason: selecting a personality then needs only a boot loader on persistent storage, not a new ROM image.
- **On a cold start, the platform ROM's location sets the personality** (decision 30): a ROM at the top keeps a 990 personality (10A unless its flags ask for /10 or /12); a ROM at the bottom selects a 99000 personality (99105A unless its flags ask for 99110A); no ROM leaves 10A for storage boot. Details in `boot-sequence.md`.

How that works in practice (Claude's notes on the consequences):
- **Boot flow:** hard reset → 10A personality → internal boot ROM probes for a platform ROM (`boot-sequence.md`); if one is found, its location (and flags) set the personality and it is entered by its own machine's cold start; otherwise the ROM boots a loader from storage → that loader may write the metaregister (e.g. /12 preset) and warm-start → the ROM runs again in the chosen personality and boots the OS.
- **The internal boot ROM writes the metaregister in one case only:** on a cold start, to apply the personality the found platform ROM asks for. Otherwise it never writes it, so a loader's or platform's choice survives a warm start.
- **The boot ROM must run in every 990 personality,** since a warm start can re-enter it with any 990 preset set. It should stick to the instructions and devices common to all of them (the 990/10 subset, map file 0, the disk at >F800, the console), which `boot10a.asm` already does. In the 99000 personalities the boot ROM overlay isn't decoded at all (conflict 2a), so it is never re-entered there; a 99000 platform that wants to come back to it first selects the 10A personality.
- **Recovery:** a loader that selects a bad personality can be undone only by a hard reset. Worth a front-panel or board-level reset input that is clearly a hard reset, separate from the LOAD/restart input.
- **What counts as hard reset** needs pinning down for the FPGA: power-on and the RESET pin, and also FPGA reconfiguration (which clears everything anyway). A watchdog reset, if one is added, should probably count as hard.
- **Reading it back:** the loader or OS can STCR the metaregister to see the current personality after a warm start, and the >1FC0 CPU ID follows it.

### Personality field (decision 63)

**The user decided (decision 63):**
- three bits at the top of the metaregister select the personality;
- each personality has an ID the CPU can read;
- the personality selects the instruction sets, the boot ROM, and where the console and the SD disk appear, at which interrupt levels.

Decision 64 sets the order of work: this mechanism first, then a first BIOS that chooses and saves a personality per boot entry (`boot-sequence.md`, "Personalities and the BIOS"), then the 990/12 instructions.

Everything below is **Claude's proposal** until confirmed. Spec §10.4 holds the register-level detail as built.

**Position.** The field is CRU bits >7FFA, >7FFC and >7FFE. In an STCR or LDCR 16 with R12 = >7FE0 these are the word's three most significant bits (TI bits 0–2, values >2000, >4000, >8000), so the code is `word >> 13`. "Top" is the same in CRU order and in the word. `CRUIN990` stays at bit >7FE0.

**Codes.**

| Code | Personality | Status |
|---|---|---|
| 0 | 990/10A | hard-reset value (decision 19); RTL 1 |
| 1 | 990/12 | device map and CPU ID; the integer, bit, field, conversion, string and list-search instructions and floating point (decision 66, spec §6.7, §6.8) |
| 2 | 990/10 | device map, CPU ID and the /10 instruction set (set B illegal; spec §6.1, §17.25) |
| 3 | reserved | |
| 4 | 99115A | later: the 99105A and 99110A instructions, all in hardware (decision 69); Unix for it is deferred (decision 63) |
| 5 | reserved | (was the 99110A; merged into code 4 by decision 69) |
| 6–7 | reserved | |

**Active and pending.** The core keeps two copies of the personality and its device map:
- the **active** copy, which the hardware uses;
- the **pending** copy, which the next restart makes active. A restart is LOAD (the NMI pin) or LREX in a 990 personality, and later the hand-over command for a 99000 personality.

Writing the metaregister field writes the pending code. It also loads the pending device map with that personality's defaults. Software may then change the pending device map through the setup register below. The restart copies both into the active copy at the moment NMI is taken, before the vector is fetched.

The reason for the wait: the code that writes the field is usually the boot ROM or the BIOS, and the new personality may change the instruction set, the device map and the loader under it. With the change at restart, the new personality starts cleanly at its own LOAD vector.

**Reading it.**
- An STCR of the metaregister field reads the **active** code. This is the ID of decision 63.
- The setup register reads the **pending** code and device map. With nothing written since the last restart, pending equals active.
- Legacy 990 software sees its machine's CPU ID in the error register at >1FC0: >0000 for /10, >0002 for /10A, >0001 for /12 (the values sim990 gives). It follows the active code. The 99000 parts have no CPU ID register; the 99115A reads >0003 (decision 82).
- Whether the core ID word at >7FC0 should also carry the active code is open.

**An unbuilt or reserved code is refused:** the write leaves the pending code and map unchanged. Software tests for a personality by writing its code and reading the setup register. Which codes a build accepts is a Verilog parameter (decision 35 decides a build's contents).

**The setup register, CRU >7FA0** (16 bits, privileged like the rest of the control block). It holds the pending device map:

| Value bits (STCR 16) | CRU bits | Contents |
|---|---|---|
| 0–3 (>000F) | >7FA0–>7FA6 | line clock interrupt level |
| 4–7 (>00F0) | >7FA8–>7FAE | console interrupt level |
| 8–11 (>0F00) | >7FB0–>7FB6 | disk interrupt level |
| 12 (>1000) | >7FB8 | console model: 0 = TMS9902 at CRU >1700; 1 = TTY/EIA interface at CRU >0000 |
| 13–15 (>E000) | >7FBA–>7FBE | pending personality code; read-only here |

- Level 0 disconnects that device's interrupt.
- The disk's address (TPCS >F800 in the 990 personalities) is not in the register yet; decision 31's question comes back with the 99000 personalities.

**Defaults each code loads into the pending map.**

| | 990/10A (0) | 990/12 (1) | 990/10 (2) | 99115A (4) |
|---|---|---|---|---|
| Instructions | 990/10 + 10A set; LDS/LDD 990 form; unknown opcodes → illegal-opcode error (MID once Macrostore exists) | 10A set + 990/12 groups (decision 35); unknown → illegal opcode | 990/10 set | 99105A set plus the 99110A's, in hardware (decision 69); LDS/LDD 99000 form; unknown → MID |
| Loader ("boot ROM") | the 990 loader block at >FC00, LOAD vector >FFFC | the same; it uses only the 990/10 subset | the same | a 99000 loader entered through >0000 (decision 28); not designed |
| Console | TMS9902, CRU >1700, level 8 | TTY/EIA, CRU >0000, level 6 | TTY/EIA, >0000, level 6 | open |
| Disk | TILINE disk at >F800, level 13 | same | same | open: no TPCS window (decision 30) |
| Line clock | level 5 | level 5 | level 5 | open |
| CPU ID at >1FC0 | >0002 | >0001 | >0000 | >0003 (decision 82) |

Notes:
- **Console for the /12 and /10.** Those machines had no on-board 9902. Their console was the TTY/EIA card at CRU >0000, level 6. V6's /12 build (`TI990_12-TTYEIA.cfg`), DX10 and DNOS all use it there. `other-os-support.md` gives the interface's CRU bits. A BIOS boot entry can still put a /12 console on the 9902 by editing the pending map.
- **One USB-UART.** The board has one USB-UART. The console-model bit connects it to the 9902 model or to the EIA model; the other model is not decoded, so its CRU addresses read 0.
- **Per-conflict bits** (`CRUIN990` and the conflict-table items as they are built) are not changed by a restart in this first form: the three 990 personalities all want them at 0. The 99000 personalities will need defaults; whether software may then still override them one by one is open.
- **The loader.** In this first form all three 990 personalities share the boot ROM at >FC00. A per-personality loader comes with the BIOS (decision 64 step 2), which installs the loader before the restart.

### Why 990/10A as the zero state (decision 19; Claude's analysis recorded for context)

- It *is* this chip's architecture: a TMS99000 plus a 990 mapper. TI already resolved most 990-versus-99000 conflicts in the 10A, so its behaviour is a documented design point, not our invention. (The 10A's 15-bit CRU and on-board parallel CRU, above, are another example.)
- Undefined opcodes go to MID/Macrostore on the 10A, as on the 99105A, so 99105A Macrostore and MID code runs from hard reset. The 990/12 sends them to an illegal-op error.
- It matches the first target (V6 10A build) and the boot ROM.
- Its CPU ID is honest. DX10 and DNOS read >1FC0 and choose code paths; a /12 ID would make them use /12-only features not planned or not yet built (writable control store — DNOS loads `dnos.wcs` on a /12 — trace memory, breakpoint register, 12 ms clock, map protect bits).
- The 990/12 becomes a preset selected by a storage boot loader, or by a 990 platform ROM's flags, once it's implemented. In 10A mode the /12-only opcodes are undefined and go to MID, so they can be supplied as MID RAM macros; if software turns out to probe for a /12 by expecting an illegal-op trap, enable those macros only in the /12 preset.

## The mapper question, reframed

Leaning on the 990 makes the 990 segment mapper the base. Open points:
- 990 segments are bias + limit at 32-byte granularity, three per map file. That suits swapping Unix; demand paging needs more.
- Option: 990 map files as the architectural interface, with protect bits (990/12 limit bits 14–15: RWX / R-X / RW- / R--), plus an optional finer page mode behind a mode bit for a modern Unix.
- A 99000 system that expects the PSEL pin for an external page mapper: provide PSEL on the external bus as on the original, regardless of mode.

## Next checks

- Opcode-by-opcode comparison of the 99105A/99110A tables (both in the 99115A personality, decision 69) against the 990/12 set (Asm Ref instruction-set tables, sim990 decoder).
- Count LMF / LDS / LDD-with-operand use in DX10 under sim990, to size how much of the 990 mapper must be exact.
- Check which device owns CRU >1F40 in the 990 manuals.
- Check whether DX10/DNOS probe for the /12 by executing /12 opcodes (affects MID RAM in the 10A preset).
- Check `boot10a.asm` against the common subset of all planned 990 personalities (it should already be 990/10-only).
- Patch sim990 to decode the >7F00–>7FFE control block (metaregister, core ID) before its 12-bit CRU wrap, so personality switching can be tested.
- Confirm in the 990 and 99105A manuals that error-register bits 2–3 are never set (core ID signature rule).
- 10A map chip registers (parallel CRU >9F80–>9FFE): read the 10A manual's register description and search DX10/DNOS 10A code for direct use, to decide whether the 10A personality must emulate them.
- Check the 10A's user-mode STCR rule against the 10A manual (its CRU map says only writes above >1C00 are privileged).
- List the CRU devices the first target needs (TMS9902 console, front panel, error register, map control, line clock) and confirm each model applies multi-bit writes in bit order (decision 24).
- Decide how the internal disk controller is reached in the 99000 personalities, where the TPCS window isn't decoded (conflict 2a).
