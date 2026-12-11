# sim990 as a reference model

sim990 is Dave Pitts' TI 990 simulator (C, Linux). Pitts worked on the 990 at TI from its inception until 1980. **All tests in this project use sim990 3.6.0** (`VERSION "3.6.0"` in `simdef.h`).

## Where to get it

- **Current: Pitts' own site** `https://cozx.com/dpitts/ti990.html` (use the bare host `cozx.com`; `www.cozx.com` doesn't resolve from a Claude workspace). Tarballs under `https://cozx.com/dpitts/tarballs/ti990/`:
  - `sim990-3.6.0.tar.gz`, `asm990-2.4.8.tar.gz`, `lnk990-2.3.3.tar.gz`, `lnked990-1.3.6.tar.gz`, `utils-1.5.2.tar.gz`, `forth990-1.0.2.tar.gz`
  - `v6unix-1.3.1-source.tar.gz` and `disks/v6unix-1.3.1.tar.gz` (ready-to-run image + cfg)
  - `disks/`: DX10 3.2.3–3.7.0, DNOS 1.2.1 and 1.3.0, DOCS diagnostics, language install disks, UCSD, TX990 floppies; `tapes/`: DX10 COBOL/Pascal, tenx99
- Older copy (1.5.0, 2005) on the bitsavers mirror: `https://www.mirrorservice.org/sites/www.bitsavers.org/bits/TI/990/www.cozx.com/dpitts/`. Read for background only; don't rely on it for behaviour.
- Boot ROMs shipped with sim990 3.6.0: `ti990-4.rom`, `ti990-5.rom`, `ti990-10.rom`, `ti990-12.rom`. **No 990/10A ROM**; we wrote our own (`boot10a/`).

## Building (checked 2026-12-10 in a Claude workspace)

- sim990 3.6.0: plain `make` works. Pass `-r <path>/ti990-NN.rom` unless the ROMs are installed in `/usr/local/share/sim990/`.
- ROM image sizes: 1 KB for /4 and /10 (and 10A); 2 KB for /5; **8 KB for /12** (an own 1 KB ROM must be zero-padded to 8 KB for `-m 12`, or sim990 exits with "ROM read1 failed").
- asm990 and lnk990: `make CC="gcc -fcommon -w"`; copy the binaries to `~/cc99/bin`.
- V6 Unix 1.3.1 from source: the top-level `make` fails on a modern Linux (lex library needs the target C runtime before it exists; old C needs `-fcommon`). Working order, with `PATH=$HOME/cc99/bin:$PATH`:
  ```
  make -C host makedirs
  make -C host tools tools-inst "TOOLS=cc user/yacc cpp ccom c2 as binutils libc/include fsutil" "CC_CFLAGS=-DUNIX -DLINUX" "CC=gcc -fcommon -w"
  make rtl rtl-inst "CC_CFLAGS=-DUNIX -DLINUX" MODEL=TI990_10A CONSOLE=TTY9902
  make -C host/user/lex all install "CC_CFLAGS=-DUNIX -DLINUX" "CC=gcc -fcommon -w"
  make os usr dsk "CC_CFLAGS=-DUNIX -DLINUX" MODEL=TI990_10A CONSOLE=TTY9902
  ```
  Output: `user/dsk/v6unix.dsk`. This built cleanly for `TI990_10A` + `TTY9902` once the `low.s` patch in `boot10a/` is applied.

## Verification results (2026-12-10)

