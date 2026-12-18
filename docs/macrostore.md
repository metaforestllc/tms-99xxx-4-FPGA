# Macrostore: internal MID RAM, platform use, loading

Started 2026-12-10. Related: decisions 32–35 in `design-decision-log.md`, `external-bus.md`, consolidated plan ("Macrostore").

## Decided by the user

- **Decision 33: bus-status lines stay on the external bus.** Platforms need them to map activity in real transactions (instruction vs data, workspace, I/O, INTA for vector steering). There must also be a way to report that a cycle is not a valid bus transaction (debug flag, below).
- **Decision 34: no external Macrostore; Macrostore is a platform resource.** For performance, Macrostore stays internal and never uses the bus. All optional instructions (990/12 extended set, 99110A floating point, with LDS/LDD from decision 9) are in the fixed instruction decoder. The internal MID RAM is left entirely to the platform, with a way for an external developer to populate it. (The user first said to expect platforms to put something in Macrostore space, then chose this.)
- **Decision 35: instruction groups are Verilog parameters,** enabled per FPGA platform, for flexibility in how the final device is implemented. A group left out traps as a MID opcode, so Macrostore code can supply it on that build.

## Decision 77 (2026-12-17)

The 99115A personality follows the 99000 model of DM §7.3: entry table at >0800, WP >0000, R13–R15 the old WP PC ST, R5 (and R3) the opcode, the base-register split between Macrostore and main memory, EVAD, SBO/SBZ as interrupt jumps, RTWP >0380/>0382/>0384 leaving and >0381 staying. An 8 KB Macrostore RAM at >0000–>1FFE (a build parameter), loaded through a privileged CRU port: address at >7F00, data at >7F20 with auto-increment. Built and tested: `rtl1-core-spec.md` §6.10, `sw/rtl/t_99ms.asm`. This settles the open points below on the address map, size and loading; the platform ROM descriptor, the debug flag and the bus-status pins stay open. The lock bit is decision 82: CRU >7F40 bit 3, set-only until hard reset, drops load-port writes.

## What the 99000 does (TMS99105A manual §7.1–7.3), for reference

- Separate 64K Macrostore space. On-chip MRAM >0000–>001E (Macrostore workspace); on the 99110A, MROM >0800–>0BFE with the entry-point table at >0800–>0812. External Macrostore >1000–>FFFE (standard mode) or >0800–>FFFE (prototyping mode). Baseline mode: Macrostore off, MID → level-2 trap with ILLOP (EIST13).
- Main-memory code cannot address Macrostore. Code in Macrostore reaches Macrostore through symbolic addresses and base registers WR0, 1, 4, 5, 11, 15, and main memory through WR2, 3, 6–10, 12–14 (bus codes per Tables 9–10). Loading external Macrostore RAM was left to the board.

## Consequences (proposals)

- **Bus:** no Macrostore cycles on the external bus, so AUMS/AUMSL appear only as debug-mode empty cycles. With the debug flag off (reset default), ALATCH marks only real transactions. With it on, an empty cycle is recognised as on the 99000: an internal-only status code (AUMS, AUMSL, WP, ST, MID, HOLDA) with RD and WE/IOCLK inactive. No extra pin.
- **Software sees no difference** between hardware instructions and the 99110A's MROM routines: MROM was never visible to main-memory code. 990/12 and 99110A programs just run faster.
- **Empty Macrostore = baseline mode.** After hard reset the MID RAM holds no entry table, so an unimplemented opcode takes the level-2 trap with ILLOP, as in 99000 baseline mode, until a platform loads Macrostore and sets a "Macrostore valid" bit in the control block.
- **Which opcodes reach Macrostore:** only opcodes the built decoder doesn't implement in the current personality, plus XOP with ST11 = 1. Hardware instructions always win, so a platform can't override them.
- **Build readout:** the enabled instruction groups are readable in the control block, so a loader knows which opcodes its Macrostore code must supply on this build.
- **Populating it:** a privileged CRU load port in the control block (address register, data register, auto-increment, readable for debuggers). Sources: the platform ROM at boot (a Macrostore image described in or after its validation words), a loader from storage, or the OS. Size of MID RAM is a build parameter too.
- **Persistence / lock:** proposed to survive warm start (like the metaregister) with an optional lock bit until hard reset.
- **Debug flag** (metaregister, user's idea): internal cycles go out as 99000-style empty cycles (ALATCH pulses, status code, RD/WE inactive, READY ignored, fixed length), giving a trace that includes Macrostore fetches.

## Size and parameters

The 990/12 extended set (string, bit-field, list-search, CRC, multi-precision and conversion instructions) and 99110A floating point are large against the T20 (~19.7K LEs, 36 18×18 multipliers). With decision 35 the Cmod A7 build can enable everything and the T20 build only what fits; groups left out fall back to Macrostore.

## Open

- How to split the optional instructions into parameter groups.
- Macrostore address map and MID RAM size; entry-table format.
- Platform ROM descriptor for a Macrostore image.
- Persistence over warm start; lock bit.
- Debug flag: stall vs best effort; ALATCH pulsing for empty cycles (recommended) vs a separate strobe.
- Pins: the full bus-status set (MEM, BST1–3) against the T20 budget.