- **sim990 is a usable reference for this workload.** Both the distributed V6 image (default TI990 / TTYEIA build) on `-m 12`, and our `TI990_10A` + `TTY9902` build on `-m 10A` booted through our ROM (`br d0`), log in and run compile, `make`, `lex`, stdin and `ps` workloads (`boot10a/tools/v6smoke.py`, nine steps, all pass).
- **The apparent "shell stalls after the first command" was not a simulator defect.** The stock `/etc/ttys` enables logins on tty0, tty1 (911 VDT) and tty4 (CI403 port). When those devices are not attached, `init` respawns the failing logins in a tight loop and starves the console shell (kernel time in `_clearimg`/`_copyimg` via `_exec` and `_newproc`, no user-mode time). With a console-only `/etc/ttys`, or all devices attached, nothing stalls. Method: `boot10a/tools/profile.py` (SIGINT into sim990's command prompt, sample PC/WP/ST, map to kernel symbols).
- **Harness cautions:** scripted input needs the date prompts answered first; V6's `sh` has no `printf`; sim990 needs `-r <rom>` unless ROMs are installed system-wide; the console command `d` takes decimal addresses unless prefixed with `>`; the 9902 console at >1700 (`c2`) is accepted only for `-m 10A` (use `a ce >0 6 TTY` for /10 and /12).
- **sim990 with the 990/10 ROM under `-m 10A` shows no output** (it falls back to `ti990-10.rom`; the 10A setup creates dummies for the 9902/9903 ports at CRU >1700–>17FF that a real 10A ROM self test expects). With our ROM the 10A model works. Not investigated further.
- No 990/10A ROM dump found: not in sim990, not on Pitts' site, not in bitsavers `bits/TI/990/tiBootRoms/` (which has 990/4, 990/10 SMI and 990/12 SMI ROMs, plus disassemblies of the 4, 10 and 12 ROMs in `tiDissams/`). Neither the user nor Pitts is expected to supply one.

## Privilege violations in sim990 3.6.0 (checked 2026-12-10)

Checked by reading `simops.c`, `simeops.c`, `simio.c` and by a test ROM run on `-m 10`, `-m 10A` and `-m 12` (`sim990-tests/privtest.asm`, runner `sim990-tests/run_privtest.py`). The three models give identical results apart from the CPU ID bits in >1FC0.

**Mechanism (source):** on a violation sim990 sets ERRPIN (PRIVOP, >4000 in the error register at >1FC0) unconditionally, and queues a level-2 interrupt only if the mask is ≥ 2 at that moment. The instruction handler returns at once. Pending interrupts are checked between instructions, so the trap is taken after the offending instruction, saving the current PC.

**Two kinds of check:**
- *Privileged instructions* (LIMI, RSET, IDLE, CKON, CKOF, LREX, LMF, LDS, LDD, EINT/DINT and EMD on the /12, plus /12 LIM, LCS, SLSP): the check comes straight after the opcode word, **before any operand or immediate is read**. No autoincrement. PC is left pointing at the word after the opcode.
- *Privileged CRU addresses* (CRU base ≥ >1C00: SBO, SBZ, TB, LDCR, STCR): the check comes inside the CRU access, **after** the instruction's operand addressing. The CRU access is suppressed, the rest of the instruction completes.

**Test results** (user mode, ST7 = 1, map off; mask 15 unless stated):

| Test | Instruction | Saved PC | Other effects seen |
|---|---|---|---|
| T1 | `LIMI >0580` at >FC98 | >FC9A (the immediate word) | mask unchanged; PRIVOP set |
| T2 | `LDS @>0300` at >FC9E | >FCA0 (the address word) | map file 2 not loaded |
| T3 | `LDS *R5+` at >FCA4 | >FCA6 (next instruction) | R5 **not** incremented |
| T4 | `STCR @DEST,0`, R12 = >1FC0, at >FCA8 | >FCAC (next instruction) | **DEST overwritten with >0000** (was >5555); EQ set |
| T5 | `LDCR *R5+,0`, R12 = >1FA0, at >FCAE | >FCB0 (next instruction) | R5 incremented (>0300 → >0302); EQ set from the operand; no CRU write |
| T6 | `LIMI >0580` at >FCB2, **mask 0** | no trap | PRIVOP set; **the immediate word >0580 was then executed as an instruction** (`INC R0`, R0 0 → 1); execution continued normally |

**Comparison with decision 11 (TMS99105A §4.4.4):**
- *Agrees:* PRIVOP set on every violation; trap only when mask ≥ 2; trap taken after the instruction; CRU output suppressed; LDCR operand fetched with autoincrement; saved PC = next instruction for one-word instructions and CRU instructions.
- *Differs: operand fetch for privileged instructions.* §4.4.4 lets the instruction complete its operand fetches; sim990 skips them (T3: no autoincrement).
- *Differs: saved PC for multi-word privileged instructions* (LIMI, LDS/LDD/LMF with symbolic or indexed operands). sim990 saves the address of the extension word; §4.4.4 implies the next instruction. With mask < 2 sim990 then **executes the extension word as an opcode** (T6). This looks like a simulator shortcut rather than 990 hardware behaviour; no TI document seen describes it, and the 990 Asm Ref says only that "the interrupt mask is not loaded". Unconfirmed either way.
- *Differs: deferred trap.* §4.4.4: with mask 0 or 1, PRIVOP stays set and the trap fires once the mask is raised to ≥ 2. sim990 only queues the interrupt at the moment of the violation, so raising the mask later does not trap (from the source; not run as a test). The exception is clearing an error bit with SBZ to >1FC0 with mask ≥ 2, which re-raises level 2 if any error bit is still set.
- *Differs: CRU input.* sim990 treats TB and STCR at ≥ >1C00 as violations; for STCR it still writes the (zero) result to the destination and sets status (T4). The TMS99105A lists only the outputs (LDCR, SBO, SBZ) as privileged.
- *User-mode LST/RTWP* (source): LST loads ST0–5 and ST10 and clears ST6; RTWP loads ST0–6 and ST10. Matches the 990 Asm Ref; the 99105A clears ST6 on both (`compatibility-modes.md` item 5).

**Consequence for differential testing:** expect sim990 traces to diverge from the FPGA core in privilege-violation handlers: saved PC for multi-word privileged instructions, autoincrement on privileged-instruction operands, STCR destination writes, and late traps after the mask is raised. V6 Unix doesn't exercise these paths. Filter them out of trace comparisons, or switch the core's metaregister to a "sim990 compatible" setting if one is added for testing.

## What it models

- CPU models 4, 5, 9, 10, 10A (internally `model = 11`) and 12 (`-m`). 990/10A and 990/5 default to a TMS9902 console at CRU >1700, interrupt 8; error-register CPU ID set per model (>1FC0 low bits read back as >0000 for /10, >0002 for /10A, >0001 for /12).
- TILINE and the 990 segment mapper: map files 0, 1, 2, three limit/bias pairs each.
- **LDS/LDD in the 990 form** (operand → six words into map file 2; one-shot flag; interrupts deferred one instruction). Independent confirmation of `990-family-reference-findings.md` §3.
- Devices: TILINE disks and tape, CI401/CI403 serial muxes, 911/931 VDTs, EIA, 9902/9903, 733 ASR, card reader, printer, punch, line clock; 990/12 writable control store images (`dnos.wcs`, `map12_*.wcs`).

## What it doesn't model, or models differently

- **No workspace cache** for the 990/12; not cycle-accurate.
- **Privilege violations:** see the section above.
- One person's interpretation of the hardware. Where it disagrees with a TI manual, the manual wins unless real hardware says otherwise.
- Limits of the evidence so far: V6 exercises the mapper, TILINE disk, 9902 console and clock, not error paths or privilege violations. Passing V6 does not validate those areas.

## Proposed uses

1. Answer 990-behaviour questions from the source or with small asm990 test programs (as `sim990-tests/privtest.asm`).
2. Differential testing against the RTL simulation via instruction traces.
3. Compatibility workload: V6 Unix, DX10, DNOS and the DOCS diagnostics.
