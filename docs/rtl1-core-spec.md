# RTL 1 core specification: 990/10A personality, V6 Unix target

Status: first issue, 2026-12-11; revised 2026-12-13 for decision 50 (Cmod A7 platform, no external bus); implementation status in §17. Written for the first RTL implementation of the core. It turns the decisions in `design-decision-log.md` into an implementable specification for one configuration: **the 990/10A personality with the 990 segment mapper, running V6 Unix 1.3.1** (decisions 13, 37, 47, 48). Everything else in the design is listed in §15 as out of scope for RTL 1 and must not be built yet, but the interfaces leave room for it.

Conventions: TI bit numbering (bit 0 = MSB) for words, registers and status; hex as >XXXX; CRU addresses are bit-address × 2 as software writes them in R12 (so "CRU >1FC0, bit 4" is the bit software reaches with R12 = >1FC0, SBO 4). "Must" is a requirement; "should" a strong preference; **[Open]** marks a point still to be decided, with the default RTL 1 uses until it is.

Authorities, in order: (1) decisions in the decision log; (2) the 990/10–12 Assembly Language Reference (2270509-9701A) for instruction behaviour in 990 personalities; (3) the TMS99105A data manual for behaviour the 990 manuals don't define and for the bus; (4) sim990 3.6.0 as the executable reference where the manuals are silent, with its known differences listed in §13.4.

---

## 1. Goals and acceptance

RTL 1 is done when, in Icarus Verilog:

1. **M1 – Instruction tests:** a set of small test ROMs, one per instruction family, run on the RTL and on sim990 (`-m 10A`), and their instruction traces (§13.3) match, apart from the listed known differences (§13.4).
2. **M2 – Privilege and error tests:** `sim990-tests/privtest.asm` runs and its results match decision 11 and decision 15 as specified here (T1–T6 in `sim990-reference-model.md`, adjusted for §13.4).
3. **M3 – Boot ROM:** `boot10a/boot10a.asm` (the existing ROM) loads the track-1 loader `uboot` from the disk image and transfers control as in `v6-boot-contract.md`.
4. **M4 – V6 Unix:** the kernel boots to a shell on the console, and the 9-step smoke test from `boot10a/tools/v6smoke.py` (ls, date, cd, cc hello, make, romans, ps, sync) passes, with console input fed from a script.

Behaviour must be **ISA-exact**; instruction timing need not match any real 990 or 99000 (decision 47). External bus timing must follow `external-bus.md` §4 for the cycles RTL 1 generates.

## 2. Language, tools and coding rules

- **Language:** generic synthesizable Verilog-2001 (IEEE 1364-2001) for all RTL. No SystemVerilog constructs in RTL (no `logic`, `always_ff`, interfaces, packages, `$clog2` in port widths). Testbench code may use Verilog-2005 system tasks supported by Icarus.
- **Simulator:** Icarus Verilog 12 or later: `iverilog -g2005 -Wall`, run with `vvp`. RTL must also lint clean with Verilator `--lint-only -Wall` (portability; decision 3 and the portability rules), but Icarus is the reference simulator.
- **Rules** (from the consolidated plan's portability rules):
  - one clock domain, rising-edge flip-flops only, synchronous active-high internal reset;
  - no latches, no internal tri-states (bidirectional pins are `*_o`, `*_i`, `*_oe` triples, resolved only in the top-level pad wrapper);
  - block RAM and ROM inferred from behavioural templates (`reg [15:0] mem [0:N-1]`, registered read), initialised with `$readmemh` from a file named by a parameter;
  - no vendor primitives in the core; the PLL and pad buffers live in a thin board wrapper (not part of RTL 1);
  - every file starts with `` `default_nettype none `` and ends with `` `default_nettype wire ``;
  - `localparam` for opcodes and states; no `define` macros except include guards;
  - multipliers and dividers as behavioural `*` and an iterative divider (no `/` or `%` in RTL).

## 3. Top-level structure

```
tms99k_top            (system shell for simulation and later the board)
├── core              CPU: fetch, decode, execute, status, interrupts, traps, privilege
│   ├── alu           16-bit ALU, shifter, status flag logic
│   └── muldiv        MPY/MPYS (combinational or 2-cycle), DIV/DIVS (iterative, 16 steps)
├── mapper            990 segment mapper: map files 0/1/2, map control, mapping error
├── memsys            physical address decode → SRAM, internal ROM, TPCS devices
│   ├── bootrom       1 KB ROM overlay at TPCS >FC00–>FFFF (boot10a image)
│   ├── bios          11 KB BIOS ROM overlay at >D000–>F7FF and >FC00–>FFFF (decision 97) while boot control is on (§10.8)
│   └── sram16        16-bit word wrapper over the Cmod A7's 512K × 8 SRAM (decision 50)
├── crusys            CRU dispatch: internal CRU devices, control block, external CRU
│   ├── errreg        error status register, CRU >1FC0
│   ├── mapctl        map control, CRU >1FA0 (registers live in mapper)
│   ├── panel         front-panel stub, CRU >1FE0
│   ├── extinstr      external-instruction decode (CKON, CKOF, LREX, IDLE, RSET)
│   ├── ctlblk        core control block, CRU >7F00–>7FFE (core ID, metaregister, setup register, boot control >7F60)
├── spiflash          configuration flash, SPI master at CRU >7F80 (§10.7)
│   └── console       the console by personality (§10.4): tms9902 at CRU >1700 (+ 10A latch >1740)
│                     or eia, the TTY/EIA interface at CRU >0000 (§10.6)
├── con_uart          console bridge: tms9902 bytes to the USB-UART pins, 8N1 (decision 50)
├── rtclock           real-time clock timer (decision 41), level from the device map (5 on the 990s)
├── intctl            interrupt controller (decision 40), 16 levels + NMI
├── irqroute          internal devices' levels by personality, merged with intctl (§10.4)
└── disk              TILINE-style disk controller, TPCS >F800, interrupt 13, DMA master
    ├── sdbus         SD card in 4-bit SD bus mode on Pmod JA (decision 59; SD_MODE = 1, default)
    └── sdspi         SD card in SPI mode on Pmod JA (decision 50; SD_MODE = 0)

Board wrapper (not part of the core, decision 50): Cmod A7-35T, 12 MHz oscillator into a clock
generator for the core clock, SRAM pins, USB-UART pins (the console), Pmod JA (the SD card).
As built: rtl/tms99k_top.v (the system) and board/cmoda7/cmoda7_top.v (the wrapper); §17.12.
```

All modules share `clk` and `rst`. Module boundaries above are a requirement only where an interface is defined in this spec (§4); internal partitioning is the implementer's choice.

### 3.1 Top-level parameters

| Parameter | Default | Meaning |
|---|---|---|
| `PA_W` | 21 | Physical byte-address width out of the mapper (decision 36). RTL 1 supports 21 only. |
| `BOOTROM_FILE` | `"boot10a.hex"` | `$readmemh` image for the 1 KB boot ROM (512 words). |
| `BIOS_FILE` | `""` | `$readmemh` image for the BIOS overlay (5,632 words; `bios/mkbios.py`); "" leaves it empty (§10.8). |
| `BIOS_EN` | 0 | 1: a hard reset turns the BIOS overlay on (the board build); 0: it starts in `boot10a` as before. |
| `SRAM_WAIT` | board-dependent | Core clocks per SRAM byte cycle (§9); set from the core clock and the SRAM access time. |
| `RTC_DIV` | sim-dependent | Core clocks per real-time-clock tick (decision 41). In simulation set small (e.g. 2000) so V6 runs in reasonable time; see §12. |
| `UART_DIV` | board-dependent | Core clocks per console bit time (`con_uart`'s `CLKS_PER_BIT`; core clock / baud rate). In simulation the testbench replaces the bridge with a byte-level stand-in (§10.5). |
| `HAS_DISK` | 1 | Include the disk controller. |
| `CPU_ID` | 2'b10 | Error-register CPU ID for the 10A (bits 0–1 read as >0002 in a 16-bit STCR; §10.1). |

## 4. Internal interfaces

### 4.1 Core memory port

The core issues one memory request at a time and waits for completion (Phase 1 multi-cycle core; no prefetch queue in RTL 1).

| Signal | Dir (core) | Width | Meaning |
|---|---|---|---|
| `m_req` | out | 1 | Request valid; held until `m_ack` |
| `m_we` | out | 1 | 1 = write |
| `m_byte` | out | 1 | Byte access (for MOVB etc. the core still uses word cycles; see below) |
| `m_la` | out | 16 | Logical byte address (bit 15 ignored for word accesses) |
| `m_wdata` | out | 16 | Write data |
| `m_kind` | out | 4 | Bus status code to present externally: IAQ, IOP, SOP, SOPL, DOP, WS, INTA, GM (TMS99105A Table 2) |
| `m_map` | out | 2 | Map file to use: 0, 1 or 2 (the core decides from ST8, LDS/LDD and vector fetches; §8.3) |
| `m_rdata` | in | 16 | Read data, valid with `m_ack` |
| `m_ack` | in | 1 | One-cycle completion pulse |
| `m_err` | in | 1 | With `m_ack`: mapping error (§8.4); data invalid, write not performed |
| `m_tlto` | in | 1 | With `m_ack`: no memory at this physical address (§9, TILINE timeout); data invalid, write not performed. The core abandons the instruction as for `m_err` but does not raise the mapping error; memsys sets error bit 15 itself. Added 2026-12-13 (Claude's proposal, from sim990). |

- The 990/99000 bus is word-wide with no byte enables. **Byte writes are read-modify-write inside the core:** the core reads the word, merges the byte (even address = left byte, bits 0–7), and writes the word back. `m_byte` is informational only (for the trace).
- `m_kind` = SOPL marks the interlocked read of ABS (and TSMB/TCMB later); the matching write must be the next request and must not be separated by a HOLD (decision 46). RTL 1 has no HOLD, but the core must still keep the pair adjacent.

### 4.2 Core CRU port

One transaction per CRU instruction (decision 24).

| Signal | Dir (core) | Width | Meaning |
|---|---|---|---|
| `c_req` | out | 1 | Request valid; held until `c_ack` |
| `c_we` | out | 1 | 1 = output (SBO, SBZ, LDCR, external instruction), 0 = input (TB, STCR) |
| `c_addr` | out | 15 | CRU bit address of the field's first bit: (R12 bits 0–14 >> 1) + signed displacement for SBO/SBZ/TB; R12 bits 0–14 >> 1 for LDCR/STCR. Full 15 bits always (decision 23). |
| `c_cnt` | out | 5 | Field width 1–16 |
| `c_wdata` | out | 16 | Output field, bit for the lowest CRU address in bit 15 (LSB, TI numbering) |
| `c_priv` | out | 1 | Core is in user mode (ST7 = 1) |
| `c_rdata` | in | 16 | Input field, lowest CRU address in bit 15 |
| `c_ack` | in | 1 | Completion pulse |

- **Privilege check is in the core, not in crusys:** the core decides whether the access is a violation (§7) and, for a suppressed output, does not issue `c_we` = 1; for a suppressed input it either does not issue the request or ignores `c_rdata`, per §7.2.
- **External instructions** (IDLE, RSET, CKON, CKOF, LREX) are CRU output transactions to >1EC4–>1ECE as on the 99000 (bits >1EC4 + 2·n, data 0), so crusys sees them as writes; the core also performs their internal effect (§6.6).
- crusys applies a multi-bit write to an internal device as if the bits arrived one at a time in ascending address order (the device rule in `compatibility-modes.md`), and samples all bits of a read in one cycle.

### 4.3 Interrupt interface

`intctl` presents to the core: `irq_lvl[3:0]` (highest-priority pending enabled-or-not level), `irq_pend` (any level pending), `nmi_pend` (edge-latched NMI). The core compares `irq_lvl` with the mask at instruction boundaries (§6.4). The core returns `irq_ack` with the level when it takes a vector, so `intctl` can clear edge-type sources (the clock tick; level-type device requests stay until the device is serviced).

As built (2026-12-13, Claude's choices): `intctl` takes 15 level-sensitive request lines `req[15:1]`. Its `irq_lvl`/`irq_pend` are combinational, so a request a device drops is gone at once. An event source latches its own request and clears it on `irq_ack` at its level (the real-time clock does), which matches sim990 clearing an interrupt when it is taken. Level 2 reaches the core from crusys (`err_irq`), not through `intctl`. NMI is latched on a rising edge of `nmi_in` and cleared by `nmi_ack`. Not yet: the 99000 INTREQ/IC0–IC3 pass-through and vector remapping (decision 40).

### 4.4 DMA port (disk)

The disk controller is a second memory master on `memsys` with the same signals as §4.1 (no `m_kind`/`m_map`: DMA addresses are **physical**, as TILINE DMA was). `memsys` arbitrates between core and disk, disk first, one request at a time. Both masters' writes pass through `memsys`, which keeps the workspace cache current (§9.1).

As built (2026-12-13, Claude's design): the port is `x_req`, `x_we`, `x_pa` (21-bit byte address), `x_wdata`, `x_rdata`, `x_ack`, `x_tlto`. The disk goes first when both masters wait, except between the core's interlocked read (`m_lock`, the SOPL read of ABS) and the core's next access, which stay adjacent (decision 46). A DMA access to an address with no memory completes with `x_tlto` and does not touch the error register; the controller ignores it, as sim990 does. The TPCS window also has a `d_nodev` input: a device that does not decode an address in the window answers with it, and the access counts as a TILINE timeout.

## 5. Programmer's model

### 5.1 Registers

- **PC** (16), **WP** (16), **ST** (16). Bit 15 of PC and WP is forced to 0.
- Workspace registers R0–R15 are memory words at WP + 2n. Every register access is a memory request with `m_kind` = WS; `memsys` answers WS reads from its workspace cache when it can (§9.1).
- Map files 0, 1, 2 (§8), metaregister and control block (§10.4).

### 5.2 Status register (990/10A)

| Bit | Name | RTL 1 behaviour |
|---|---|---|
| 0 | L> logical greater | per instruction |
| 1 | A> arithmetic greater | per instruction |
| 2 | EQ | per instruction |
| 3 | C carry | per instruction |
| 4 | OV overflow | per instruction |
| 5 | OP odd parity | byte instructions, LDCR/STCR with 1–8 bits |
| 6 | X XOP in progress | set by XOP after the context switch; user-mode LST and RTWP clear it (§6.5) |
| 7 | PR privileged mode: 0 = privileged, 1 = user | |
| 8 | MF map file select: 0 = map 0, 1 = map 1 | |
| 9 | (memory protect; not implemented on the 10A) | stored and loadable, no effect |
| 10 | OV interrupt enable | arithmetic-fault trap enable (§6.4) |
| 11 | XOP/Macrostore enable | stored; with ST11 = 1 an XOP is a MID opcode (§6.3) |
| 12–15 | interrupt mask | |

Flag-setting rules are those of the Asm Ref per instruction, cross-checked with TMS99105A Table 15. ST0–ST2 compare the result with zero for arithmetic results, as the manuals define per instruction.

### 5.3 Reset state

On `rst` (hard reset, decision 18): metaregister = 0 (990/10A, decision 19); ST = 0; error register cleared except CPU ID; map files cleared and map enable off (identity mapping); boot ROM overlay on; then the core performs the **990 cold start: LOAD through >FFFC/>FFFE** (decision 29; `v6-boot-contract.md`: WP = >0080, PC = >FC00 in boot10a). Old WP/PC/ST are stored into the new WR13–WR15 as for any context switch, with ST cleared to 0 first and the mask 0.

## 6. Instruction set

### 6.1 Instructions to implement (processor sets A and B, Asm Ref §3.5.3)

Opcode values are TI's; ranges show the format. Verified against sim990's decoder for the set-B and mapper opcodes.

| Group | Instructions (opcode base) |
|---|---|
| Format I, two general operands | SZC >4000, SZCB >5000, S >6000, SB >7000, C >8000, CB >9000, A >A000, AB >B000, MOV >C000, MOVB >D000, SOC >E000, SOCB >F000 |
| Format III, general source, register destination | COC >2000, CZC >2400, XOR >2800 |
| Format IX | XOP >2C00 (D = XOP number), MPY >3800, DIV >3C00 |
| Format IV, CRU multi-bit | LDCR >3000, STCR >3400 (C field 0 = 16) |
| Format II, jumps | JMP >1000, JLT >1100, JLE >1200, JEQ >1300, JHE >1400, JGT >1500, JNE >1600, JNC >1700, JOC >1800, JNO >1900, JL >1A00, JH >1B00, JOP >1C00 |
| Format II, CRU single-bit | SBO >1D00, SBZ >1E00, TB >1F00 |
| Format V, shifts | SRA >0800, SRL >0900, SLA >0A00, SRC >0B00 (count 0 = R0 bits 12–15, and 0 there = 16) |
| Format VI, one general operand | BLWP >0400, B >0440, X >0480, CLR >04C0, NEG >0500, INV >0540, INC >0580, INCT >05C0, DEC >0600, DECT >0640, BL >0680, SWPB >06C0, SETO >0700, ABS >0740 |
| Format VI, mapper | **LDS >0780, LDD >07C0** (990 form, general source operand; §8.5) |
| Format VI, set B | BIND >0140, DIVS >0180, MPYS >01C0 |
| Format VIII, immediate | LI >0200, AI >0220, ANDI >0240, ORI >0260, CI >0280 (+W) ; LWPI >02E0, LIMI >0300 (second word) |
| Format VIII, register only | STWP >02A0, STST >02C0 (+W); **LST >0080, LWP >0090** (+W, set B) |
| Format VII, control | IDLE >0340, RSET >0360, RTWP >0380, CKON >03A0, CKOF >03C0, LREX >03E0 |
| Format X, mapper | **LMF >0320** + (M << 4) + W (M = map file 0/1) |

Privileged (set A/B tags in the Asm Ref): CKON, CKOF, IDLE, LIMI, LMF, LDS, LDD, LREX, RSET; LST and RTWP partially (§6.5); CRU instructions by address (§7.2).

Set B (BIND, DIVS, MPYS, LST, LWP; Asm Ref §3.5.3: 10A, /12 and S300, not the 990/10) runs in personality codes 0 and 1. Under code 2, the 990/10, the core's input `isa10` is high and set B takes the illegal-opcode error (§6.3), as on a 990/10 and as sim990 `-m 10` does. Tested by `sw/core/t_10ill.asm` against sim990 `-m 10`.

### 6.2 Addressing

Ts/Td modes 0 register, 1 indirect, 2 symbolic/indexed (index register 0 = symbolic), 3 indirect autoincrement (+1 for byte, +2 for word instructions). Operand address words are fetched with `m_kind` = IOP; instruction words with IAQ; source and destination operands with SOP and DOP; register accesses with WS. Effective-address evaluation, operand reads and the destination write follow Asm Ref §2; byte operands in registers are the left byte.

### 6.3 Undefined opcodes

RTL 1 has no Macrostore (decision 34: empty Macrostore behaves as 99000 **baseline mode**). Every opcode not in §6.1, and XOP with ST11 = 1, takes the **illegal-opcode error**: set ILLOP (error register bit 13) and request level 2 (§6.4). Per the 10A (§1.5.5.3 of the 10A General Description) the illegal-opcode trap is **not gated by the interrupt mask** and does not change it except as a level-2 context switch normally does. Saved PC: the word after the opcode (two-word opcodes are not defined in RTL 1). This also covers the 990/12-only opcodes (set C) under the 10A personality; under code 1 those built so far execute (§6.7).

### 6.4 Interrupts and traps

At each instruction boundary, in priority order (TMS99000 flowchart, `tms99000-flowchart-decisions.md`):

1. **NMI/LOAD** (edge-latched; external pin or LREX; §6.6): vector >FFFC; mask set to 0.
2. **Level-2 errors** (privilege violation, illegal opcode, mapping error, arithmetic fault, TILINE timeout): the error flags are in the error register (§10.1); level 2 is requested while any of error bits 4–15 is set. Privilege violation and arithmetic fault are taken only if the mask ≥ 2 (decision 11); illegal opcode regardless of the mask (§6.3); mapping error: **[Open]** mask-gated like other level-2 sources (default) — confirm against the 990/10 HW Ref.
3. **Maskable levels 1–15** from `intctl`: taken if level ≤ mask.

Taking an interrupt or trap at level n: fetch new WP from >4n and new PC from >4n+2 with INTA status and **map file 0** (vectors are always through map 0; ST8 cleared first); store old WP, PC, ST into new WR13, WR14, WR15 (WS cycles); clear ST7–ST11; set the mask to n−1 (0 for level 0 and NMI); no interrupts are taken before the first instruction of the handler completes. Level 2 vector >0008.

- **Arithmetic fault:** after an instruction sets OV with ST10 = 1, set error bit 4 (AF); taken as level 2 if mask ≥ 2.
- Interrupts are inhibited after LDS/LDD until the next instruction completes (§8.5), and after any context switch for one instruction.
- **IDLE:** the core stops fetching until an interrupt it would take (or NMI, or reset) arrives; it then takes it.

### 6.5 Privileged state changes

- **LST and RTWP** in privileged mode load all ST bits. In user mode (ST7 = 1) they load only ST0–ST5 and ST10, and **clear ST6** (99105A §10.5; conflict 5, default 99000). sim990 keeps ST6 on user-mode RTWP: listed in §13.4.
- **LIMI, RSET, CKON, CKOF, LREX, IDLE, LMF, LDS, LDD** in user mode are privilege violations (§7).
- **RSET** (privileged): clears the interrupt mask and resets internal devices through the external-instruction output (§6.6); it does not clear the metaregister (decision 19).
- **LWP** loads WP from a register; **BIND** branches to the address in the operand; **MPYS/DIVS** signed multiply/divide with ST rules of the Asm Ref (DIVS overflow: ST4 set, ST0–2 undefined; RTL 1 leaves ST0–2 unchanged and documents it).

### 6.6 External instructions

| Instruction | CRU bit (99000 encoding) | Internal effect in RTL 1 |
|---|---|---|
| IDLE | >1EC4 (tentative) | core waits for an interrupt (§6.4); IDLE status for the panel |
| RSET | >1EC6 (tentative) | clear mask; clear error register bits 4–15 (as sim990; Claude's choice, 2026-12-13); reset TMS9902, disk controller, rtclock enable; not the metaregister, not the mapper, not the panel |
| CKON | >1EC8 (tentative) | enable the real-time clock interrupt |
| CKOF | >1ECA (tentative) | disable it and clear a pending tick (V6 re-arms with CKOF/CKON each tick) |
| LREX | >1ECE (recorded in our notes) | **raise NMI** (990 personality; conflict 10) |

The exact CRU bit for each comes from the 99105A external-instruction table **[Open: confirm offsets; only LREX >1ECE is recorded in our notes]**. The CRU write is also sent to crusys so a platform device on the external CRU sees it (later releases).

### 6.7 990/12 instructions (decision 66)

The 990/12 instructions are built when the core's parameter `ISA12` is 1 and execute only while the active personality code is 1 (990/12; §10.4, decision 63). With `ISA12` = 0, or under another code, they take the illegal-opcode error of §6.3 (`t_x12ill`). They are in the fixed decoder, not Macrostore (decision 34). Behaviour follows the 990/10–12 Assembly Language Reference (Asm Ref) page by page; where sim990 3.6.0 differs, §13.4 lists it. Done so far (2026-12-15):

| Group | Instructions (opcode) | Notes |
|---|---|---|
| System | STPC >0030+R, LIM >0070+R, EINT >002E, DINT >002F | LIM, EINT, DINT privileged. DINT blocks levels 1–15 and the illegal-opcode trap; EINT takes effect after the next instruction; RSET and reset re-enable |
| Address and jumps | MOVA >002B, SRJ >0C0C, ARJ >0C0D, BLSK >00B0+R | SRJ/ARJ count 0 = R0; BLSK pushes the return address as two bytes at R−2 |
| Bits | TMB >0C09, TCMB >0C0A, TSMB >0C0B | P = >3FF takes the position from R0 |
| Multiple precision (format 11) | AM >002A, SM >0029, ANDM >0028, ORM >0027, XORM >0026, SWPM >0025, CNTO >0020, LTO >001F, RTO >001E, NRM >0C08, BDC >0023, DBC >0024 | count C, or R0 bits 12–15, 0 = 16 bytes; mode 3 increments by the byte count (BDC's destination and DBC's source by twice it); CNTO/LTO/RTO/NRM add to a destination word |
| Multiple precision shifts (format 13) | SLAM >001D, SRAM >001C | shift count SC, or R0 bits 4–7, 0 = no shift |
| Extend precision (format 21) | EP >03F0+DC | DC, or R0 bits 4–7, 0 = 16; OV and nothing stored if the source is longer |
| Fields (formats 15, 16) | IOF >0E00+W, INSF >0C10+W, XV >0C20+W, XF >0C30+W | W, or R0 bits 12–15, 0 = 16; P, or R0 bits 4–7; P+W > 16 uses the next word; mode 3 increments by 2 |
| Strings (format 12) | CS >0040+CK, SEQB >0050+CK, MOVS >0060+CK, MVSR >00C0+CK, MVSK >00D0+CK, POPS >00E0+CK, PSHS >00F0+CK, SNEB >0E10+CK, CRC >0E20+CK, TS >0E30+CK | length C, or R0 = the length (C = 0), or a tagged string (C = 0, R0 = >FFFF: the first byte is the length, counting itself, tag 0 = 256); register CK is the checkpoint (−1 = start); stack descriptors (TOS, limit, bottom) for MVSK, POPS, PSHS |
| List searches (format 20) | SLSL >0021, SLSP >0022 | SLSP privileged; condition C 0–9 (Asm Ref table 3-6), 10–15 illegal opcode; SLSP's links are biases (physical = bias × >20 + displacement) |
| Personality decode | IDLE, RSET, RTWP, CKON, CKOF, LREX | under code 1 only at their exact codes (bits 12–15 = 0); LCS >00A0+R and EMD >002D take the illegal-opcode error |

Implementation (Claude's design): one multiple-precision engine in `rtl/core12.vh` loads a field of 1–16 bytes into a 128-bit register, left-aligned (byte 0 in bits 127:120, zeros below), so add, subtract, compare and the shifts are the same for every count. Loads and stores use whole words where the field covers them and byte read-modify-write at the ends. The shifts, count/position searches, NRM, the field instructions and BDC's double dabble go one bit per clock, so no wide barrel shifter sits in the 120 MHz path; BDC uses no divider (decision 47: timing is not cycle-exact). DBC multiplies its accumulator by ten with shifts and one 128-bit add per character.

**Strings** (Claude's design): a byte-serial engine in `rtl/core12.vh`. Each byte is a word read, and each byte written is a read-modify-write of its word. The details:
- **Operand addresses** are computed once, at the start, with mode 3 treated as mode 1. The mode-3 increments are applied only when the instruction completes, so an interrupted string runs again with its registers unchanged. The increments:

  | Instruction | Source | Destination |
  |---|---|---|
  | SEQB, SNEB | 2 | — |
  | TS | 256 | — |
  | MVSK, POPS | 6 (the descriptor) | — |
  | CRC | — | 2 |
  | PSHS | — | 6 |
  | the others | the length | the length |

  SEQB and SNEB of length 0 leave the destination alone, and TS of length 0 increments nothing.
- **Checkpoint:** CK holds the index of the last byte done. The index counts the tag as byte 0. For MVSR and PSHS it counts from the end of the string.
- **Status kept across an interrupt:** the running compare-to-zero status of the moves and TS is kept in ST bits 0–2, so it survives the interrupt. With CK ≠ −1 the instruction starts from CK + 1 and keeps the status it finds, as the Asm Ref says for the skipped bytes.
- **Interrupts:** a string of 16 bytes or more is interruptible between bytes, after at least one byte. The core:
  - stores CK;
  - for CRC, also stores its partial sum to the destination;
  - sets the saved PC to the instruction itself, or to its LDS or LDD prefix if it has one;
  - and makes no increments.
  
  With a prefix, the return runs LDS/LDD again, which reloads map file 2 (also correcting a handler that changed it), and the instruction resumes through it. The core keeps the previous instruction's address (`ppc`) for this, since a prefix applies only to the instruction right after it. This is what sim990 does for SLSL/SLSP (`simeops.c`, `ldspc`/`lddpc`). The Asm Ref says only that "the program counter is adjusted so that upon return from the interrupt the instruction is reexecuted". The user decided the strings stay interruptible under a prefix (decision 67). One caveat: an LDS/LDD with a mode-3 operand increments its register again on the rerun, as in sim990.
- **Stack descriptors:** POPS, PSHS and MVSK check the limit and bottom before moving anything (only when the length is not 0). On a failure:
  - ST bits 0–2 are cleared;
  - error bit 8 (>0080, stack overflow) is set and level 2 is requested;
  - nothing moves, no register is incremented, and CK is unchanged.
  
  A descriptor in a register (T = 0) is only the TOS, with no check.
- **Tags:** the moves copy the tag from the source to the destination on every execution. TS, SEQB and SNEB find the tag in the destination and skip it. For CS with unequal tags, CK becomes 0, the status comes from comparing the tags, and run again it compares the shorter length.
- **CRC** follows sim990's bit order: the byte goes into the high half of the word, then eight shifts right with the polynomial in R(CK+1) applied when bit 15 is 1. No Asm Ref example checks it.

**List searches** (Claude's design): the core reads the five control-block words and the node pair, then alternates between reading a node's compare word and following its link:
- **Stop conditions:** a hit sets EQ; reaching the terminal link resets EQ.
- **Empty list:** if the pair holds the terminal link, nothing is tested and EQ is reset (Asm Ref).
- **Interrupts:** a search is interruptible between nodes, after the first. It stores the pair as its checkpoint, saves the PC of the instruction (or of its LDS/LDD prefix, as for strings), and makes no increments.
- **SLSP** sends map code 3 with physical address bits 20–16 (`m_ph`). The mapper passes `{ph, la}` through with no TPCS rule and no error. Map code 3 was never sent before.

**Decode:** under code 1, format VII decodes only at the exact codes. LCS and EMD are not decoded (decision 66; Claude's proposal that they trap): there is no writable control store and no microdiagnostic.

The testbench's test device (§17.20) has a delayed request for these tests. LDCR 16 at CRU >0C40 sets a delay in clocks. SBO *n* at >0C20 arms level *n*, which is raised when the delay runs out.

Still to do: LST/LWP and the rest of the /12's own encodings (`docs/tomorrow.md`). Floating point is in §6.8.

### 6.8 990/12 floating point (decision 66)

Built and active as §6.7: `ISA12` = 1 and personality code 1; otherwise the opcodes take the illegal-opcode error. The format is IBM hexadecimal floating point (Asm Ref §2.8.6–2.8.8): a sign bit, a 7-bit exponent biased by >40 (powers of 16), and a fraction of 6 hexadecimal digits (single, 2 words) or 14 (double, 4 words). The floating point accumulator (FPA) is R0–R1 (single) or R0–R3 (double), as workspace memory.

| Format | Instructions (opcode) | Operand |
|---|---|---|
| 6 (`ga` operand) | AR >0C40, CIR >0C80, SR >0CC0, MR >0D00, DR >0D40, LR >0D80, STR >0DC0; AD >0E40, CID >0E80, SD >0EC0, MD >0F00, DD >0F40, LD >0F80, STD >0FC0 | 2 words single, 4 double; CIR and CID a word. Mode 3 increments by 4, 8, and 2 for CIR and CID. Mapped as a source (LDS), as sim990 does; a word address (an odd address is rounded down) |
| 7 | CRI >0C00, CDI >0C01, NEGR >0C02, NEGD >0C03, CRE >0C04, CDE >0C05, CER >0C06, CED >0C07, XIT >0C0E and >0C0F | the FPA only. CRI and CDI write R0, CRE and CDE R0–R1, CER R0–R1 from the integer in R0–R1, CED R0–R3. XIT does nothing |

**Arithmetic** follows sim990 3.6.0's `ibmfloat.c` (taken from Hercules), the executable reference where the Asm Ref gives no rule (Claude's choice, matching the authority order in CLAUDE.md):
- **Add and subtract:** one guard digit, operands aligned by shifting the smaller one right, the result normalized; everything truncates. Equal values of opposite sign give a true zero (all zero bits).
- **Multiply and divide:** both operands are normalized first; the product or quotient is truncated to 6 or 14 digits. A zero operand gives a true zero. Division by zero sets C and OV and leaves the FPA unchanged.
- **Exponent out of range:** the exponent is kept to 7 bits (wrapped) and OV is set; overflow also sets C. An add or subtract that overflows gives a positive result.
- **Real to integer** (CRI CDI CRE CDE): the value is truncated toward zero to a 32-bit integer; CRE and CDE store it in R0–R1, CRI and CDI store its low 16 bits in R0 and set OV if it is outside −32768 to 32767. Past 32 bits the Asm Ref gives no result; the RTL stores what sim990 does, with C and OV (exponents after normalizing):
  - exponent above >48 (single) or >49 (double): 0, except that CRE stores the FPA's R1 in R0 (R1 = 0) and CDE stores R1–R2 in R0–R1;
  - single, exponent >47 or >48, too large: >8000 0000 if negative, else 0;
  - double, exponent >49: the low 32 bits, with C and OV.
- **Integer to real** (CIR CID CER CED): exact for double; single truncates to 6 digits.

**Status:** L>, A>, EQ compare the result with zero: L> if any bit of it is set, A> if its fraction is not zero and its sign is +, EQ if its fraction is zero (an integer result: the usual signed compare). C and OV follow the Asm Ref's pages:

| Instructions | C, OV |
|---|---|
| AR SR MR DR, AD SD MD DD | underflow: OV; overflow or division by zero: C and OV; else both reset |
| CRI CDI CRE CDE | C set always (Asm Ref 3-75: "Status bit 3 is set to one"); OV on overflow |
| CIR CID CER CED | both reset |
| LR LD STR STD NEGR NEGD | unchanged |
| XIT | no status changes |

The conversion rows differ from sim990 (§13.4).

**Implementation** (Claude's design): `rtl/fpu.v`, a sequential unit started by the core. It works one hexadecimal digit of shift a clock and one bit of multiply or divide a clock, so it adds no wide shifter or multiplier to the clock path; the longest operation takes 74 clocks (decision 47: timing is not cycle-exact). The core loads the operand into the multiple-precision engine's `mba` and the FPA into `mbb` (§6.7), starts the unit with the top 64 bits of each, and stores the result back through the same engine. `tb_fpu` checks it against vectors that sim990's own `ibmfloat.c` computes (`sim/fpvec.c`, linked unchanged): the Asm Ref's examples, then random operands weighted toward the edges (unnormalized fractions, exponents near 0 and 127 and near each other, equal magnitudes), each operation and precision chosen afresh for each vector.

### 6.9 99115A personality (decisions 69, 70, 73, 74, 75)

Personality code 4 (decision 69): the TMS99105A instruction set and the TMS99110A's Macrostore instructions, all in hardware. It is built with the /12 logic (`ISA12` = 1) and active while the core input `isa99` is high; the x12 build accepts codes 0, 1, 2 and 4 (`PERS_OK` = >17). Sources: the TMS99105A/99110A preliminary data manual (DM) and the 99110A's Macrostore ROM (`docs/99110a-macrorom.md`).

**Opcodes** (Claude's design, from DM §10.5): the 990/12 decoder (§6.7) is used, after a check `mid99` that turns away every opcode the 99115A doesn't have:

| Group | 99115A |
|---|---|
| 990 base set, set B (BIND DIVS MPYS LST LWP), LIMI, IDLE…LREX | as the 10A |
| BLSK >00B0–>00BF, TMB TCMB TSMB >0C09–>0C0B | the /12's states |
| AM >002A, SM >0029, SLAM >001D, SRAM >001C | the /12's states with a byte count of 4 |
| AR CIR SR MR DR LR STR, CRI NEGR CRE CER | single precision; the 99110A's values and status bit for bit, computed in hardware (decisions 70, 90), below |
| XIT >0C0E, >0C0F | a no-op |
| LDS >0780, LDD >07C0 | the 99000 form, below |
| CR >0301, MM >0302 | two words; word 2 is Td D Ts S in bits 4–15, as AM's (bits 0–3 not checked, as the 99110A's ROM); below |
| everything else on the DM's MID list (§10.5.18): LMF, the 990/12's other instructions, double precision, the Format VIII codes with bit 11 set, LWPI with bits 12–15 not 0, the CTL group's codes with low bits set, >0C00–>0FFF apart from the ones above | MID |

**MID** (with MID mode 0, or a Macrostore table word of >0000; with MID mode 1 see §6.10): a MID opcode sets ILLOP in the error register (>1FC0 bit 13) and takes the level-2 trap, which is what a 99000 does with Macrostore off (DM §4.4.2). The saved PC is the word after the opcode. A bad second word is also MID (DM §10.5.16–17): AM and SM need byte count 4 (bits 0–3 = >4); SLAM and SRAM need >4 and bits 4–5 = 0; TMB, TCMB and TSMB need bits 0–5 = 0 and Ts ≠ 3. Then the saved PC points to the second word, as the DM says, and that word runs as an instruction after the return.

**LDS and LDD** (DM B.3): one word, no operand, privileged (in user mode: PRIVOP). The next instruction's source (LDS) or destination (LDD) goes through the other of map files 0 and 1 (the 99110A inverts PSEL), unless it is register direct, and no interrupt is taken before that instruction ends. LDD followed by LDS (or the reverse) makes both operands long distance; LDS after LDS or LDD after LDD is the same as one (DM B.3). The 990 form's map file 2 is not used. Software loads map files 0 and 1 through the map-chip registers (decision 71, §8.6). (DM Table B.1 swaps the two names; B.3's opcode table and the rest of the manual give LDS >0780 and LDD >07C0.)

**Other rules:**
- **LREX:** the CRU external instruction only, with no NMI (conflict 10 in `compatibility-modes.md`; the 99000 treats it as a user-defined external instruction).
- **User-mode RTWP and LST:** load ST bits 0–5 and 10 and clear bit 6, as the 10A already does (conflict 5).
- **XOP** (DM §10.5.4): with ST11 = 1 it is a MID (DM §4.4.2): with MID mode 1 it enters Macrostore through entry >0812 (§6.10), otherwise it takes the level-2 ILLOP trap like the others, with the saved PC after the opcode and no operand evaluated. With ST11 = 0 it runs through its vector and sets ST6 and clears ST7–ST11; the 990 rule clears only ST7 and ST8.
- **Interrupts and traps** clear ST7–ST11 and keep ST6 (DM §4.3, Table 15); the 990 rule (sim990) clears ST6, ST7, ST8, ST10, ST11 and keeps ST9. Checked by `sw/rtl/t_99xop.asm`.
- **Setup fields** (decision 73; register layout Claude's design): the 99115A setup register at **>7F40** (§10.4), pending and active like >7FA0, in effect only under code 4. Bit 0, the MID mode: 0 = baseline (MID opcodes take the level-2 ILLOP trap); 1 = Macrostore first (§6.10): a MID opcode enters Macrostore through the entry table; a table word of >0000 gives the baseline trap. Bits 1–2, the mapper: 0 = the 10A segment mapper; 1 = 99000-style, a TIM99610 (decision 81, §8.7); 2 = none: mapping stays off whatever map control >1FA0 bit 3 says, so addresses are logical >0000–>FFFF, LDS and LDD change nothing and no mapping error occurs (the bit itself still reads back as written, and the map files can still be loaded); 3 = reserved, behaves as 0. Defaults 0 and 0. Bits 4–6 (decision 83) are options of mapper 1 that act at once: protection, instruction/data separation and LDS/LDD to the instruction set (§8.7); bit 7 the mapped supervisor (decision 85, mapper 1, §8.7) and bit 8 restartable faults (decision 85, either mapper, §8.8), the same way. There is no >F800–>FFFF window under code 4 (below).
- **CPU ID** in error-register bits 0–3 (>1FC0): >0003 (decision 82; the DM gives the 99000 none).
- **Default device map:** the 10A's placements (decision 84): >0D85 plus the code, the 9902 console at >1700 on level 8, the line clock on level 5, the disk (on the CRU, below) on level 13.
- **Platform** (decisions 74, 75; the addresses and formats are Claude's design). Programming details for the disk are in `docs/disk-programming.md`.
  - **No TPCS window:** the mapper's `nowin` input turns off the forcing of logical >F800–>FFFF to physical >1FF800 (§8), so with mapping off those addresses are RAM at >00F800–>00FFFF, and the LOAD vector at >FFFC is RAM. `memsys` (input `nodev`) doesn't decode the device page at physical >1FF800: an access there is a TILINE timeout, as for any address with nothing behind it.
  - **Disk controller on the CRU:** registers W0–W7 (§11.2) are the parallel CRU words at R12 = >9F40–>9F4E (bit addresses >4FA0–>4FA7), privileged as all CRU from >9C00 up (§7.2). A word transfer (LDCR or STCR with a count of 0 or 9–15, and R12 bit 0 set as for all parallel transfers, above) reads or writes the register; a byte read returns its left byte; a byte write is ignored. `crusys` takes the transfer and passes it to the controller's register port, which `memsys` uses in the other personalities. Interrupt level and DMA are as in §11.2.
  - **24-bit buffer address** (decision 75): W6 bits 7–0 are buffer address bits 23–16 (bits 4–0 only in the 990 personalities). The RTL's physical space is 21 bits: a DMA access with bits 23–21 not 0 reaches no memory, and is not reported (a memory access has no acknowledge, so the controller can't know; the user, decision 75).
  - **Console:** the 9902 at >1700, on the CRU already, with the 10A's levels.
  - **Boot:** the BIOS loads the entry's device into RAM before the hand-over (§10.8): a boot image from the SD card (sector 0 on) or from the configuration flash (>3C0000), or the resident boot ROM's 512 words. The restart under code 4 then takes the LOAD vector from RAM. Boot image header, 5 words: >9915; the load address (even); the length in words, header included (5 or more); WP; PC. The BIOS loads the image whole at the load address and writes WP and PC to >FFFC. The image may not touch >0100–>0FFF (the BIOS's RAM) or >D000–>F7FF (the overlay, decision 97); an image that breaks a rule, or has the wrong magic, is refused. `sw/board/hello99.asm` is an example. Magic >9916 (decision 78) adds words 5 and 6, a Macrostore address and length in words: that section follows the image's own words and the BIOS sends it through the load port (§6.10) before the hand-over (§17.39; example `sw/board/hello99ms.asm`).

**CR and MM** (DM B.4; Claude's design for the RTL): both load their operands through the multiple-precision engine (§6.7), two words each, word-aligned; mode 3 steps the source by 4 and the destination by 4 (CR) or 8 (MM), and LDS/LDD apply as to any source and destination.
- **CR** (compare reals): the FPU computes (DA) − (SA) and nothing is stored. L> if the difference is not 0, A> if (SA) > (DA), EQ if equal, C and OV reset (decision 70). When the difference overflows (the FPU then forces its sign +) the operands' signs differ, and SA's sign gives A>.
- **MM** (multiply multiple): (SA,SA+2) × (DA,DA+2), 32 × 32 unsigned, the 64-bit product to DA…DA+6, one bit a clock. EQ if the product is 0; L>, A>, C and OV reset.

**Floating-point status** (decision 70, the 99110A's ROM):

| Instructions | C, OV |
|---|---|
| AR SR MR DR | as the 990/12 |
| CIR CER | C set, OV reset |
| CRI CRE | C and OV set when the value is out of range, else both reset |
| LR STR NEGR | unchanged |

**Floating-point values** (decision 90): the 99110A's, bit for bit. AR SR MR DR CRI CRE LR STR NEGR CR go to `rtl/fpu.v` with its input `rom` set (Claude's design), which gives the results of the 99110A's Macrostore ROM as `sim/fp99model.py`, Claude's step-for-step reading of the ROM, computes them; the core never runs the ROM. CIR and CER use the 990/12 path, whose results already were the ROM's; MM is the core's. Where the 99110A differs from the 990/12 (`99110a-macrorom.md`):

- AR SR CR: an operand 6 or more digits below the other is dropped; a 0 FPA (high word 0) returns the operand as it is, unnormalized; a 0 operand returns the FPA as it is; the guard digit is the last digit shifted out in alignment.
- MR: the operands are not normalized first. DR: two 32/16 divides and a correction, then one or two digits right without normalizing.
- Overflow and underflow leave what the ROM's registers hold at that point, and the status is computed from it.
- CR: the status of the ROM's aligned difference (SA) − (DA), as above.
- CRI writes R0 and R1 (the ROM's common exit); R1 is the low word of the ROM's shifted fraction, or 0 out of range.
- L> A> EQ come from both result words: a word with a zero fraction but a sign or exponent is L>, not EQ.

The `rom` path shares the 990/12 path's multiply step (24 steps for MR, 16 for DR's correction), divide step (DR's three 32/16 divides, 16 steps each), fix shifter, and result and status registers; its align, add, normalize and DR correction are its own. A digit of shift or a bit of multiply or divide a clock; at most 155 clocks (an underflowing normalize). It is built with the FPU (`FPU` = 1).

### 6.10 99115A Macrostore (decision 77)

The user chose the 99000 model of DM §7.3, an 8 KB Macrostore RAM and a CRU load port (decision 77). Nothing of Macrostore appears on the external bus (decision 34). Details not given by the DM are Claude's choices and are marked.

**Space and loading.** Macrostore is its own 64K space. The RAM (in `crusys`, `MS_AW` = 12: 4K words, Macrostore >0000–>1FFE) is built when the build accepts code 4. Above the RAM, reads give >0000 and writes are dropped. The 99000's map: MRAM (the Macrostore workspace) at >0000–>001E, the entry table at >0800–>0812, the 99110A's MROM range up to >0BFE, its external Macrostore from >1000 (the >AAAA marker of DM §7.3.6 at >1000 is ordinary RAM here). The RAM keeps its contents over restarts and RSET (Claude's choice); it is not cleared at power-up beyond what the FPGA loads (zeros). The lock (decision 82, >7F40 bit 3, §10.4) drops load-port writes until a hard reset; the address still steps, reads still work, and MID code's own writes to Macrostore are not affected. Load port (privileged, any personality code):
- **>7F00**, address register: 16 bits, a byte address (bit 15 ignored), read and write.
- **>7F20**, data register: a 16-bit LDCR writes the word at the address, an STCR of any width reads it (a byte read gives the left byte); each adds 2 to the address. A write of another width is ignored and leaves the address.

**Entry** (MID mode 1 under code 4, setup bit 0 at >7F40). A MID opcode (§6.9's list), XOP with ST11 = 1, or a bad second word of AM SM SLAM SRAM TMB TCMB TSMB reads the entry-table word: opcode bits 5–7 select >0800–>080E for single-word opcodes (DM Table 7), >0810 is the bad second word, >0812 the XOP. A table word of >0000 (Claude's choice) gives the baseline trap of §6.9 instead. Otherwise, in Macrostore: R13 = the old WP, R14 = the old PC (the word after the opcode; for a bad second word, the second word), R15 = the old ST, R5 = the opcode (the second word for a bad second word), R3 = the long-distance flags in bits 0–2 (>E000 when no LDS/LDD is active; DM §8.3's table: 110 LDS, 100 LDS LDS, 011 LDD, 010 LDD LDS, 000 LDS LDD), with bits 10, 11, 14, 15 of the first word for a bad second word and zeros elsewhere; R2 = the first LDS/LDD's address + 2 when one is active (otherwise unchanged). Then WP = >0000, PC = the table word, ST unchanged.

**In Macrostore** (DM §7.3.3):
- Instructions, workspace registers and immediate operands are in Macrostore space; symbolic addresses too. As base registers (*R, *R+, @X(R)), the registers at workspace addresses >04 >06 >0C–>14 >18–>1C (R2 R3 R6–R10 R12–R14 when WP is a multiple of >20) reach main memory, through the map ST8 selects; the others reach Macrostore (DM Tables 9, 10).
- Long distance: an access through R6 or R8 (source codes) goes through the other map when LDS is active, through R7 or R12 (destination codes) when LDD is; after an EVAD whose target's Ts (Td) is 0, R8 (R7) counts as a workspace access and does not. The flags belong to the MID instruction, so they hold through the whole routine until it leaves (DM §8.3: >0380 and >0382 clear them, >0384 carries them to the next instruction). R3 bits 0–2 are a copy made at entry: writing R3 does not change the flags (DM §8.3 describes only the copy, and the 99110A's own LDS/LDD routine only reads R3 before its >0384 return; the user kept this, 2026-12-17).
- Super-privileged: no privilege check. No interrupt is taken (NMI included), and the 990/12 interruptible instructions do not stop. AF is not set by ST4 and ST10; a routine sets them in R15.
- **SBO** (>1Dxx) jumps when an interrupt is pending (NMI, or a level the mask allows); **SBZ** (>1Exx) jumps when EQ is 0 and none is pending; **TB** does nothing (the DM leaves it undefined; Claude's choice).
- **EVAD** (>0100–>013F; DM §7.3.3.5, Table 11): its operand is a word in format 1 form; the source field (bits 10–15) and the destination field (bits 4–9) are evaluated against the user's WP (R13) and PC (R14) in main memory, the source first: R8 = the source address, R7 = the destination address; mode 3: R10 = the address of the user's source register, R9 the destination's; no autoincrement is done; R14 += 2 for each index or symbolic word. EQ = (Ts = 3), L> = (Td ≠ 3), as the 99110A's ROM uses them. R4 is not touched. EVAD outside Macrostore stays MID.
- **RTWP forms:** >0380 leaves Macrostore (WP PC ST from R13–R15) and clears the long-distance flags; >0382 does the same and sets ILLOP, so the level-2 trap follows; >0384 leaves keeping the flags for the next instruction, with no interrupt before it; >0381 is an RTWP inside Macrostore. A MID opcode inside Macrostore leaves as >0382 does (Claude's choice; the DM does not say).
- BLWP inside Macrostore takes its vector by the operand rules and puts the new workspace in Macrostore.

Tests: `sw/rtl/t_99ms.asm` (RTL-only, from the DM): the load port, entry and its registers, the base-register split, the baseline fallback, >0382 and a MID inside, EVAD as an emulated move (register, *R+, indexed, symbolic), SBO and SBZ, super-privilege from a user program, a bad second word, XOP with ST11, LDS and LDS LDD before a MID.

## 7. Privilege (decision 11, decision 15)

### 7.1 Privileged instructions in user mode

Per TMS99105A §4.4.4 (decision 11): the instruction completes its **operand fetches and their address side effects** (autoincrement, symbolic/IOP fetches); **I/O writes and privileged state changes are suppressed**; **PRIVOP** (error bit 14) is set; the level-2 trap is taken when the instruction completes, **only if the mask ≥ 2**, with **saved PC = next instruction**. With mask < 2 the flag stays set and the trap is taken once the mask is raised (it is a pending level-2 request).

Per instruction: LIMI fetches its immediate and does not load the mask; LMF reads nothing (its operand is a register number; it does not read the six words) — **[Open]** confirm whether LMF reads the six words before the check (default: does not); LDS/LDD evaluate and fetch their operand address but do not load map file 2 and set no long-distance flag; IDLE, RSET, CKON, CKOF, LREX have no effect and issue no CRU write.

### 7.2 CRU privilege

The privileged CRU range is **CRU address ≥ >1C00** (bit address ≥ >0E00) in the serial half, plus the whole parallel half (address MSB = 1) at ≥ >9C00. Checked once per transaction on the field's first and last bit addresses.

- **Outputs** (SBO, SBZ, LDCR) in user mode to the privileged range: operand fetched (autoincrement happens), write suppressed, PRIVOP, trap as §7.1.
- **Inputs** (TB, STCR), selected by **metaregister bit `CRUIN990`** (decision 15; §10.4):
  - `CRUIN990` = 0 in the zero (10A) state **[Open — default chosen to match sim990, our reference]**: TB and STCR to the privileged range in user mode are violations; TB leaves EQ unchanged; STCR leaves its destination unchanged **[Open: sim990 stores 0; default unchanged]**; PRIVOP; trap as §7.1.
  - `CRUIN990` = 1: 99105A behaviour: TB unprivileged; STCR completes and stores, then PRIVOP and the trap.
  - Note the polarity: decision 18 makes the all-zero metaregister the 10A personality, so the 10A's behaviour must be the 0 value. Whether the real 10A privileges TB is unconfirmed (its CRU map says only writes above >1C00 are privileged); RTL 1 follows sim990 -m 10A.

## 8. Memory mapping (990 segment mapper)

### 8.1 Map files

Three map files 0, 1, 2, each L1, B1, L2, B2, L3, B3 (16-bit registers), loaded from six memory words in that order (Asm Ref §3.74.1, §3.79).

- A **limit word** holds the one's complement of the 11-bit limit in bits 0–10; bits 11–13 ignored; bits 14–15 protection (990/12 only; stored, ignored in RTL 1).
- A **bias word** holds the 16 most significant bits of a 21-bit physical bias: physical bias = B << 5.

### 8.2 Translation

With map enable on, for logical byte address LA (16 bits) and the selected map file:
- Let `P = LA[0:10]` (the 11 most significant bits). Segment 1 if P ≤ ~L1[0:10], else segment 2 if P ≤ ~L2[0:10], else segment 3 if P ≤ ~L3[0:10], else **mapping error**.
- Physical byte address `PA = LA + (Bs << 5)`, 21 bits, where Bs is the selected segment's bias. (Check: the Asm Ref example maps >1100 with B2 = >188F to >0322E0.)
- With map enable off, `PA = {5'b0, LA}`.
- With all map registers zero and mapping on, every limit is >FFFF and B1 = 0: identity mapping (Asm Ref).

### 8.3 Which map file

- Map file 0 when ST8 = 0, map file 1 when ST8 = 1 (`m_map` from the core).
- **Vector fetches** (INTA) use map file 0.
- **Map file 2** for an operand selected by LDS/LDD (§8.5).
- **TPCS window:** with mapping off, or with map file 0, logical >F800–>FFFF goes to physical >1F0000 + LA (>1FF800–>1FFFFF), whatever the limit registers say: the mapper forces bits 16–20 to 1. Not under code 4, the 99115A (decision 74, §6.9). Under map files 1 and 2 those logical addresses are mapped like any other. This is the 990/10 behaviour in `compatibility-modes.md` (conflict 2). Taken from sim990 3.6.0 `mapaddr()` (2026-12-13) and implemented in `rtl/mapper.v`; the 990/10 HW Ref memory-mapping section has not been checked against it yet.

### 8.4 Map control and errors

- **Map control at CRU >1FA0:** bit 3 = map enable (SBO on, SBZ off; TB reads it); bit 4 = clear mapping error (SBO). This follows sim990 and V6 (`sbo mapon`) and the 10A's ">1FA6 map enable"; the OCR'd Asm Ref text says "bit 4" for enable, which is taken to be an OCR or edition difference **[Open: confirm]**.
- **Mapping error:** a logical address beyond L3 does not access memory (`m_err`); set error bit 11; level-2 request (§6.4). The faulting instruction is abandoned at that access: **[Open]** precise behaviour (V6, a swapping Unix, treats it as fatal); RTL 1 completes no further writes of that instruction and saves PC = next instruction.

### 8.5 LDS and LDD (990 form, decisions 9 and 12)

- Format VI with a general source operand. Privileged; require map enable.
- Action: read six words at the operand's effective address (through the current map) into **map file 2** (L1, B1, L2, B2, L3, B3), then set the **LDS** or **LDD** flag for the next instruction.
- The next instruction's **source** operand (LDS) or **destination** operand (LDD) is mapped through map file 2. Not applied when that operand is register direct (Td/Ts = 0); for LDS, not when the next instruction is B, BL or BLWP (the 10A quirk of mapping BLWP's source is **off**, conflict 7). For single-operand instructions the operand is the source.
- Only the operand data cycles (SOP/DOP) use map 2; instruction fetches, IOP words and register accesses do not; with indirect modes the register is read through the normal map and only the operand access goes through map 2.
- Interrupts are inhibited until the next instruction completes. Both flags clear when the next instruction completes or on any context switch.
- Chaining (LDS then LDD, etc.): the second instruction's own six-word read is mapped through map 2 if the first flag applies to its source (990/12 behaviour; 990 Asm Ref footnotes). RTL 1 implements two independent flags and this rule.
- Saved PC on a fault inside the prefixed instruction: **[Open]** RTL 1 saves PC = next instruction (no restart support needed for V6).

### 8.6 Map-chip registers (99115A, decision 71)

Under mapper setting 1 the same range holds the TIM99610's 16 page registers instead (§8.7).

Under personality code 4 the map files are loaded and read through the 10A's map-chip register range, parallel CRU >9F80–>9FFE, with the 99000's bit-parallel I/O (DM §5.4, §10.5.7): when bit 0 of R12 is 1, LDCR and STCR make one transfer, of a byte (CNT 1–8) or a word (CNT 0, 9–15); CNT 3 and 11 then step R12 by 1 or 2 (the DM's table; its text is garbled there). The DM reserves CNT values other than 2, 3, 10 and 11; the RTL treats them by size and does not step R12.

Layout (Claude's design; the 10A manuals we have give only the range): map file f (0–2), word w (0–5, in L1 B1 L2 B2 L3 B3 order) at R12 = >9F80 + >10·f + 2·w, so file 0 at >9F80–>9F8A, file 1 at >9F90–>9F9A, file 2 at >9FA0–>9FAA.
- Word transfers only; a write changes that one word of the live map file at once (no staging, unlike LMF), as with a 74LS610's registers. Limits read back with bits 11–15 = 0 (§8.1).
- The other words of the range, byte transfers to it, and all other parallel addresses go out on the CRU port as one field of 8 or 16 bits; nothing in RTL 1 answers there (writes are lost, reads give 0).
- In user mode an LDCR to >9C00–>FFFE is a privilege violation and writes nothing (DM §10.5.7; the same rule as >1C00–>7FFE). STCR there follows the CRUIN990 metaregister bit, as in the serial half.
- Map enable and mapping errors are the 990's (§8.4, CRU >1FA0).

Implementation: the core decodes the range itself and uses the mapper's ports (a direct-write strobe `ml_dw` beside the LMF staging port, and the readback port), as it already does for LMF.

### 8.7 The TIM99610 mapper (99115A mapper setting 1, decision 81)

A model of the TIM99610 (SN74LS610) wired as in DM Figure 14; design in `docs/mapper99.md`.
- **Registers:** 16 page registers, R*n* at parallel CRU R12 = >9F80 + 2*n* (>9F80–>9F9E), word transfers as in §8.6 (LDCR or STCR with CNT 0 or 9–15; CNT 11 steps R12 by 2), privileged. Bits 4–15 are the frame, physical address bits 23–12; bits 0–3 read as 0 and are ignored on write. A write takes effect at once. Cleared by a hard reset, kept by a restart. The 990 map files are untouched while setting 1 is active.
- **Mapping:** with map enable on (CRU >1FA0 bit 3) and PSEL low, i.e. the access goes through map file 1 in the code-4 rule (ST8 = 1, or ST8 = 0 with an LDS or LDD operand; never a vector fetch): physical = frame of register A0–A3, then A4–A15. Otherwise physical = logical (the 610's pass mode).
- **No mapping errors.** A frame with no memory behind it gives a TILINE timeout (§9). A frame with bits 23–21 set (frame >200 and up) reaches nothing in this RTL's 21-bit space: the mapper sends it to >100000, where nothing answers.
- **Implementation:** `rtl/mapper.v` (`p610`, `pgv`; register *n* through the direct-write and readback ports as {file bit 0, index}), `rtl/core.v` (`p610`: the map-chip decode takes >9F80–>9F9E). Tests: `tb_mapper` (registers, 4,000 random translations, the 990 files kept), `sw/rtl/t_99p610.asm`.

**Options (decision 83; the layout is Claude's design).** Three bits of the setup register >7F40 (§10.4): bit 4 **PROT** (protection), bit 5 **IDS** (instruction/data separation), bit 6 **LDI** (LDS/LDD to the instruction set). They act only with mapper setting 1 under code 4, take effect at once, read back, are kept by a restart and a code change, and are cleared by a hard reset. With all three 0 the mapper is the plain 610 above.
- **Register bits 0–1:** each register keeps bit 0 (>8000, **not valid**) and bit 1 (>4000, **write protect**) as written; bits 2–3 are still dropped. While PROT is off they are not used and read 0, so a 610 program sees no change.
- **PROT:** a mapped access (the rule above) through a register with bit 0 set, or a write through one with bit 1 set, is a mapping error: error register bit 11, level 2, the access not done and the instruction abandoned, as the 990 mapper's (§8.4). The saved PC is the next instruction's (for a fetch fault, the word after the failed fetch), unless RST makes the fault restartable (§8.8). Supervisor accesses (PSEL high) are checked only through the supervisor set (MSV, below).
- **IDS:** a second set of 16 registers at parallel CRU >9FA0–>9FBE (R*n* at >9FA0 + 2*n*, same transfers and bits) maps instruction fetches and immediates (access kinds IAQ and IOP) while IDS is on; all other accesses use the first set. A user program gets 64 KB of code and 64 KB of data.
- **LDI:** while LDI and IDS are on, the operand access of the instruction after LDS or LDD (the one through map file 1 in the code-4 rule, kinds SOP, SOPL, DOP) uses the instruction set, so a supervisor can load code into a user's instruction space; with LDI off it uses the data set.
- **Fault registers** (read only, STCR at parallel CRU >9FC0 and >9FC2, privileged): the logical address of the last fault, and its status: >8000 not valid, >4000 write protect, >2000 a write, >1000 an instruction fetch or immediate, >0800 through the instruction set, >0400 through the LDS/LDD map. Each fault overwrites them; a hard reset clears them.
- **MSV (decision 85, >7F40 bit 7):** a third set of 16 registers at parallel CRU >9FE0–>9FFE (R*n* at >9FE0 + 2*n*, same transfers and bits) maps supervisor accesses (map file 0 in the code-4 rule: PSEL high) while mapping is on, so the kernel need not sit in the first 64 KB physical. Vector fetches (access kind INTA: reset, interrupt, XOP and MID vectors) always pass through unmapped. PROT checks the set as it checks the others; IDS and LDI don't apply to it. A fault through it adds >0200 to the fault status. The set can be loaded and read with MSV off, so a kernel fills it before turning MSV on; the identity is a safe start, since the supervisor's next fetch already goes through it.
- **Implementation:** `rtl/mapper.v` (`xm`, `pgi`, `pgs`, `fadr`, `fst`; inputs `acc`, `we`, `ifetch`, `ldx`, `vec`, `rd_hi`), `rtl/crusys.v` (`xm`, output `s99_xm`), `rtl/core.v` (`m_ldx` on every request; `ml_hi`, and the map-chip decode takes >9F80–>9FBE, >9FC0–>9FC2 and >9FE0–>9FFE under setting 1). Tests: `tb_mapper` (the options), `sw/rtl/t_99prot.asm`, `sw/rtl/t_99rst.asm`.

### 8.8 Restartable faults (99115A, decision 85)

>7F40 bit 8, **RST**, under code 4 with either mapper (the 10A mapper's limit errors and the TIM99610's protection faults). The 990 personalities keep the 990's behaviour (§8.4), so sim990 comparisons and V6 are unaffected. With RST on, a mapping error in an instruction is restartable:
- the saved PC (R14 of the level-2 context) is the address of the faulting instruction, or of the first LDS/LDD of its prefix (the prefix runs again and sets the flags again);
- the instruction's register autoincrements are undone (the core logs up to four, the register's address and old value, and writes them back newest first); WP and ST are as they were before the instruction (a BLWP, XOP or RTWP that faults part way leaves no change);
- memory words the instruction wrote before the fault stay written. Rerunning the instruction writes them again with the same values, since its inputs are unchanged (registers restored, and an instruction's own writes never feed its earlier reads except through autoincrement).
The handler maps the page and returns with RTWP to run the instruction again; for the TIM99610 the fault registers give the address. Not restartable, with the 990 handling: a TILINE timeout; a fault in a trap's context switch (the vector is unmapped, but the new workspace may not be); a fault while running Macrostore code (the MID routine's own accesses). Claude's design; the 990/12 string and list instructions keep their interrupt restart point (§6.7) and are not covered beyond it.
- **Implementation:** `rtl/core.v` (`rf_on`; `iwp`, `ist`, `ul_a`, `ul_v`, `ul_n`, `itrap`; the restart in `S_MEM`, the undo in state `S_UNDO` in `core12.vh`). Tests: `sw/rtl/t_99rst.asm` (TIM99610), `sw/rtl/t_99rst0.asm` (10A mapper).

## 9. Memory: SRAM behind a 16-bit wrapper (decision 50)

RTL 1 has **no external bus** (decision 50). Main memory is the Cmod A7's on-board SRAM, 512K × 8 (19 address lines `MemAdr[18:0]`, 8 data lines `MemDB[7:0]`, active-low `RamCEn`, `RamOEn`, `RamWEn`), behind a wrapper that hides its width:

- **Interface to memsys:** a 16-bit word memory with the same request/acknowledge handshake as §4.1 (request held until a one-cycle acknowledge): word address (18 bits for 256K words), write flag, 16-bit write data, 16-bit read data. A byte-lane write enable (two bits) is provided so a later core can write single bytes without read-modify-write; RTL 1's core always writes words.
- **Byte order:** the 990 is big-endian: the byte at the even address is the left byte (TI bits 0–7). Word *n* occupies SRAM bytes 2*n* (left byte, data bits 15:8) and 2*n*+1 (right byte, bits 7:0).
- **Cycles:** each word access is two byte cycles of `SRAM_WAIT` core clocks each, plus set-up and turnaround. Write cycles are controlled by `RamWEn` with address and data stable around the pulse; the data pins are driven only while writing. Exact timing comes from the SRAM data sheet once the part is confirmed (the 8 ns access time is from a third-party copy of the reference manual, not verified).
- **Pins:** the data bus is bidirectional; inside the core tree it is an `_o`/`_i`/`_oe` triple, resolved in the board wrapper (§2).
- **Address map:** physical >000000–>07FFFF is SRAM (512 KB, the V6 minimum, decision 13). >1FF800–>1FFBFF is the TPCS device window (disk), >1FFC00–>1FFFFF the boot ROM (writes dropped, as in sim990).
- **Missing memory** (any other physical address): **TILINE timeout**. The access completes with `m_tlto`, the core abandons the instruction (no later writes, no status update, as sim990's `inhibitwrite`), and error register bit 15 is set, so level 2 is requested. V6 depends on this: `clearimg` in `v6/mmu_990.s` sizes memory by writing each page through LDD and polling bit 15 with STCR. Claude's proposal, matching sim990 (`simops.c` `mapaddr`); checked by `sw/core/t_tilto.asm`. sim990 differs in one case: a *read* of missing memory with mask < 2 returns the word at the logical address (§13.4).
- **Simulation:** a behavioural model of the async 512K × 8 SRAM on the wrapper's pins (§12.2), so every RAM access goes through the wrapper.
- **Completion in memsys** (Claude's design, 2026-12-14): `m_ack` (or `x_ack` for DMA) comes on the clock the data is ready: with the SRAM wrapper's acknowledge, a workspace cache hit (§9.1) or the block RAM's output (§9.2). Read data comes with it, straight from that source. Only the device window still goes through a separate done state, one clock later. Before this, every access spent one more clock there.
- **Registered decode in memsys** (Claude's design, 2026-12-15, for a 120 MHz clock): memsys registers each request as it accepts it (the mapper's physical address and mapping error, the data) and decodes it from those registers in the next state, `M_ACC`. That state also does the first clock of every kind of access, so nothing takes longer: the SRAM wrapper and the device window see their request in `M_ACC`; the block RAM and boot ROM read from the registered address; a workspace read looks in the cache (§9.1). A mapping error, a TILINE timeout, a ROM write, a block RAM write and a cache hit complete in `M_ACC`, 2 clocks after the request as before. A boot ROM read takes 3 clocks instead of 4. `tl_timeout` (error register bit 15) is now high with the `m_ack` of the timed-out access.

The external bus of `external-bus.md` is out of scope for RTL 1 (§15); it remains the design for the 64-pin module.

### 9.1 Workspace cache (decision 57; the design is Claude's proposal)

- **Where:** in `memsys`, on physical addresses after the mapper. Mapping errors, TILINE timeouts and the map are checked before the cache, as for any access.
- **What it holds:** SRAM words only, 2^`WSC_AW` of them (default 256), direct-mapped on physical word address bits `WSC_AW`:1, tagged with bits 18:`WSC_AW`+1, one valid bit each. The data and tags are an inferred memory (distributed RAM on the Artix-7); the valid bits are registers, cleared at reset. `WSC_EN` = 0 leaves the cache out.
- **Filling:** the core marks workspace-register accesses (`m_kind` = WS) and the map-file words that LMF, LDS and LDD read (`m_kind` = GM) with `m_ws`. A WS read that misses fills its entry from the SRAM; a WS write fills or updates its entry. The map words were added on 2026-12-14 for the user's item "remember the last LDS/LDD map": when LDS and LDD load a map block they loaded before, its six words now hit (Claude's form of the item; it needs no new state in the core or mapper, and stays correct when the map words are written, because writes update the cache).
- **Write-through:** every write still goes to the SRAM. Any SRAM write, from the core (any kind) or from DMA, also updates an entry that holds its address. So the SRAM is always current, and nothing has to happen on BLWP, RTWP, interrupts, LWPI, LMF, LDS/LDD or a map change: the cache is keyed by physical address, and another workspace simply uses other entries. A register reached by an ordinary memory address, by another map, or by the disk is seen correctly.
- **Reads:** a WS read goes to a look-up state one clock after memsys accepts it. A hit completes from the cache in that state (2 memsys clocks in all); a miss goes on to the SRAM, one clock later than without the cache. Other reads (instruction fetches, operands, DMA) go to the SRAM as before.
- **Words only:** RTL 1's core writes whole words (byte writes are read-modify-write in the core), so entries never need byte merging.
- **Tests:** `tb/unit/tb_memsys.v` (random accesses from both masters on colliding addresses, with an 8-entry and a 256-entry cache), plus every core test and M2–M4.

### 9.2 Block RAM main memory (`MEM_KB`; Claude's design, for measurement only)

The user asked for a perf build with block RAM in place of the 512 KB SRAM (2026-12-14). It is a speed measurement build, not a platform: decision 13 still requires at least 512 KB.

- **Parameter:** `memsys` `MEM_KB` (passed through `tms99k_top`, `tb_core` and the Cmod A7 wrapper). 0, the default, is the SRAM, unchanged.
- **Layout:** `MEM_KB` KB of 16-bit words at physical 0, one inferred memory (`g_bram`). Physical addresses from `MEM_KB` KB up to the boot ROM are no memory and get a TILINE timeout, so V6 sizes memory as usual (`Mem..128KB`). The memory is zeroed at start, as the FPGA's block RAM powers up.
- **Timing:** a write takes 2 memsys clocks (accepted, then written and acknowledged, from the registered address and data), a read 3 (accepted, RAM addressed, acknowledged with its output). Until 2026-12-14 a read took 4 clocks and a write 3. Reading straight from the mapper's output as the access is accepted (2 clocks) was tried and missed timing at 192 KB, where the read address fans out to 48 RAM tiles. Word access only, as with the SRAM.
- **Workspace cache:** left out when `MEM_KB` is not 0 (a hit could not be faster).
- **Size chosen:** 128 KB (Claude's choice). V6 counts 64 KB slots, so 128 KB (kernel and one process slot, 32 RAMB36) or 192 KB (48 RAMB36) are the useful sizes. 192 KB leaves no room for the instruction-timing ILA (15 RAMB36 at 8192 samples). V6 1.3.1 runs the M4 smoke test in sim990 at both 128 KB and 192 KB.
- **Builds:** `perfbram` (128 KB, with the instruction-timing ILA) and `bram` (192 KB, no ILA; the user chose it, 2026-12-14) in `board/cmoda7/build.sh`.
- **Tests:** `tb_core` has a backdoor into the block RAM for loading and dumping (`g_mem`). The core tests match sim990 on `build/tb_core_b128.vvp` except `t_tilto`, which probes the 512 KB boundary. The V6 smoke test runs on `build/vl/tb_core_v6b128` (§17.17).

## 10. CRU devices and the control block

### 10.1 Error status register, CRU >1FC0 (16 bits)

| Bit | Meaning | Set by | Cleared by |
|---|---|---|---|
| 0–1 | CPU ID of the active personality (§10.4): 10A >0002, /12 >0001, /10 >0000, 99115A >0003 (decision 82) in an STCR 16 | the active code | — |
| 2–3 | 0 | — | — |
| 4 | Arithmetic fault (AF) | OV with ST10 = 1 | SBZ 4 |
| 11 | Mapping error | §8.4 | SBZ 11, or map control bit 4 |
| 13 | Illegal opcode (ILLOP) | §6.3 | SBZ 13 |
| 14 | Privilege violation (PRIVOP) | §7 | SBZ 14 |
| 15 | TILINE timeout | access to physical memory that isn't there (§9) | SBZ 15 |
| others | 0 | — | — |

Level 2 is requested while any of bits 4–15 is set (gating per §6.4). Bit *n* is CRU bit >1FC0 + 2*n*, so STCR 16 returns bit *n* as value bit 2^*n* (>0002 on a 10A with no errors). Writing bits 0–3 has no effect. A written bit 4–15 takes the written value: SBZ clears, SBO or a 1 in an LDCR field sets (Claude's choice, as sim990; lets software test the trap path). Reset and RSET clear bits 4–15 (RSET: Claude's choice, as sim990, §6.6).

### 10.2 Map control, CRU >1FA0: §8.4.

### 10.3 Front panel stub, CRU >1FE0

Write: bits 0–15 latch the data lights (V6 writes them every clock tick); bit 11 is the fault light. Read: all switches open (0). The latched value is visible to the testbench (`panel_lights`) for debugging. NMI from the panel is the testbench `nmi` input.

### 10.4 Core control block, CRU >7F00–>7FFE (decision 23)

Decoded from the full 15-bit CRU address in every personality, never wrapped. Privileged (user-mode access is a violation per §7.2).

- **>7FC0, core ID, read-only (16 bits):** RTL 1 value **>3C1C**. Bits are numbered as the 990/10A numbers the error register (decision 51): CRU bit >7FC0 + 2*n* is value bit 2^*n* in an STCR 16, as the 10A's CPU ID reads >0002. Signature: bits 2 and 3 set (value >000C), which no 10A error-register read produces. The other bits (>3C10) are a version placeholder **[Open: version field layout]**. Writes ignored.
- **>7FE0, metaregister (16 bits, zero on hard reset, kept on warm start):**
  - bit 0 `CRUIN990` (§7.2);
  - bits 1–12: reserved, read as written, no effect;
  - bits 13–15 (CRU >7FFA–>7FFE, value >E000): **the personality field** (decision 63; step 9 of §14, design Claude's). It reads the **active** code. A write transaction that touches any of the three bits ends by checking the code it built (bits it didn't write keep the pending code's value). A code the build accepts (parameter `PERS_OK`, bit *n* for code *n*) becomes the **pending** code and loads that code's default device map into the pending map; any other code is refused and changes nothing. Codes: 0 990/10A, 1 990/12, 2 990/10, 4 99105A, 5 99110A, 3/6/7 reserved. `tms99k_top` accepts only 0 until the /12 and /10 instruction sets exist; `tb_core` accepts 0–2.
- **>7FA0, setup register (16 bits, read/write):** the pending device map. Value bits (STCR 16):
  - 0–3: line clock interrupt level;
  - 4–7: console interrupt level;
  - 8–11: disk interrupt level;
  - 12: console model, 0 = TMS9902 at >1700 (§10.5), 1 = TTY/EIA at >0000 (§10.6);
  - 13–15: the pending code, read-only.
  
  Level 0 disconnects the device. Defaults: codes 0 and 4 >0D85 (9902, disk 13, console 8, clock 5; code 4 by decision 84); codes 1 and 2 >1D65 (EIA, disk 13, console 6, clock 5), plus the code in bits 13–15.
- **>7F40, 99115A setup register (bits 0–8; decisions 73, 82, 83, 85; §6.9):** bit 0 the MID mode, bits 1–2 the mapper. A write sets the pending value and a read returns it; a restart makes it active; choosing a personality code loads 0. The active value acts only under code 4. Bit 3 is the Macrostore lock (decision 82, §6.10): a write of 1 sets it at once, a write of 0 does nothing, only a hard reset clears it; it reads back, and reads 0 in a build without Macrostore. Bits 4–6 are the TIM99610 options PROT, IDS and LDI (decision 83, §8.7), bit 7 MSV (§8.7) and bit 8 RST (§8.8; decision 85): read/write, acting at once, cleared only by a hard reset. Bits 9–15 read 0, writes ignored.
- **Restart:** when the core takes NMI, from the LOAD pin or LREX, it pulses `restart` and crusys copies the pending code, map and 99115A setup fields into the active ones, before the vector is fetched. Hard reset sets both to code 0 and its defaults. With nothing written since the last restart, pending equals active, so LOAD keeps the personality (decision 19).
- **The active copy drives:** the CPU ID in error-register bits 0–3 (code 0 >0002, 1 >0001, 2 >0000, 4 >0003; §10.1), the console model (`console.v`), and the levels (`irqroute.v`; `rtclock` takes its level as an input).
- **`irqroute.v`** picks the highest-priority request among the internal devices (line clock, 9902, EIA, disk) and merges it with `intctl`'s. `intctl` keeps NMI and its 15 request lines, which only the testbench's test device uses; in `tms99k_top` they are 0 and its encoder folds away. The levels and each pair's priority order are registered, since they change only at a restart. The device requests are registered too, so a request reaches the core a clock after the device changes it. That is safe because software can drop a request only in ways that leave the register time to follow before the core's next instruction boundary: CRU writes (crusys now acknowledges a write two clocks after the last bit's strobe, one more than before), memory writes to the disk's registers (memsys spends a clock in `M_DONE` after `d_ack`), and taking the clock's level (the new mask blocks it). All of this keeps the interrupt path into the core short enough for 120 MHz (§17.20).
- **Not yet:** the active code doesn't change the instruction set (§14 step 11) or the boot ROM (step 10), and a restart doesn't change `CRUIN990`.
- >7F80–>7F9E: the flash controller (§10.7).
- >7F60–>7F7E: boot control (§10.8).
- >7F40–>7F44: the 99115A setup fields (§6.9, decision 73).
- >7F20–>7F3E: the Macrostore load port's data register, >7F00–>7F1E its address register (§6.10, decision 77); read 0 in a build without Macrostore.
- >7F46–>7F5E: reserved, read 0, writes ignored.

### 10.5 TMS9902 console, CRU >1700 (interrupt 8)

The console of the 990/10A personality (§10.4); the 990/10 and /12 personalities use the TTY/EIA interface of §10.6 instead.

A register-level model of the TMS9902 ACC sufficient for V6's `drv_tty9902.c` and `boot10a` (`v6-boot-contract.md`): reset (SBO 31), control register load (LDCR 8 bits, >8300 by V6), interval register skip (SBZ 13), receive/transmit rate (>002B), RTS (SBO 16), receive and transmit interrupt enables (SBO 18/19), status bits 16 (rx int), 17 (tx int), 21 (receive buffer loaded), 22 (transmit buffer empty), transmit buffer load (LDCR 8 bits at bit 0 with the register-select flags clear), receive buffer read (STCR 8). Multi-bit writes are applied in ascending bit order (the select flags clear when the last bit of a register is written).
- Interrupt 8 is requested while (rx int enable and receive buffer loaded) or (tx int enable and transmit buffer empty), as V6 expects.
- **10A control latch at CRU >1740** (bits 32, 38, 39 relative to >1700: DTR, interrupt enable, ACA enable): stored; interrupt enable gates interrupt 8 **[Open: confirm gating]**.
- Serial side: on the board, the Cmod A7's USB-UART (decision 50): `uart_rxd_out` and `uart_txd_in`, no RTS/CTS, so no hardware flow control. A byte-wide interface (`con_tx_valid`, `con_tx_byte`, `con_rx_valid`, `con_rx_byte`, `con_rx_ready`) sits between the 9902 model and the UART; the testbench drives it directly, offering a character only when `con_rx_ready` is high, as the bridge's FIFO does (decision 54). Character timing comes from `UART_DIV` (the rate register value is stored; whether it sets the real baud rate is **[Open]**).

As built (2026-12-13; Claude's choices where noted):
- **`rtl/tms9902.v`** models the register behaviour of the real chip:
  - Load flags LDCTRL > LDIR > LRDR/LXDR select where data bits 0–10 go; writing a register's last bit clears its flag.
  - The transmit buffer clears XBRE when the last bit of a character is written (length from control bits 0–1).
  - Any write to RIENB clears RBRL and ROVER; TIMENB clears TIMELP/TIMERR; DSCENB clears DSCH; RESET (bit 31) and RSET reset the chip.
  - Status bits 16–31 as the data manual: INT = RBINT | XBINT | TIMINT | DSCINT; FLAG = any load flag or BRKON.
  - CTS follows RTS, as sim990. A received character over an unread one overwrites it and sets ROVER.
  - The interval timer runs at `TIM_UNIT` core clocks per unit.
  - Not modelled: parity, framing, break and test mode (stored only); the control register's stop/parity/clock bits; the rate registers (stored).
- **10A latch (>1740, bits 32–39):**
  - Stored. DTR also drives DSR and DCD.
  - Bit 38 gates the level-8 request (the default in §16).
  - Bits 35 and 36 read 1, as sim990's 10A port.
- **Serial side:** a valid/ready byte handshake. XSRE is "nothing offered and the bridge ready", so transmit timing is the real UART's.
- **`rtl/con_uart.v`:** the bridge, fixed 8N1 at `CLKS_PER_BIT` (default 868: 115200 baud at 100 MHz; Claude's choice, the rate is a build parameter until §16's open item is decided). A character with a bad stop bit is dropped.
- **Input buffering (decision 54; the mechanism is Claude's proposal):**
  - **The FIFO:** `con_uart` puts received characters in a FIFO of 2^`RX_FIFO_AW` (default 256, V6's `TTYHOG`). It offers the head to the 9902 as a one-clock `rx_valid` when `rx_ready` is high, and never in two clocks running. A character arriving at a full FIFO is dropped and `rx_ovf` pulses.
  - **`rx_ready`:** the 9902 raises it when RBRL is clear and the last character has been taken: read, then acknowledged.
    - **Read:** a CRU read covers any of RBR's bits 0–7. crusys raises `rd_stb` in the clock a read samples its field, with the core's `c_addr` and `c_cnt`.
    - **Acknowledged:** a write to RIENB (bit 18) after the read.
    - **Why both:** V6 clears RBRL (`SBZ RIENB` in `low.s`) before `acarint` reads RBR, then writes RIENB again (`SBO RIENB`). Any RIENB write clears RBRL. Released at RBRL clearing, the next character would overwrite the unread one; released at the read, it could arrive just before the `SBO RIENB` and lose its RBRL. The data manual's order (read, then clear) also ends with the RIENB write.
  - **`RX_HOLD`:** software that clears RBRL without reading, or reads and never writes RIENB again, gets the next character `RX_HOLD` clocks after the last step with RBRL clear (default 2^20; `tb_core` uses 100,000). Input can't stall.
  - **What software sees:** no difference from a 9902. The FIFO only changes when characters arrive.
  - **Tests:** `tb_con_uart` covers order through a slow sink, overflow, and arrivals in the same clock as departures. `sw/rtl/t_rxbuf.asm` takes input in V6's order with no gap between characters, and covers the `RX_HOLD` release.

### 10.6 TTY/EIA interface, CRU >0000 (interrupt 6; §14 step 9)

The console of the 990/10 and 990/12, selected by the active device map (§10.4). `rtl/eia.v`, from sim990's `simeia.c` and V6's `drv_ttyeia.c` and `low.s`; the design is Claude's. `rtl/console.v` holds it and the 9902 and connects the selected one to `con_uart`; the other is not decoded and sees an idle serial side.

| Bit | Write | Read |
|---|---|---|
| 0–7 | the character; writing bit 7 sends it if RTS is set | the received character (TB 0, a 1-bit read, reads 1) |
| 8 | | XMTING |
| 9 | DTR (stored) | TIMERR, 0 |
| 10 | RTS | RCR, 0 |
| 11 | clear WRQ | WRQ: set when a character has left |
| 12 | clear RRQ | RRQ: a character has arrived |
| 13 | clear NSF (no state) | DCD, 1 |
| 14 | interrupt enable | DSR, 1 |
| 15 | diagnostic mode (stored) | INT = RRQ or WRQ |

- The interrupt is requested while enabled and (RRQ or WRQ).
- `rx_ready` (decision 54) is high when RRQ is clear and the character has been read: a CRU read covering any of bits 0–7, but not `TB 0`, which reads the break line. V6 clears RRQ (`SBZ 12` in low.s) before `acarint` reads the character, so with RRQ alone the next character would overwrite one not yet read. This was found booting the V6 /12 image: `2026` arrived as `226`. As a fallback, RX_HOLD clocks with RRQ clear count as a read, so software that clears RRQ and never reads can't stall input. This is the same rule as the 9902's (§10.5) without its acknowledge step; the design is Claude's. Tested by `t_eiarx`.
- Differences from sim990: all 8 bits are sent (sim990 sends 7); WRQ is set when the character has left, not at once; bits are applied one at a time, so a 16-bit LDCR of control bits sends no NUL; STCR 16 returns the character and the status (sim990: >6000 plus RRQ).

### 10.7 Configuration flash, CRU >7F80 (§14 step 10)

`rtl/spiflash.v`, a byte-level SPI master for the board's configuration flash, where the BIOS will keep its settings (decision 64; `boot-sequence.md`). It is in the control block, so it is privileged (§7.2) in every personality. The design is Claude's.

Software runs the flash's commands itself, a byte at a time, in single-bit SPI mode 0 (clock idle low, data out at the falling edge, sampled at the rising one).

| Bit | Write | Read |
|---|---|---|
| 0–7 | the byte to send; writing bit 7 starts the exchange (LDCR 8) | the byte received by the last exchange (STCR 8) |
| 8 | chip select: 1 drives CS# low | chip select as written |
| 9 | — | BUSY: an exchange, or the start-up clocks, in progress |
| 10–14 | — | 0 |
| 15 | — | 1: the controller is present |

- A command: SBO 8, then for each byte LDCR 8 and wait while TB 9 is set, then SBZ 8. The byte received comes from STCR 8 after each exchange. A byte written while BUSY is lost.
- The flash clock is the core clock / (2 × `SPI_HALF`); the board uses 2, so 30 MHz at 120 MHz, inside the 50 MHz of the plain READ command (>03). The input is taken at the end of each high half, so the flash has a whole flash clock from its output edge.
- After reset the controller sends eight clocks with CS# high and shows BUSY meanwhile. On the Cmod A7 the clock pin is the FPGA's CCLK, reached through STARTUPE2 in the board wrapper, and the first three clocks after configuration are lost there.
- Cmod A7 pins: CS# K19, DQ0 (MOSI) D18, DQ1 (MISO) D19; DQ2 (WP#) and DQ3 (HOLD#) are driven high. The part is the Macronix MX25L3273F, 4 MB; the bitstream takes about the first 0.8 MB.
- The testbenches use `tb/models/spiflash_mx.v`, a behavioural model of that part's single-bit commands (RDID, READ, FAST READ, RDSR, WREN, WRDI, PP, SE, BE32, BE, CE), with program and erase times and a count of protocol errors.

### 10.8 BIOS overlay and boot control, CRU >7F60 (§14 step 10)

The first BIOS (decision 64 step 2) runs from a block-RAM ROM that overlays memory while the **overlay** is on. The design is Claude's proposal.

| Region (physical) | Logical, mapping off | With the overlay on | With it off |
|---|---|---|---|
| >00D000–>00F7FF | >D000–>F7FF | BIOS ROM words >0000–>13FF | SRAM |
| >1FF800–>1FFBFF | >F800–>FBFF | TPCS device window (the disk) | the same |
| >1FFC00–>1FFFFF | >FC00–>FFFF | BIOS ROM words >1400–>15FF, with its LOAD vector | the resident boot ROM (`boot10a`) |
| >1FF000–>1FF3FF | (none) | the resident boot ROM, read only | the same |

- The BIOS ROM is 5,632 words (`memsys`, `BIOS_FILE`; 3,584 words at >E000 until decision 97 moved the low part's start to >D000 for the setup text), read only; writes to the overlay are dropped. Only the core sees it: DMA always reaches the SRAM and the resident boot ROM. The overlay is decoded on the physical address, so with mapping off the BIOS sees it at those logical addresses.
- **Boot control register, CRU >7F60 (bit address >3FB0):** write bit 0 sets the *pending* overlay; read bit 0 is the active overlay, bit 1 the pending one; other bits read 0. A restart (NMI taken, from the pin or LREX) makes the pending value active, as for the personality (§10.4). A hard reset sets both to `BIOS_EN` (1 in the board build, 0 in builds without a BIOS, such as the testbench unless `+bios` is given).
- So a hard reset enters the BIOS through the overlay's LOAD vector at >FFFC. The BIOS boots by setting the personality, the device map and the overlay off, all pending, then LREX: the restart applies all three before the vector fetch, and the resident boot ROM's LOAD vector runs `boot10a` with the chosen personality active. LOAD from the panel later leaves the overlay off (nothing pending changed), so it warm-boots through `boot10a` as on a 990. Only a hard reset brings the BIOS back.
- Under code 4, the 99115A, the TPCS window is not decoded (decisions 30, 74; §6.9). The overlay's top part sits at physical >1FFC00 and is reached through the window, so it is out of sight there too; the BIOS never runs under code 4. The copy of the resident boot ROM at physical >1FF000 (Claude's design) lets the BIOS read it while the overlay hides >1FFC00, for the 99115A's boot from the boot ROM.

**The BIOS** (`bios/bios.asm`, Claude's design; how it fits the boot design in `boot-sequence.md`, "Personalities and the BIOS"):
- Runs in 990/10A with mapping off, workspace and data in RAM >0100–>0FFF, the 9902 console. Prints its banner (with "Copyright 2026 Metaforest", at the user's request), the core ID, and the personality codes this build accepts (probed through the metaregister field; code 0 is left pending).
- Settings in the configuration flash: two copies, one 4 KB sector each at >3FE000 and >3FF000; each a 44-byte record (magic >B105, version 1, sequence number, boot delay, 4 boot entries, CRC-16/CCITT). The good copy with the higher sequence number wins; with none it uses defaults (delay 5 s, decision 93; entry 1 = 990/10A from the SD card). The copies are preset blocks A and B (decisions 97, 98; called slots until BIOS 0.5): a save goes to the block the user names, with the next sequence number, and is read back and compared; L loads a named block, V shows one. On the screens the boot entries are presets (decision 98).
- A key during the boot delay (counted in line-clock ticks, 120 a second) enters setup. A bare return, there or at the setup prompt, prints the banner page and the settings list again, for a terminal opened late (the user's request, 2026-12-15). Setup offers: edit entries (personality, device, optional device map for the setup register), the delay, save, load and view a preset block, defaults, boot, help; each screen explains its choices (decision 97). The page's layout and names are the user's drawing (decision 98). A boot entry whose personality the build refuses is reported and skipped.
- In the 990 personalities the only boot device is the SD card, unit 0, through `boot10a` (which boots unit 0 only). A 99115A entry (code 4) has three (decision 74): 1, a boot image from the SD card; 2, a boot image from the configuration flash at >3C0000; 3, the resident boot ROM. The BIOS loads it before the hand-over (§6.9): the SD card by one DMA read from sector 0 of the length the header gives; the flash word by word; the boot ROM from its copy at >1FF000 with LDS (a map file with bias >F7A0) to RAM >FC00. Stores at >F800 and above go through LDD with an identity map file and mapping on (map file 0 also the identity), as the TPCS window is still decoded in the BIOS's own personality.


### 11.1 Real-time clock (decision 41)

A timer dividing the core clock by `RTC_DIV`, requesting **interrupt level 5** each tick while enabled by CKON; CKOF disables it and clears the pending request. (V6's handler executes CKOF; CKON each tick to acknowledge.) The default rate on hardware is 120 Hz (`tomorrow.md` holds the HZ question); in simulation `RTC_DIV` is set much smaller.

As built (`rtl/rtclock.v`, Claude's choices where the spec was silent): the divider runs freely, and CKON doesn't restart it. A tick sets the request only while enabled. The request is cleared by taking level 5 (`irq_ack`), by CKOF and by RSET; RSET also disables the clock, as sim990's `stopclk`. A tick while a request is already waiting is lost. Reset leaves the clock disabled. The level is a parameter (`LEVEL`, 5); making it selectable at run time (decision 41: 5 or 15) is left for the control block.

### 11.2 Disk controller, TPCS >F800, or CRU >9F40 under the 99115A (interrupt 13)

A register-compatible model of the TI TILINE disk controller as used by `boot10a`, `uboot` and V6 (`v6-boot-contract.md`), eight words at >F800–>F80E; under code 4 the same eight registers are parallel CRU words at R12 = >9F40–>9F4E (decision 74, §6.9). A guide for programmers is in `docs/disk-programming.md`. As built in `rtl/disk.v` (2026-12-13). The behaviour follows sim990 3.6.0 `simdsk.c` (Claude's reading), except where §13.4 says otherwise:

| Offset | Register |
|---|---|
| +0 | W0: status (high byte: >8000 off line, >0800 end of cylinder, >0400 seek incomplete, >0020 sector out of range as sim990 uses it); attention bits 7–4 (unit 0 = >0080), attention mask bits 3–0 (unit 0 = >0008) |
| +2 | W1: command (bits 10–8), transfer inhibit >0800, head (bits 5–0) |
| +4 | W2: sector (low byte) |
| +6 | W3: cylinder (bits 10–0) |
| +8 | W4: byte count |
| +>A | W5: buffer address, bits 15–0 |
| +>C | W6: unit select (>0800 = unit 0, >0400, >0200, >0100), buffer address bits 20–16 in bits 4–0 (V6's `dskslot`); under code 4, bits 23–16 in bits 7–0 (decision 75) |
| +>E | W7: >8000 idle, >4000 complete, >2000 error, >1000 interrupt enable, >0100 abnormal completion, >0040 data error, >0001 unit error |

- **Starting a command:** a CPU write to W7 with bit 0 (MSB) clear, while no command is running. A CPU write to W1–W6 clears W0 (sim990 does this for DNOS). The CPU reads and writes the registers as plain memory at any time.
- **Commands:**

  | Command | What it does |
  |---|---|
  | store registers >0000 | up to 3 words: words per track; sectors per track << 8 \| overhead/2; heads << 11 \| cylinders |
  | read data >0200, write data >0300 | DMA, continuing over sector, head and cylinder boundaries; a short last sector is zero filled on write; transfer inhibit reads without storing |
  | read unformatted >0400 | up to 3 words: head << 11 \| cylinder; >0100 \| sector; words per sector |
  | seek >0600, restore >0700 | no motion; set the unit's attention bit in W0 |
  | write format >0100, write unformatted >0500 | complete with no effect |

  The buffer address and the byte count are rounded up to even, as sim990 does.
- **Units:** only unit 0 exists. Any other unit, or no volume, gives W0 off line, W7 idle | error | unit error.
- **Completion:** a parameter check that fails (unit, cylinder, head or sector) posts its bits and leaves W7's interrupt enable as written. A command that runs posts W7 | complete | idle with the interrupt enable cleared. Either way, if the interrupt enable was set, the completion request is raised. A block-device error adds error and data error and ends the transfer.
- **Interrupt 13** is a level (Claude's choice): the completion request, or any attention bit whose mask bit is set. The completion request clears on any CPU write to W7; V6's handler writes >80 to the high byte. The handler clears its attention mask to drop the attention request. This is how V6's `bkintr` works, and it differs from sim990's one-shot requests (§13.4).
- **Reset and RSET:** W0 = 0, W7 = >A100 (as sim990's `dskreset`).
- **Data path:** DMA over the port of §4.4, one word at a time. A block interface (`b_req`, `b_we`, `b_lba`, a ready/valid word stream each way, `b_done`, `b_err`) keeps the register model independent of the card. It moves the first 144 words of a block, left byte first. The device may answer `b_done` before all the words have moved (it gave up); the sector then ends with W7 error and data error, as a `b_err` at the end does (decision 56).
- **Geometry** comes in on inputs (`g_ok`, `g_cyls`, `g_heads`, `g_spt`, `g_ovh`) from whatever serves the block interface. In simulation that is the image model, from the sim990 image header. On the board it comes from `sdspi`, from the volume header on the card (decision 53).
- **Backing store:** an **SD card on Pmod JA** (decision 50), behind the block interface: in 4-bit SD bus mode through `sdbus` (§11.3, decision 59, the default), or in SPI mode through `sdspi` (`SD_MODE` = 0). In simulation, `tb/models/blkimg.v` serves it straight from a sim990 disk image file: block *n* is the sector at byte 16 + *n* × (288 + overhead). This is sim990's own order, so images need no conversion. The model writes to the file, so tests give it a copy. A behavioural SD-card model on the SPI pins will be used for the `sdspi` unit test.
- **SD card interface (`rtl/sdspi.v`, as built 2026-12-13, Claude's design):** serves the block interface from a card in SPI mode 0.
  - **Initialisation:** a power-up wait, then 80 clocks with CS high, CMD0, CMD8 (to tell version 2 cards from version 1), CMD55 + ACMD41 until ready (HCS set on version 2), CMD58 (CCS: block or byte addressing), and CMD16 512 on byte-addressed cards. It all runs at the slow clock (at most 400 kHz); the fast clock follows.
  - **Clock rates:** `SLOW_HALF` and `FAST_HALF` set them; at the board's 12 MHz the defaults give 400 kHz and 6 MHz.
  - **Volume header:** after start-up, at the fast clock, `sdspi` reads card block `base` and sets the `g_*` outputs from it. `g_ok` is low if the header is missing or invalid; blocks are still served.
  - **Addressing:** card block = `base` + 1 + block number. `base` is an input, so the volume can start anywhere on the card.
  - **Read (CMD17):** passes on bytes 0–287 as 144 words and drops the rest.
  - **Write (CMD24):** sends 288 bytes from the port and 224 zero bytes, checks the data response, and waits out busy.
  - **Errors:** a command error, a read error token, a token timeout, a rejected write or a busy timeout ends the request with `b_err`. If the card never answers or refuses initialisation, `failed` is set and every request ends with `b_err`.
  - **Timeouts (decision 56):** a read token is awaited for up to `TOKEN_TRIES` = 400,000 bytes (about 0.34 s at the board's 10 MHz SPI clock) and write busy for up to `BUSY_TRIES` = 1,000,000 bytes (about 0.85 s). The SD specification allows 100 ms for a read and 250 ms (SDHC) or 500 ms (SDXC) for a write.
  - **Restart after an error (decision 58; Claude's proposal, kept by the user 2026-12-14):** before it reports an error, `sdspi` resets the card and starts it again from the 80 clocks and CMD0, at the slow clock, without reading the volume header again. A card that answered late, or not at all, may still owe the host the rest of a read, and would answer the next command with it; CMD0 clears that. If the restart fails, `failed` is set as above.
  - **CRC7** is sent on every command. Data CRCs are not checked (CRC is off in SPI mode).
- **Sectors on the SD card (decision 52):** one 288-byte 990 sector per 512-byte SD block, in bytes 0–287; bytes 288–511 are unused (written as zero). Sector numbers are flat: block = (cylinder × heads + head) × sectors per track + sector. For the DS50 image (815 cylinders, 5 heads, 38 sectors) that is 154,850 blocks, about 76 MB. The host tool `tools/sdimg.py` copies a sim990 disk image onto a raw SD card in this layout, and back (§17.11).
- **Volume header (decision 53: the geometry is stored with the image on the card).** Layout (Claude's proposal): the volume's first block, card block `base`, holds:

  | Bytes | Contents |
  |---|---|
  | 0–7 | the marker `TI990DSK` in ASCII |
  | 8–23 | sim990's image header, four 4-byte fields, MSB first: cylinders; heads; overhead << 8 \| sectors per track; sector length |
  | 24–511 | zero |

  Sector *n* of the volume is at card block `base` + 1 + *n*. The header is valid if the marker matches, the sector length is 288 (or 512, a block volume, below), and cylinders < 2048, heads < 32 and sectors per track < 256, none of them 0. `base` defaults to 0 (the board sets it).

- **Legacy volumes and block volumes (decision 80).** A volume whose header gives sector length 288 is a **legacy volume**: the TI model above, unchanged, as the 990 software requires (V6, `boot10a`, DX10: 288-byte sectors by cylinder, head and sector, geometry from store registers, the range-check status bits; sim990's image format). Sector length 512 makes a **block volume**, meant for the 99115A (code 4), whose software has no TI disk heritage:
  - W2:W3 is a 32-bit block number (W2 the high word); W1's head field is ignored.
  - Every block moves whole: 256 words, all 512 bytes of the card block. A transfer longer than a block goes on to the next block number; a short last block is zero filled on write.
  - No cylinder, head or sector checks: W0 gets no end-of-cylinder, seek-incomplete or sector-out-of-range bits. A block past the card's end fails in the card layer: W7 error and data error. The header's geometry only gives the volume's size (to the image model and the tools).
  - Seek and restore set the attention bit. Store registers and read unformatted report 512-byte sectors (words per sector 256).
  - The mode is the volume's, read from the header at start-up (`g_blk` from `sdbus`, `sdspi` or the image model); it does not depend on the personality (Claude's choice, decision 80: the BIOS, running as a 10A, reads a 99115A boot image the same way the booted system reads its disk).
  - Tests: `sw/rtl/t_99blk.asm` (image model, `mkdisk.py BLK`); `tb_sdbus` and `tb_sdspi` run card 1 as a block volume.

### 11.3 SD bus mode controller (`rtl/sdbus.v`; decision 59, the design is Claude's)

`sdbus` serves the same block port as `sdspi`, with the same volume header, addressing (card block `base` + 1 + block number), 288 bytes per block and status outputs, plus `wide` (the 4-bit bus is in use). `tms99k_top` picks it with `SD_MODE` = 1 (the default) and brings out its pins as `sd_clk`, `sd_cmd_o/oe/i` and `sd_dat_o/oe/i[3:0]`; with `SD_MODE` = 0 the same pins carry SPI (CMD = MOSI, DAT0 = MISO, DAT3 = CS).

- **Pins:** CMD and DAT0–DAT3 are open lines with pull-ups (the board's XDC; the card also pulls DAT3 up until ACMD42, which `sdbus` does not send). `sdbus` drives a line only while it sends. On the PmodMicroSD (the user's adapter): JA1 DAT3, JA2 CMD, JA3 DAT0, JA4 CLK, JA7 DAT1, JA8 DAT2.
- **Card clock:** free-running, `SLOW_HALF` system clocks per half period during start-up (at most 400 kHz) and `FAST_HALF` after CMD3 (the board: ceil(`CORE_MHZ` / 50), 25 MHz at 100 MHz, the default-speed limit). `FAST_HALF` must be at least 2.
- **Pin timing:** outputs change on the card clock's falling edge, half a card clock before the card samples them on the rising edge. Inputs are registered every system clock; the value used is the one registered one system clock after the rising edge. In default speed the card changes its outputs up to 14 ns after its falling edge, so at 25 MHz the input is taken 16 ns after the latest change plus pad delays, with 10 ns to spare before the next change. That margin is why the pins need no I/O-block registers; Vivado cannot put them there anyway, because the same registers feed the controller's logic.
- **Start-up:** the power-up wait, 80 clocks, CMD0, CMD8 (no response: a version 1 card), CMD55 + ACMD41 until ready (HCS on version 2; OCR bit 30 gives block addressing), CMD2 (CID, 136-bit response), CMD3 (relative card address); then at the fast clock CMD7 (select; R1b, busy on DAT0), with the 4-bit bus CMD55 + ACMD6 (bus width 4), CMD16 512 on byte-addressed cards, and the volume header.
- **4-bit fallback:** if the volume header read fails on the 4-bit bus, `sdbus` starts the card again and stays on the 1-bit bus (`wide` low). So a card or adapter with DAT1 or DAT2 not working still runs, at a quarter of the data rate.
- **Commands and responses:** CRC7 is sent on every command and checked on every response that has one (not on R2's CID or R3's OCR, which carry none of their own). The response's command index is checked; card status error bits (mask >FDF90008) end the request with an error.
- **Read (CMD17):** data may start before the response has ended. Each DAT line's CRC16 is checked; the 144 words go to a buffer and are passed on only after the CRCs check. Read data is awaited for `NAC_SLOTS` card clocks (160 ms at 25 MHz; SD: 100 ms).
- **Write (CMD24):** the 144 words from the port are collected in the buffer first, then sent with 224 zero bytes and the CRC16 of each line; the card's CRC status must be "accepted", then busy on DAT0 is waited out for up to `BUSY_SLOTS` card clocks (1 s; SD: 250 ms SDHC, 500 ms SDXC).
- **Errors:** no response, a response CRC or index error, a status error, no read data, a data CRC error, a rejected write or a busy timeout: the card is started again from CMD0 (decision 58) and the request ends with `b_err`. If the card does not start again, `failed` is set.
- **Speed:** a 512-byte block moves in 1024 card clocks on the 4-bit bus (41 µs at 25 MHz), against 4096 SPI clocks at 10 MHz (410 µs) for `sdspi`.
- **Tests:** `tb/unit/tb_sdbus.v` on `tb/models/sdcard4.v`, a behavioural bus-mode card (version 1, version 2 byte- and block-addressed, a card with DAT1–DAT2 open, no card), with faults planted in the card for each error path; §17.18.

## 12. Simulation environment (Icarus Verilog)

### 12.1 Files and build

```
rtl/           core and system RTL (§3), one module per file
tb/tb_top.v    testbench top: clock, reset, SRAM model, console, disk image
tb/models/     behavioural 512K × 8 async SRAM (sram8.v), console bridge, disk image, SD card (SPI)
sw/            test ROM sources (asm990), boot10a.hex, disk image path
sim/Makefile   iverilog -g2005 -Wall -o sim.vvp -f files.f; vvp sim.vvp +plusargs
```

`iverilog -g2005 -Wall -I rtl -o sim.vvp $(cat files.f)`; run with `vvp sim.vvp +rom=... +disk=... +script=... +trace=trace.txt +maxcycles=N`.

### 12.2 Testbench responsibilities

- **Clock and reset:** 100 MHz notional core clock (`always #5 clk = ~clk`), `rst` held for 20 clocks.
- **SRAM model:** behavioural async 512K × 8 on the wrapper's pins (§9), checking the control-signal timing (address stable while `RamWEn` is low, no driving the data bus while `RamOEn` is low). Initial contents zero (or `$readmemh` for tests that load code into RAM).
- **Boot ROM:** `$readmemh` from `+rom=` (default `boot10a.hex`); for M1 tests, a test ROM in the same 1 KB overlay entered at >FC00, or a larger test image loaded into SRAM with a stub ROM that branches to it.
- **Console bridge:** transmitted bytes are written with `$write("%c", b)` and logged to a file; receive bytes come from a script file (`+script=`) fed one character at a time when the 9902 is ready, with a configurable delay, as `v6smoke.py` does. Expected-output matching (for M4) is done by a post-processing script on the console log.
- **Disk image:** `+disk=` names a sim990 disk image that `tb/models/blkimg.v` reads and writes in place, one sector at a time, behind the controller's block interface (§11.2). Tests pass a copy.
- **Termination:** `$finish` on IDLE with the fault light set, on a trace mismatch (when run in compare mode), or after `+maxcycles`.
- **Waveforms:** `$dumpfile`/`$dumpvars` only with `+vcd`, limited to a window (`+vcdstart`, `+vcdlen`), since full V6 runs are long.
- **Speed:** V6 boot is millions of instructions. Expect minutes to tens of minutes in Icarus; `RTC_DIV` and `UART_DIV` small; no per-cycle `$display` except in trace mode.

### 12.3 Trace format (for M1/M2 differential tests)

One line per completed instruction, written by the testbench from core debug outputs (`dbg_retire`, `dbg_pc`, `dbg_opcode`, `dbg_wp`, `dbg_st`, plus a memory-write log):

```
<n> PC=>XXXX OP=>XXXX WP=>XXXX ST=>XXXX [W >PPPPPP=>XXXX ...] [CRU >AAAA/N W|R =>XXXX] [INT n]
```

Memory writes are listed with physical addresses. sim990 needs a matching trace output (a small patch to its instruction loop, or its existing debug trace converted by a script) **[Open: choose]**. A comparison script reports the first divergence.

## 13. Verification plan

### 13.1 Test ROMs (M1)

Written in asm990 syntax, assembled with asm990/lnk990 and converted with `boot10a/obj2rom.py`. One ROM per family: Format I word and byte (all addressing modes, byte merging, parity), Format III/IX (COC, CZC, XOR, MPY, DIV with overflow), shifts (all counts including 0 → R0), Format VI single-operand, jumps (all conditions), immediates, STWP/STST/LST/LWP, BLWP/RTWP/X/XOP, BIND/MPYS/DIVS, CRU single and multi-bit against the internal devices, LMF/LDS/LDD with mapping on, interrupts and IDLE (clock), undefined opcodes. Each ends with IDLE and a pass/fail code on the panel lights.

### 13.2 Unit tests

Self-checking module testbenches for `alu`, `muldiv`, `mapper` (translation and limits, including the Asm Ref example), `tms9902` (register load order), `disk` (commands against a small image), and the external bus interface (cycle shapes against `external-bus.md` §4, with wait states).

### 13.3 Comparison against sim990

Run each test ROM in sim990 3.6.0 (`-m 10A`, config as in `sim990-tests/priv.cfg`) and in the RTL; compare traces (§12.3).

### 13.4 Known, accepted differences from sim990

| Area | RTL 1 (spec) | sim990 3.6.0 | Handling |
|---|---|---|---|
| Privileged non-CRU instruction in user mode | operand fetches complete; saved PC = next instruction (decision 11) | stops after the opcode word; saved PC = word after opcode | filter in compare; privtest expectations updated |
| User-mode RTWP | clears ST6 (conflict 5) | keeps ST6 | filter ST6 after user-mode RTWP |
| LDCR/STCR with count 1 | byte operand (Asm Ref) | word operand, for register operands too (STCR R4,1 from >1FC0 gives >0002 and L> A>) | avoided in M1 tests |
| Read of missing memory with mask < 2 | TILINE timeout, instruction abandoned (§9) | reads the word at the *logical* address (`simops.c`: `ma = pa`) | `t_tilto` reads missing memory only with mask 15 |
| Illegal opcode with mask < 2 | level-2 trap regardless of the mask (§6.3) | trap only if mask ≥ 2 | M1 tests run illegal opcodes with mask 15 |
| DIVS of >8000 0000 by −1 | OV, nothing written | sim990 crashes (SIGFPE in its C division) | left out of M1 tests; covered by `tb_muldiv` |
| STCR to privileged CRU in user mode | destination unchanged (default, §7.2) | stores 0 | filter |
| Error interrupt request | level: any error bit 4–15 set requests level 2 while it stays set (§6.4) | requested once, when the error is recorded and only if mask ≥ 2; an error recorded at a lower mask never traps | `t_meta` (RTL only) checks the level behaviour; differential tests don't raise the mask with error bits set |
| Arithmetic fault at mask < 2 | error bit 4 set (§6.4) | not recorded | differential tests set bit 4 with SBO instead |
| Read that hits a mapping error | instruction abandoned, ST unchanged | write dropped but ST set from >FFFF | differential tests fault on a write |
| LDCR shorter than 16 at >1FC0 | only the written bits change | also clears the error bits outside the field | `t_meta` (RTL only) |
| CRU decode | per bit address; a field may span devices (§4.2) | by the R12 base address of the instruction | `t_meta` (RTL only) |
| Real-time clock | ticks every `RTC_DIV` core clocks | 120 Hz of host wall-clock time | clock tests are RTL only (`sw/rtl/t_rtc.asm`) |
| STCR where no device answers | 0 | >FFFF (TB reads 0) | avoided |
| RSET | clears mask and error bits 4–15; mapper kept | also turns mapping off when ST8 = 0, and writes >FFFF, >F800, >0800 to >0080–>0084 | differential tests RSET with mapping off and don't dump >0080 |
| Disk command timing | takes time; the program polls W7 or waits for interrupt 13 | finishes inside the write to W7; the interrupt follows a fixed number of instructions later | disk tests compare memory and the disk image, not the trace (`* NOTRACE`) |
| Disk interrupt | a level: the completion request until a CPU write to W7; attention bit and mask bit both set (§11.2) | one-shot requests; any write to W0 with a mask bit set requests an interrupt, even with no attention bit up | `t_disk` sets the mask only with the attention bit up |
| Disk W7 before the first command | >A100 (reset value, as sim990's `dskreset`) | >C000 after `a d0` | `t_disk` doesn't log it |
| Byte write to W7's low byte | a word write to W7 (the core merges bytes); no start while W7 bit 0 stays set | also clears W0 (only a write to byte 14 counts as a start) | not used by boot10a, uboot or V6 |
| Instruction timing, bus cycles | not cycle-exact | — | traces compare per instruction, not per cycle |
| /12 SM carry (§6.7) | C = no borrow out of the whole field (Asm Ref) | sets C when the destination's first byte is >00 or >80 and a borrow comes in from below | `t_x12dif` (RTL only) |
| /12 NRM carry | C = the result's sign bit (Asm Ref 3-159) | C only if a 1 was shifted out, so a negative field that needs no shift leaves C clear | `t_x12dif` |
| /12 EP status | L>, A>, EQ from the result, and OV (sim990; the Asm Ref says "none" but describes OV) | same | matches; Claude's choice to follow sim990 |
| /12 XF status | compares the stored, zero-filled result (Asm Ref 3-226 example: A> set) | compares the field as a signed value | `t_x12dif` |
| /12 IOF across two words | reverses the field | reverses the wrong bits (a mask constant one digit short) | `t_x12dif` |
| /12 word-pair field operands, mode 3 | register += 2 (Asm Ref) | += 4 for INSF's destination and IOF | `t_x12dif` |
| /12 symbolic word-pair source (XF, XV) | the address word is skipped | executes the address word as the next instruction | `t_x12dif` |
| /12 BDC, DBC over 8 bytes | 128-bit conversion | two 64-bit halves converted apart (wrong past 8 bytes, BDC past 10^15) | `t_12bdc` keeps BDC to 6 bytes, DBC to 16 characters; `t_x12dif` checks 16 bytes |
| /12 DBC sign | a minus anywhere makes the result negative (Asm Ref 3-81) | the last sign character wins | `t_x12dif` |
| /12 DBC status | L>, A>, EQ of the result | A> from the result's last byte | `t_12bdc` picks values where they agree; `t_x12dif` |
| /12 decode | format VII opcodes only at their exact codes | decoded by bits 8–11 only | `t_x12dec` (RTL only) |
| /12 LCS, EMD | illegal opcode (no writable control store; decision 66, Claude's proposal) | LCS loads its WCS; EMD runs a fake diagnostic | `t_x12dec` |
| /12 string interrupts | strings of 16 bytes or more stop between bytes, CK holds the place, the instruction runs again (Asm Ref) | never interrupted | `t_x12str` (RTL only) |
| /12 checkpoint use | every string instruction starts from CK + 1 | MVSR, MVSK, POPS, PSHS, TS, CRC ignore CK | sim990 tests set CK −1 first |
| /12 CS run again to the end | EQ, CK −1 (Asm Ref 3-79 loop) | EQ reset | `t_x12str` |
| /12 MOVS status with CK set | the status found for the skipped bytes is kept | recomputed from the bytes moved | `t_x12str` |
| /12 TS status | from the whole result (L> A> if any later byte is not zero) | from the first byte | `t_x12str` |
| /12 CRC end | CK −1 | CK unchanged | sim990 tests set CK −1 first |
| /12 tagged MVSR | the tag moves once, to the destination's first byte | the source tag is moved as data too | `t_x12str`; `t_12str` uses an R0 length |
| /12 tagged SEQB, SNEB | CK counts the tag as byte 0 | counts from the first data byte | `t_x12str` |
| /12 tag 0 | 256 everywhere | not handled as 256 in every instruction | avoided |
| /12 stack overflow | checked before anything moves or is incremented | MVSK increments its source first | `t_x12str` |
| /12 empty list (SLSL, SLSP) | pair unchanged, EQ reset, nothing tested (Asm Ref) | tests the terminal node's compare word | `t_x12lst` (RTL only) |
| /12 list search, reserved condition 10–15 | illegal opcode (Asm Ref table 3-6) | never true: searches to the end | `t_x12lst` |
| /12 SLSP with ST8 = 1 | physical addresses always | logical addresses through the map file in ST8 | avoided |
| /12 list search interrupts | between nodes, the pair as checkpoint (Asm Ref) | never interrupted | `t_x12lst` |
| /12 CRI CDI CRE CDE carry (§6.8) | C set always (Asm Ref 3-75: "Status bit 3 is set to one") | C only with OV, when the value is out of range | `t_x12flt` (RTL only); `t_12fcv` masks C |
| /12 CIR CID CER CED carry and overflow | C and OV reset (Asm Ref) | left as they were | `t_x12flt`; `t_12fcv` masks C and OV and compares memory only (`* NOTRACE`) |

## 14. Milestones and order of work

1. `alu`, `muldiv`, `mapper` with unit tests.
2. `core` with memory port to a simple testbench memory (no `memsys` yet); M1 Format I–IX tests.
3. `sram16` (with the SRAM model and a unit test), `memsys`, boot ROM overlay; the M1 tests re-run through them (decision 50).
4. `crusys`, error register, map control, control block, panel; CRU and privilege tests; M2.
5. `intctl`, `rtclock`, IDLE; interrupt tests.
6. `tms9902` and the console bridge (USB-UART on the board); `disk` with the image loader in simulation and `sdspi` for the card; the host tool that writes a disk image onto a raw SD card (decision 52); M3 (boot10a → uboot).
8. Board wrapper for the Cmod A7: clock, pins, and a first run on hardware.
7. M4: V6 boot and smoke test.

After RTL 1 (decision 64; the steps are numbered on from RTL 1's):

9. **Personality mechanism** (decision 63): the metaregister field with active and pending copies, the setup register at >7FA0, the restart that applies them, the CPU ID that follows the active code, interrupt levels routed by the active map, and the TTY/EIA console interface at CRU >0000 beside the 9902, one of them on the console UART. Tested in the testbench with an RTL-only test program. Register detail in §10.4 and §10.6; design notes in `compatibility-modes.md`, "Personality field".
10. **First BIOS:** an SPI flash controller in the control block (STARTUPE2 in the board wrapper; done, §10.7, §17.21), the BIOS overlay and boot control, and a BIOS in the overlay with a setup menu, boot entries that name a personality, and settings saved to the flash; it hands over to the resident `boot10a` for the disk boot (done, §10.8, §17.22; `boot-sequence.md`, "Personalities and the BIOS"). Still to come in this step: the board run that writes the flash.
11. **990/12 instructions** (decision 35 groups): the system features first (illegal opcode instead of MID, LIM, EMD/EINT/DINT, STPC, map protect bits, breakpoint register), then the integer extended instructions, then floating point; each tested against sim990 `-m 12`. First system test: V6's /12 build.
12. **99115A personality** (decision 69, §6.9): the 99105A and 99110A sets on the /12 logic, MID as an illegal-opcode trap, the 99000 LDS/LDD, CR and MM; tested with RTL-only programs written from the data manual (sim990 has no 99000 model).

## 15. Out of scope for RTL 1 (interfaces must not preclude them)

The external bus of `external-bus.md` (decision 50: not on the RTL 1 platform); 99000 personalities (the 990/12 set, floating point included, and the 990/10 set have been brought in: §14 step 11, §17.23–§17.26); Macrostore, MID RAM and its load port (decision 34); the 990/12-style write-back workspace cache (RTL 1 has the write-through one of §9.1); prefetch; HOLD/HOLDA and snooping (decisions 39, 45, 46 beyond keeping the ABS pair adjacent); external CRU cycles; sidecar SRAM (decision 49); debug empty-cycle flag; debug unit and breakpoint register; BIOS stages 0/1 and SPI flash (decision 42; RTL 1 uses `boot10a`); USB beyond the Cmod A7's USB-UART; the 10A map chip registers at parallel CRU >9F80; mapper options (decisions 36–37); the TPCS window in 99000 personalities; watchdog; block-move DMA; 9902 modem control beyond the 10A latch.

## 16. Open items collected

| § | Item | RTL 1 default |
|---|---|---|
| 6.4 | Mapping error gated by mask? | gated like other level-2 sources |
| 6.6 | CRU bit offsets for IDLE, RSET, CKON, CKOF | take from 99105A table before coding |
| 7.1 | LMF in user mode: reads the six words first? | no |
| 7.2 | `CRUIN990` polarity and 10A TB rule; STCR destination when suppressed | 0 = sim990 behaviour; destination unchanged |
| 8.3 | TPCS window decode rule under map 0 | forced bits (mapping off or map 0, LA ≥ >F800 → >1F0000 + LA), per sim990; HW Ref not yet checked |
| 8.4 | Map enable bit 3 vs bit 4 | bit 3 (sim990, V6, 10A table) |
| 8.4, 8.5 | Fault PC for mapping errors and prefixed instructions | next instruction |
| 10.4 | Core ID version field; reserved metaregister bits stored or forced 0 | >3C1C, version bits placeholder; stored |
| 10.5 | 10A latch gating of interrupt 8 | gates |
| 11.2 | Disk geometry; extended buffer address bits | settled 2026-12-13: geometry on controller inputs, from the image header in simulation; W6 bits 4–0 are buffer address bits 20–16 (`simdsk.c`, V6 `dskslot`) |
| 11.2 | Disk geometry onto 512-byte SD blocks | settled by decision 52: one sector per block, flat numbering |
| 11.2 | Where the SD card records the geometry; start block | settled 2026-12-13 by decision 53: on the card with the image, in a header block at `base` (layout Claude's proposal, §11.2); `base` 0 unless the board sets it |
| 9 | Physical addresses outside SRAM and TPCS | settled 2026-12-13: TILINE timeout, instruction abandoned (§9) |
| 9 | SRAM timing (`SRAM_WAIT`) | from the SRAM data sheet once the part is confirmed |
| 12.3 | sim990 trace output | script: sim990's own register trace (`tr`), converted by `sim/core_diff.py` (2026-12-13) |
| 6.5 | RSET side effects beyond the mask | settled 2026-12-13 (Claude's choice): clears error bits 4–15 as sim990; does not turn mapping off (§6.6 keeps the mapper; sim990 does with ST8 = 0, §13.4) |
| 10.4 | Core ID numbering and signature | settled 2026-12-13 by decision 51: the 990/10A error-register numbering; value >3C1C (signature >000C) |

## 17. Implementation status

### 17.1 Step 1 of §14: `alu`, `muldiv`, `mapper` (2026-12-13)

| File | What |
|---|---|
| `rtl/alu.v`, `rtl/alu_ops.vh` | ALU, shifter and ST0–ST5 flag logic; outputs the result, the flags and a mask of the flags the operation writes |
| `rtl/jcond.v` | Format II jump conditions (split out of the ALU) |
| `rtl/muldiv.v`, `rtl/muldiv_ops.vh` | MPY/MPYS in 1 cycle (17 × 17 signed `*`), DIV/DIVS restoring, 1 bit per cycle (18 cycles, or 1 when the overflow is found up front) |
| `rtl/mapper.v` | 990 segment mapper: three map files, map enable, staging buffer for loads, readback |
| `tb/unit/tb_alu.v`, `tb_muldiv.v`, `tb_mapper.v` | Self-checking unit tests: hand-computed directed cases plus random vectors against reference models written from sim990 3.6.0's C code |
| `sim/Makefile` | `make unit`, `make lint`, `make check` (from `sim/`) |

All three unit tests pass, and every module lints clean with `verilator --lint-only -Wall` and `iverilog -g2005 -Wall`. The testbenches were checked by planting seven faults in copies of the RTL, one at a time; each was detected.

Behaviour fixed in this step, from sim990 3.6.0 where the spec left it open (Claude's reading; the Asm Ref has not been rechecked for these):

- **Byte operations:** the ALU takes byte operands in the left byte (bits 0–7) and returns the byte result there; the core does the read-modify-write merge (§4.1).
- **ABS:** L>, A>, EQ from the original operand, C cleared, OV set for >8000.
- **NEG:** C set when the result is 0; OV for >8000.
- **SLA:** OV set if the MSB changes at any step; count 16 shifts in a 0 last, which also counts as a change.
- **SRC:** C is the last bit rotated, i.e. the result's MSB.
- **DIVS:** OV if the divisor is 0 or the truncated quotient is outside −32768..32767 (so −32768 is allowed); remainder has the dividend's sign; on overflow nothing is written and ST0–ST2 are unchanged (§6.5). C never changes.
- **Map file loads are atomic** (Claude's design choice): LMF, LDS and LDD write six words into a staging buffer and commit them in one cycle, so all six reads go through the map as it was before the instruction, and a read that faults leaves the map file unchanged. sim990's LMF instead translates the first address once and reads the six words from consecutive physical addresses; the two differ only if the six words cross a segment boundary.
- **Limit registers** keep bits 0–10 only (read back with bits 11–15 = 0), as sim990 does for the 10A.
- **Not modelled:** the 990/10 mapper latch registers (sim990 STCR >1FA0, selections 6 and 7). V6 doesn't read the map registers back at all.

### 17.2 Step 2 of §14: the core with a simple test memory (2026-12-13)

| File | What |
|---|---|
| `rtl/core.v`, `rtl/core_kinds.vh` | The core: every instruction in §6.1, addressing modes, byte read-modify-write, interrupts and traps, privilege checks, LMF/LDS/LDD, CRU transactions, external instructions |
| `tb/tb_core.v` | Testbench: core, mapper, a flat 2 MB memory on the mapper's physical address (optional random 0–3 wait states), a small CRU model (error register >1FC0, map enable >1FA0, panel >1FE0, metaregister >7FE0), per-instruction trace |
| `sim/core_diff.py` | Runs a test ROM on sim990 (register trace) and on the RTL, and compares PC, WP, ST, opcode and R0–R15 before every instruction, then a memory region |
| `sw/core/t_*.asm` | Eleven test ROMs: smoke, Format I (all modes, byte merges), Format III/IX with MPY/DIV/MPYS/DIVS, shifts (all counts), jumps (all 64 flag combinations), Format VI, immediates and ST/WP loads, BLWP/RTWP/XOP/X, CRU, mapping (LMF, LDS, LDD, chained LDS→LDD), level-2 traps |

`make core` (and `make core-waits`, with random wait states) in `sim/`: all eleven match sim990 instruction for instruction, about 9,400 instructions in all, and their memory regions match. Lint is clean.

The core runs about 15–20 clocks per instruction: every memory access, including each register, is a separate request with a set-up cycle. Speed is not a goal of RTL 1.

Behaviour taken from sim990 3.6.0 where the spec was silent (Claude's choices, to confirm against the Asm Ref when convenient):

- **Interrupt and trap entry** clears ST6, ST7, ST8, ST10 and ST11 and keeps ST9 (the spec said ST7–ST11). XOP sets ST6 and clears ST7 and ST8 only. Vectors are read through map file 0.
- **Interrupts are deferred** for one instruction after BLWP, XOP, LDS, LDD, ABS, and after any trap (the handler's first instruction runs first).
- **Arithmetic fault** is raised only by the add and subtract operations (A, AB, S, SB, INC, INCT, DEC, DECT, AI) with ST10 set, as in sim990; NEG, ABS and SLA set OV without it.
- **Autoincrement** is written back before the operand is read.
- **MOV (word), CLR and SETO do not read their destination**; MOVB does, since the byte merge needs it.
- **B, BL and BIND** clear bit 0 of the target address.
- **Format VIII** ignores opcode bit 11 (TI numbering): >0210 is LI, as in sim990.
- **Illegal opcodes** (§6.3): a one-shot level-2 trap regardless of the mask, plus the ILLOP flag, whose level-2 request is then gated by the mask like the others. A purely level-sensitive ungated request would re-enter the handler before it could clear the flag.
- **Error timing:** the core waits one cycle after an instruction that raised PRIVOP or AF, so the error register's level-2 request is seen at the very next boundary (as in sim990). The error register must raise `err_irq` within one cycle of the pulse.
- **Mapping errors** abandon the instruction at the faulting access; no later writes happen.

Not yet exercised against sim990 (need devices or are known differences): NMI and LREX, maskable interrupts and IDLE wake-up (no interrupt sources until `intctl`), mapping errors, privileged instructions with operand words in user mode, illegal opcodes with mask < 2, XOP with ST11 set, X of an instruction after LDS.

### 17.3 Step 3 of §14: `sram16`, `memsys`, boot ROM (2026-12-13)

| File | What |
|---|---|
| `rtl/sram16.v` | 16-bit word wrapper over the 512K × 8 SRAM (decision 50): two byte cycles per word, left byte at the even address, byte enables, `WAIT` clocks per byte cycle. Writes: one cycle with OE high before the data bus is driven, WE low for `WAIT` clocks, one hold cycle |
| `rtl/memsys.v` | Physical address decode (§9): SRAM, TPCS device window (`d_*` port), boot ROM (512 words, block RAM, `BOOTROM_FILE`), TILINE timeout elsewhere |
| `tb/models/sram8.v` | Behavioural 512K × 8 async SRAM: read data unknown until `T_AA` after the last change, write on the rising edge of WE; checks write pulse width, address stable during a write, data stable at the end of a write, bus contention |
| `tb/unit/tb_sram16.v` | Two wrappers (`WAIT` 1 and 3) on their own models: byte order, top of memory, 40,000 random reads and writes with random byte enables and gaps; no timing violations allowed |
| `sw/core/t_tilto.asm` | TILINE timeout: V6's `clearimg` pattern at mask 0, and a trapped read at mask 15 |

The core testbench now runs every access through the mapper, memsys, `sram16` and the SRAM model. `make core` uses `SRAM_WAIT` = 1 at 100 MHz (10 ns per byte cycle against the model's 8 ns), `make core-waits` uses 3. sim990 runs with `-s 512K`, so both sides have the same memory. All twelve tests match at both settings, with no SRAM timing violations. The unit test catches a slow SRAM, a short write pulse, bus contention and swapped byte lanes (each planted on purpose and caught).

Not yet: the board's real SRAM timing (needs the data sheet, §16); the TPCS window has no device behind it until the disk controller (step 6).

### 17.4 Step 4 of §14: `crusys`, CRU and privilege tests, M2 (2026-12-13)

| File | What |
|---|---|
| `rtl/crusys.v` | CRU dispatch and the internal devices: error register >1FC0, map control >1FA0, panel >1FE0, core ID >7FC0, metaregister >7FE0, external-instruction decode (>1EC4–>1ECE) with `xi_*` pulses. Reads sample the whole field in one cycle; writes go one bit per cycle in ascending order and also appear on `wb_*` for devices outside crusys, which return read fields on `x_rdata` |
| `sim/privtest_rtl.py` | M2: runs `sim990-tests/privtest.asm` on the RTL and checks T1–T6 against decisions 11 and 15 (`make m2`) |
| `sim/rtl_expect.py` | RTL-only tests with `* EXPECT >addr value` lines (`make rtl-tests`, both SRAM speeds) |
| `sw/core/t_crusys.asm` | Error register, map control and RSET against sim990 |
| `sw/rtl/t_meta.asm` | Core ID, metaregister, a field across two devices, a short LDCR, an AF recorded at mask 0 then trapped, CRUIN990 = 1 in user mode |

Results: **M2 passes** (T1–T6 as the spec requires). All 13 differential tests match sim990 at both SRAM speeds; `t_meta` passes; lint and the unit tests are clean. `t_meta` catches a wrong core ID and a wrong map-control read (planted on purpose).

Still to come: `intctl`, `rtclock` (CKON/CKOF via `xi_ckon`/`xi_ckof`) and the TMS9902 attach to `wb_*`, `x_rdata` and `xi_rset` (steps 5 and 6). LREX's NMI is in the core; `xi_lrex` is for a platform device.

### 17.5 Step 5 of §14: `intctl`, `rtclock`, interrupt tests (2026-12-13)

| File | What |
|---|---|
| `rtl/intctl.v` | 15 level-sensitive requests → `irq_lvl`/`irq_pend` (lowest-numbered level first), NMI edge latch (§4.3) |
| `rtl/rtclock.v` | Real-time clock on level 5: free-running divider, CKON/CKOF/RSET, cleared when taken (§11.1) |
| `tb/tb_core.v` | intctl, rtclock (`RTC_DIV` parameter, 2000); a test device (simulation only) at CRU >0C00, where SBO/SBZ of bit *n* holds or drops a request on level *n*; `+nmi_at=N` pulses the NMI pin |
| `sim/rtl_expect.py` | `* PLUSARGS` lines pass testbench plusargs |
| `sw/rtl/t_rtc.asm` | Ticks wake IDLE (saved PC = after IDLE, as sim990); a tick waits below mask 5 and is taken when the mask is raised; CKOF and RSET clear it; taking it clears it |
| `sw/rtl/t_int.asm` | Mask, priority, nesting (a level-9 handler preempted by level 3), a level equal to the mask is taken |
| `sw/rtl/t_nmi.asm` | LREX raises NMI; the NMI pin wakes IDLE at mask 1; saved PC/ST; mask 0 after |

These are RTL-only tests: sim990's clock runs on host time and it has no test device. All pass at both SRAM speeds. Three planted faults were each caught: priority reversed, the clock not cleared when taken, and CKOF not clearing a waiting tick. The 13 differential tests still match sim990; M2 still passes; lint and the unit tests are clean.

Still to come: interrupt 8 (TMS9902) and 13 (disk) in step 6.

### 17.6 Step 6 of §14, first part: `tms9902` and the console bridge (2026-12-13)

| File | What |
|---|---|
| `rtl/tms9902.v` | TMS9902 at CRU >1700 with the 10A latch at >1740, level 8 (§10.5 as built) |
| `rtl/con_uart.v` | Console bridge: 8N1 UART for the USB-UART pins, fixed rate |
| `tb/unit/tb_con_uart.v` | Loopback of 2,000 random bytes with random gaps; a bad stop bit is dropped and the next character still arrives |
| `tb/tb_core.v` | tms9902 on level 8 with a byte-level stand-in for the bridge: `+conout=` writes transmitted characters, `+conin=` feeds received ones when the receive buffer is free (`+conin_at=`, `+txclks=`, `+rxgap=`) |
| `sim/rtl_expect.py` | `* CONIN` and `* CONOUT` lines |
| `sw/rtl/t_tty.asm` | V6's set-up (reset, control >83, rate >002B, RTS, latch), status after set-up, polled output (kputc's pattern), interrupt-driven input and output |

Results: `t_tty` passes at both SRAM speeds; `tb_con_uart` passes. It catches three planted faults: RIENB not clearing RBRL, the wrong last bit of a character, and rate loads going to the transmit buffer. The test needed a character with bit 7 set to catch the second. Everything earlier still passes (13 differential tests, M2, the other RTL-only tests, lint, unit tests).

Not compared with sim990: its 9902 transmits instantly and reads host input; the console is checked end to end when V6 runs (M4).

Still to come in step 6: the disk controller, the image loader and `sdspi`; then M3.

### 17.7 Step 6 of §14, second part: the disk controller and M3 (2026-12-13)

| File | What |
|---|---|
| `rtl/disk.v` | TILINE disk controller at TPCS >F800, level 13 (§11.2 as built): register file, the eight commands, DMA master, block interface, geometry on inputs |
| `rtl/memsys.v` | Second (DMA) master `x_*` with arbitration and the `m_lock` exception; `d_nodev` for TPCS addresses no device decodes (§4.4) |
| `tb/models/blkimg.v` | Block device for simulation: serves the block interface straight from a sim990 disk image file (reads and writes in place), with the geometry from its header |
| `tb/tb_core.v` | disk and blkimg on level 13; `+disk=` |
| `sim/mkdisk.py` | Makes a patterned sim990 image (word *i* of block *n* = (*n* & >FF) << 8 \| *i*) for the 288-byte-sector models |
| `sim/core_diff.py` | `* DISK model` (a patterned image on each side, attached in sim990 as `a d0 >F800 13`; the two images must match afterwards) and `* NOTRACE` (compare memory and disk only) |
| `sw/core/t_disk.asm` | Store registers, read unformatted, a read across a head and cylinder boundary, a write across a head boundary with zero fill, odd address and count, transfer inhibit, extended address bits, the four parameter errors, seek with interrupt, attention mask, an error with interrupt enable, restore, W0 cleared by a register write, RSET |
| `sim/m3_rtl.py` | M3 (`make m3`): boot10a on the RTL with a copy of the V6 image |

Results:
- **M3 passes:** boot10a hands over to uboot at >00A8 with WP >0080, R0 >ABC0, R1 >F800, R2 >0800 and R15 >00A8. uboot then loads the Unix loader and enters it at >8000, 807 instructions from reset.
- `t_disk` matches sim990 on memory and on the disk image at both SRAM speeds.
- Eight planted faults in the controller were each caught: no head step, interrupt enable not cleared, W0 not cleared by a register write, transfer inhibit ignored, extended address bits dropped, no zero fill, no attention bit, attention mask ignored. The test needed a write across a head boundary to catch the first; before that it only crossed a cylinder boundary.
- Everything earlier still passes: 13 differential tests, M2, the RTL-only tests, lint and the unit tests.

Beyond M3: `sim/v6_to_date.py` boots V6 on the RTL until the console shows `Year:` (or a cycle limit), with progress lines and a short log in `sim/build/v6run/run.log`. It uses `build/tb_core_v6.vvp`, whose clock ticks every 100,000 clocks (120 Hz at the board's 12 MHz); the default 2,000 is for the clock tests and would leave V6 little time between ticks. The testbench gained `+stopstr=` (stop when the console output ends with up to 16 given characters), `+progress=N` (a status line every N clocks) and a list of the last 16 instruction addresses at the end. A first run with the fast clock printed `Mem........512KB` within 60 million clocks. Icarus runs about 46,000 clocks a second.

Not yet exercised: the DMA arbitration against ABS's interlocked pair (no test runs ABS while a transfer is going); a block-device error (`b_err`).

Still to come in step 6: `sdspi` with an SD-card model, and the host tool that writes a sim990 image onto a raw card (decision 52). The geometry source on the card is still open (§16).

### 17.8 Step 6 of §14, third part: `sdspi` and the SD card model (2026-12-13)

| File | What |
|---|---|
| `rtl/sdspi.v` | SD card in SPI mode behind the block port, and the volume header that sets the geometry (§11.2 as built; decision 53) |
| `tb/models/sdcard.v` | Behavioural SD card in SPI mode. Card kinds: SDHC, SDSC version 2, SDSC version 1 (CMD8 illegal), no card. The testbench can set NCR, read-token wait, write busy, ACMD41 idle count, a block that gives a read error token, one that rejects writes, and one whose CMD17 or CMD24 gets an R1 error. CMD0 drops any output still queued, as a card reset does. MISO is unknown for 14 ns after each falling SCLK edge. It counts violations: SCLK above 400 kHz before initialisation or above 25 MHz after, a wrong CRC7, written bytes 288–511 not zero, a command while busy, a bad write start token. An SDHC card never leaves idle for an ACMD41 without HCS |
| `tb/unit/tb_sdspi.v` | Four controllers on four card kinds: initialisation and addressing mode, the volume header (two valid geometries, one bad marker), 40 random reads and writes each with random handshake delays and card timing, checked against a reference copy; a block past the end, a read error token, a rejected write (contents unchanged), a missing card |
| `tb/unit/tb_memsys.v` | `memsys` with its workspace cache (8 and 256 entries) on `sram16` and the SRAM model: 20,000 random accesses (core WS reads and writes, other core accesses, DMA reads and writes) over 96 words that collide in the cache, checked against a reference; the cache must answer some WS reads and miss others. Written with §9.1 |
| `tb/unit/tb_disk.v` | `disk.v` on `sdspi` and the card model, driven through its register port: a read and a write, then each way the card can fail (error token, token too late, R1 error on CMD17 and on CMD24, write rejected), each of which must end the command with W7 error and data error, then a good read. Written after the board hang of §17.13 |

Results: `tb_sdspi` passes: 12,567 checks, no card-model violations, about a minute in Icarus. Twelve planted faults in the controller were each caught:
- ACMD41 without HCS;
- a wrong CRC7 polynomial;
- byte addresses not shifted on SDSC;
- no zero fill;
- no busy wait;
- the fast clock during initialisation;
- any non->FF byte taken as the read token;
- the write data response ignored;
- `base` not added;
- the sectors not moved past the header block;
- the header marker not checked;
- the overhead field taken from the wrong bits.

A tenth, sampling MISO at the falling edge, behaves the same and isn't a fault: the controller takes the value just before SCLK falls. Running the fast clock at 50 MHz is caught by the card model's speed check and its MISO settling window.

Not yet: `sdspi` is not connected to `disk` in a system testbench. System simulations use `blkimg`, and the two meet in the board wrapper (step 8). There is no file-backed card model for a full V6 run over SPI.

The host tool that writes a sim990 image onto a raw card in this layout (decisions 52 and 53) is in §17.11.

### 17.9 V6 to the date prompt, and a Verilator build (2026-12-13)

| File | What |
|---|---|
| `tb/models/sram8_fast.v` | Untimed two-state SRAM, used by `tb_core` under Verilator (`` `ifdef VERILATOR ``) |
| `sim/Makefile` | `make vl` (Verilator builds `build/vl/tb_core`, `tb_core_w3`, `tb_core_v6`), `make vl-tests` |
| `sim/v6_to_date.py` | Runs on the Verilator build by default (`--icarus` for the other) |

Results:
- **V6 boots on the RTL to the date prompt** (`Mem........512KB`, `Initialize Date/Time`, `Year:`) after 2,341,186 instructions and 95,075,747 clocks. It read 257 sectors and wrote 14, and the error register showed no errors. That took 34 minutes on Icarus and 2 minutes 10 seconds on Verilator.
- The Verilator build runs about 16 times faster. It gives the same instruction and clock counts as Icarus on every test, and the same final state on the V6 run.
- The first V6 comparison differed by one clock at the stop. That was a race in the testbench: the console tail was written with a blocking assignment and read in the run loop in the same time step. Since the fix both simulators stop on the same clock.
- All differential tests, M2, M3 and the RTL-only tests pass on both builds.

Limits of the Verilator build: two-state (no X), and no SRAM timing checks; the Icarus builds keep both.

### 17.10 M4 runner and buffered console input (decision 54) (2026-12-13)

| File | What |
|---|---|
| `sim/m4_rtl.py`, `make m4` | M4: boots V6 on the Verilator build, answers the date prompts, logs in as root and runs `v6smoke.py`'s nine commands with its output checks. Short log in `sim/build/m4/run.log` |
| `tb/tb_core.v` | `+script=`: the console dialogue inside the simulation. Its records are "wait until the output ends with …", "send …" and "stop". `+scrstall=N` stops a wait that lasts more than N clocks |
| `rtl/crusys.v` | `rd_stb`: high in the clock a CRU read samples its field |
| `rtl/tms9902.v` | `rx_ready` = RBRL clear and the last character taken (read, then RIENB written); `RX_HOLD` fallback (§10.5) |
| `rtl/con_uart.v` | Receive FIFO, 256 characters, with `rx_ready` and `rx_ovf` |
| `tb/unit/tb_con_uart.v` | FIFO tests: a slow sink, overflow, arrivals in the same clock as departures |
| `sw/rtl/t_rxbuf.asm` | Input taken in V6's order and in the data manual's order with no gap between characters; the `RX_HOLD` release |

Findings:
- **The first M4 run lost console input.** "2026" came out as "22". V6 clears RBRL (`SBZ RIENB`) before it reads RBR, and the testbench offered the next character as soon as RBRL cleared. A trace showed the receive handler for one character, with its echo, took 25,090 clocks with the console interrupt blocked. Half of that went on C call entry and exit (`docs/tomorrow.md`, baseline). The user decided to buffer console input (decision 54); hardware flow control is ruled out.
- **Releasing the next character at the read was not enough.** `acarint` writes RIENB after the read, and that write clears RBRL, so a character arriving between the two was lost ("206"). The release is now at the first RIENB write after the read.
- **With the echo-paced workaround, V6 got through the first five commands.** It booted, took the date, logged in, and ran `ls /` and `date`. It compiled `hello.c` with `cc` and ran it ("Hello World!"). That took 2.66 billion clocks (64 minutes on Verilator). The run then hit the 1.5-billion-clock stall limit inside `make`, while it was still compiling `romans.c` and reading the disk. The limits are now 6 and 15 billion.
- **With buffered input,** V6 takes a whole line sent at 115,200 baud ("2026\r", then `Month:`).
- **Mutation checks, all caught:**
  - 5 in the FIFO;
  - 8 in the 9902's release logic: RBRL only, release at the read, no read detection, no acknowledge, any write as the acknowledge, no `RX_HOLD`, status bits counted as RBR, bit count ignored.
- **M4 PASS** (2026-12-13, Verilator build, buffered input, whole lines at 115,200 baud). V6 boots, takes the date, logs in as root, and all nine smoke-test commands give the expected output: `ls /`, `date`, `cd /home/guest`, `cc -o /tmp/hello hello.c`, `/tmp/hello` ("Hello World!"), `make` (builds `romans`), the romans pipeline ("2014 + 3 = 2017"), `ps` and `sync`.
  - 97,080,672 instructions, 4,182,384,779 clocks (about 42 seconds of core time at 100 MHz).
  - 155 of 155 input characters taken, none lost; 763 characters out.
  - Disk: 8,663 sectors read, 1,316 written.
  - Wall time 6,159 s (about 1 h 43 min) on Verilator.

### 17.11 Step 6 of §14, last part: the SD host tool (2026-12-14)

| File | What |
|---|---|
| `tools/sdimg.py` | The host tool (decisions 52 and 53), Python 3 standard library only. `write IMAGE TARGET` puts a sim990 image on a card in the §11.2 layout: the volume header at block `--base` (default 0), then sector *n* in bytes 0–287 of block base + 1 + *n*, zeros in 288–511. It then reads the card back to verify (`--no-verify` skips this). `read TARGET IMAGE` turns a card back into a sim990 image, so V6's changes can go back to sim990. `verify` compares an image with a card; `info` shows the header. TARGET is a block device or a card file |
| `tb/models/sdcard.v` | New `load` and `save` tasks: the card's contents from and to a raw card file |
| `tb/unit/tb_sdimg.v` | `sdspi` on a card file written by the tool: geometry from the header, 43 sectors read and checked against the image, 6 written and read back, the card saved |
| `sim/sdimg_test.py`, `make sdimg` | The tool on card files, then the round trip through `sdspi` |

Choices in the tool (Claude's proposals):
- **Overhead bytes are not kept on the card.** sim990 images can have overhead bytes after each sector. The card holds only the 288 sector bytes, and `read` writes the overhead back as zeros. The tool prints a note if an image has non-zero overhead. The images used so far have overhead 0.
- **It refuses images `sdspi` would reject:** sector length other than 288, cylinders ≥ 2048, heads ≥ 32, sectors per track ≥ 256, any of them 0, and overhead ≥ 1024 (`g_ovh` is 10 bits). It also refuses an image file shorter than its header's geometry.
- **Writing a device:**
  - it refuses a device with a mounted file system (from `/proc/mounts`), or one too small for the volume;
  - it shows the device's size and model, and warns if the device is not marked removable;
  - it asks for the device name to be typed before writing (`--yes` skips this);
  - it writes 1 MiB at a time, then calls `fsync`.
  A card file is written in place, so blocks before `--base` keep what they held.

Results:
- `make sdimg` passes.
  - The tool on card files, 17 checks: round trip at base 5 with overhead 6; blocks before the base unchanged; the header and sector 0 byte for byte; non-zero overhead coming back as zeros; `verify` failing on a changed sector byte and on a non-zero byte in 288–511; five refusals.
  - Through `sdspi`, 4 checks. The card holds an image with FD1000 geometry (4,004 sectors) and random data, at base 3. `sdspi` takes 77/2/26/0 from the header. `tb_sdimg` makes 7,113 word checks with 0 card-model violations. After the RTL's 6 writes, the image the tool reads back is the original with exactly those 6 sectors changed.
- Planted faults:
  - 7 in the tool, all caught: non-zero fill; the header bytes reversed; `read` starting at the header block; `read` dropping the sector length; `verify` ignoring bytes 288–511; a short image accepted; the wrong overhead limit.
  - One more, in the tool's read loop, behaves the same on files and isn't a fault.
  - In `sdspi`, dropping the + 1 after the header block fails 3 checks.
- The V6 image (DS50, 154,850 sectors) goes to a 79.3 MB card file in under a second. `verify` passes, and `read` gives back a file identical to the original.

Not yet tested: writing a real SD card through `/dev`. That waits for the board (step 8).

### 17.12 Step 8 of §14: the system top and the Cmod A7 board wrapper (2026-12-14)

| File | What |
|---|---|
| `rtl/tms99k_top.v` | The system as one module: the parts `tb_core` connects, with `sdspi` in place of the image-file disk and `con_uart` in place of the byte-level console. Vendor-neutral; the pins are the SRAM triple, the UART, the SPI pins, the LOAD input, and status for lights. `tb_core` keeps its own copy of the wiring (it needs the trace and the testbench devices) |
| `board/cmoda7/cmoda7_top.v`, `cmoda7.xdc` | Board wrapper: MMCM (12 MHz × 50 / (600 / `CORE_MHZ`)), reset, LOAD on btn1, SRAM data pins, lights. Timing parameters computed from `CORE_MHZ` |
| `board/cmoda7/build.tcl`, `build.sh`, `program.tcl` | Vivado non-project build and JTAG load (decision 55) |
| `tb/tb_top.v`, `sim/top_rtl.py`, `make top`, `make top-date` | `tms99k_top` on pin-level models: the SRAM model, the SD card model loaded from a card written by `tools/sdimg.py`, and a bit-level UART |
| `tb/tb_board.v`, `board/cmoda7/netlist_sim.sh` | The routed design's functional netlist (`write_verilog -mode funcsim`) in xsim, booting from the card until "Mem." |
| `board/cmoda7/README.md` | Build, load, wiring, lights, timing results |

Choices (Claude's proposals):
- **The system stays in reset until the SD card is up.** The first pin-level run hung in the boot ROM at >FCD8. The ROM's first disk command (restore) ran while `sdspi` was still starting the card, so `disk` answered "unit not there" (unit 0 exists only while `g_ok`). The ROM then waited for an attention bit that never came. With the image-file disk, `g_ok` was high from the first clock, so the simulations never showed this. Now everything but `sdspi` is held in reset until `sdspi` is ready (header read) or has failed.
- **Core clock 100 MHz** for the first board build; the SRAM gets 3 clocks per byte cycle.
- **SD card wiring:** the PmodMicroSD pinout on JA1–JA4.
- **Pin timing:** the SRAM, UART, SD and button pins are false paths in the XDC, since their protocols are many clocks long. The SRAM address and strobe registers are in the I/O blocks. The SRAM read budget is checked by hand from `report_datasheet` (`board/cmoda7/README.md`).

Results:
- `make top` (Icarus) passes. The card is started over SPI, the header and 5 sectors are read, boot10a hands over to uboot, and uboot enters the Unix loader at >8000 after 634,763 clocks. The SRAM and card models report no violations. The Verilator build gives the same result, to within one clock.
- `make top-date` (Verilator) passes. V6 boots to `Year:` on the UART pin after 139,245,400 clocks (1.39 s at 100 MHz), with 258 card reads and 14 writes.
- Vivado 2022.2 at 100 MHz meets timing: setup +0.506 ns (the critical path is MPY through the DSP block to the flags), hold +0.036 ns. It uses 4,111 LUTs (20%), 2,439 registers, one RAMB18 (the console FIFO) and 4 DSPs. There are no critical warnings; the DRC warnings are DSP pipelining advice only. SRAM read budget: 11.1 ns to the pins + 10 ns access + 3.4 ns set-up = 24.5 ns, against 30 ns.
- Netlist simulation (`board/cmoda7/netlist_sim.sh`, `tb/tb_board.v`): PASS. The routed 100 MHz netlist, run in xsim from a 12 MHz `sysclk` on the board pins with the V6 card on the SD pins, printed "Mem." on the UART pin after 116.5 ms of board time: 142 card reads, no writes, no card or SRAM violations. The simulation took 2 h 29 min. This checks the synthesized logic (the boot ROM folded into LUTs, the MMCM, the reset hold, the SRAM data pins) but not the timing, which the static timing report covers.

First run on the board (2026-12-14): the 100 MHz bitstream, loaded over JTAG, booted V6 from the SD card (written with `tools/sdimg.py`) to the date prompt: `Mem........512KB`, `Initialize Date/Time`, `Year:` on `/dev/ttyUSB1` at 115,200 baud. Not yet done on the board: answering the prompts and running V6 further.


### 17.13 First board runs, and the disk hang (2026-12-14)

- **Board:** the 100 MHz bitstream, loaded over JTAG (`board/cmoda7/build.sh program`), with the V6 image written to a 7.5 GB microSD card with `tools/sdimg.py`. The console is the second USB serial port at 115,200 baud.
- **First results:** V6 booted to the date prompt. With the date answered it ran `/etc/rc`, logged in as root and ran commands: `date`, `ls -l /`, `who`, `ps`, `df`, compiling and running `hello.c`, `romans`.
- **The hang:** V6 stopped at different points (after the date once, after `romans` once, in `cc` once), with the disk busy for ever. The RGB LED was changed to tell reads from writes (red write, yellow read, green IDLE; the user's request) and showed a read.
- **Capture:** an ILA build (`build.sh 100 ila`, `ila_run.tcl`; probes in `ila.tcl`) armed on the hung board showed `sdspi` at the end of a request with `b_err`, after 100,000 bytes (its old `TOKEN_TRIES`) without a data token, and `disk.v` in its read-word state, waiting for data that would never come.
- **Causes:** the card started some reads more than about 85 ms after the command. The SD specification allows 100 ms, so the old limit was too short. And `disk.v` checked `b_done` only after the last word.
- **Fix (decision 56, and the restart proposal in §11.2):** `disk.v` ends the sector with an error on an early `b_done`; longer `sdspi` timeouts; `sdspi` restarts the card after an error.
- **Tests:** the new `tb_disk` hangs on the old RTL (tests 3 to 8 fail) and passes on the new. Taking out the restart, or the early `b_done` check, makes it fail again. `tb_sdspi`'s wait for `b_done` was raised from 400,000 to 2,000,000 clocks to allow for the restart.
- **Debug aid in the wrapper:** `dbg_rd_long` (a disk read in progress for over 100 ms) drives nothing; the ILA build triggers on it.
- **Stress runs with the fix (ILA bitstream, ILA armed from loading):**
  - **First run, on the card damaged by the earlier stops:** boot, login and `icheck /dev/dsk0` ran (4 blocks missing from the free list, from the abrupt stops). `dcheck /dev/dsk0` printed `/dev/dsk0:` and never returned; Ctrl-C did nothing, while the console still echoed. The ILA saw no SD error and no long read, and a snapshot found `disk.v` and `sdspi` idle.
  - **`dcheck` under sim990 3.6.0** does the same on both the card copy and a fresh image: `icheck` finishes in 9 s, `dcheck` prints `/dev/dsk0:` and gives no prompt in 10 minutes. So the hang is in this V6 port's `dcheck` or its kernel, not in the RTL (parked in `docs/tomorrow.md`).
  - **Second run, card rewritten:** `icheck` clean (4,088 used, 59,738 free, as sim990 on the fresh image), then 25 minutes of commands in a loop (`date`, `ls -l /bin`, `cc` and running `hello`, `romans`, `ls -l /usr/bin | wc`, `sync`, `ps`): 580 commands, no hang, and the ILA did not trigger in 32 minutes.
  - **Not explained:** during the `dcheck` hang the RGB LED stayed yellow (a read within the last 50 ms) while the ILA found the disk idle (parked in `docs/tomorrow.md`).
- **`ila_run.tcl` modes:** `load` (load, then trigger on `dbg_rd_long` or `b_err`), `now` (the running design, every clock around the trigger), `snap` (the running design, trigger at once), `seq` (the running design, keep only samples with `b_done` high). `wait_on_hw_ila` returns normally at its timeout, so the script now treats a capture with no samples as no trigger (exit 2); before this it printed `TRIGGERED` for an empty capture.

### 17.14 Instruction rate (2026-12-14)

The user asked how fast the design runs. Measured with the M4 smoke test (§17.10) on Verilator, with new counters in `tb_core` (the `speed:` line): clocks in IDLE, clocks with a memory request open (`m_req`), and memory accesses (`m_ack`).

| | Board timing (`tb_core_v6w3`, 3 clocks per SRAM byte cycle) | Fast SRAM (`tb_core_v6`, 1 clock per byte cycle) |
|---|---|---|
| Instructions | 97,446,203 | 97,080,672 |
| Clocks | 5,647,694,659 | 4,182,384,779 |
| Clocks in IDLE | 0 | 0 |
| Clocks per instruction | 58.0 | 43.1 |
| Instruction rate at 100 MHz | 1.72 million a second | 2.32 million a second |
| Clocks with a memory request open | 4,701,321,232 (83%) | 3,239,285,613 (77%) |
| Memory accesses (per instruction) | 361,893,810 (3.71) | 360,771,396 (3.72) |
| Clocks per memory access | 13.0 | 9.0 |
| Clocks per instruction outside memory requests | 9.7 | 9.7 |

- **No IDLE in this test.** The testbench disk answers at once, and V6 takes longer over each input character (about 25,000 clocks, §17.10) than the 8,680 clocks between characters, so V6 never waits. All the clocks are execution. On the board, SD card waits add IDLE time but do not slow instructions.
- **Memory requests take over 80% of the time** at board timing: 3.7 accesses per instruction, each going through the mapper, the request set-up and two byte cycles on the 8-bit SRAM. Workspace registers are memory accesses. The core's own work is under 10 clocks per instruction.
- **Comparison with the original 990/10A:** not made. There is no sourced instruction rate for it in the project; the TMS99105A data manual's cycle counts, or a published 990/10A figure, would give one.
- **Where speed would come from** (Claude's notes; the items are already in `docs/tomorrow.md`): a workspace or register cache; block RAM for the kernel; cheaper memory requests; a 16-bit memory on the target.
- **Both runs passed M4,** with the same console output.

### 17.15 Workspace cache (decision 57) (2026-12-14)

| File | What |
|---|---|
| `rtl/memsys.v` | The cache of §9.1: `m_ws` input, `WSC_EN` and `WSC_AW` parameters, look-up state `M_LOOK` |
| `rtl/tms99k_top.v`, `tb/tb_core.v` | `m_ws` = (`m_kind` = WS); `tb_core`'s `speed:` line also counts workspace reads and cache hits |
| `tb/unit/tb_memsys.v` | New unit test (§12 table) |

- **Tests:** `tb_memsys` passes 40,192 checks. Four planted faults were each caught: other writes not updating an entry, DMA writes ignored, no tag compare, a write filling its entry with the old data. Lint is clean; all unit tests, the 13 differential tests at both SRAM speeds, M2, M3, the RTL-only tests, `sdimg`, `top` and `top-date` pass.
- **Board build at 100 MHz:** setup slack +0.325 ns, hold +0.038 ns. 4,666 LUTs (104 as distributed RAM), 2,721 registers; `memsys` went from 142 to 619 LUTs, most of the register increase is the 256 valid bits.
- **M4 passes at both SRAM speeds.** Against §17.14:

| | Board timing, before | Board timing, with the cache | Fast SRAM, before | Fast SRAM, with the cache |
|---|---|---|---|---|
| Instructions | 97,446,203 | 97,257,697 | 97,080,672 | 96,936,450 |
| Clocks | 5,647,694,659 | 4,871,781,168 | 4,182,384,779 | 3,752,001,511 |
| Clocks per instruction | 58.0 | 50.1 | 43.1 | 38.7 |
| Instruction rate at 100 MHz | 1.72 M/s | 2.00 M/s | 2.32 M/s | 2.58 M/s |
| Workspace reads (share of accesses) | | 85,207,600 (23.6%) | | 85,000,414 (23.6%) |
| Answered by the cache | | 99.993% | | 99.993% |
| Clocks with a memory request open | 83% | 81% | 77% | 75% |

- **Gain: 16% at board timing, 11% with fast SRAM.** Almost every workspace read hits, but workspace reads are under a quarter of the accesses. The other three quarters are instruction fetches, operands and all writes, register writes included, which still pay the full SRAM cost (about 10.9 clocks per access on average at board timing).
- **What would help next** (`docs/tomorrow.md`): the tighter memory handshake (estimated 12.8 → 7 clocks per SRAM access), block RAM for the kernel, and the write-back form of the cache for register writes.

### 17.16 Board runs with the cache, and measured instruction times (2026-12-14)

- **Stress test** (normal bitstream with the cache, card rewritten): `icheck` clean, then 640 commands in 25 minutes with no hang (580 without the cache, §17.13).
- **Instruction timing build** (the user's request): `build.sh 100 perf` adds per-instruction records to the wrapper (`PERF` = 1) and an ILA that stores one sample per instruction (board README). The system top gained debug outputs for it (`dbg_start`, `dbg_pc`, `dbg_ir`, `dbg_mack`, `dbg_wshit`; `memsys` has `wc_hitp`). Setup slack +0.187 ns.
- **Run:** 12 captures of 8192 instructions, 15 s apart, while V6 ran `date`, `ls -l /bin`, `cc` and the compiled programs in a loop (98,212 instructions; 80 records that idled are left out):

| | Board, measured | Verilator M4 (§17.15) |
|---|---|---|
| Clocks per instruction | 49.9 | 50.1 |
| Instruction rate at 100 MHz | 2.00 M/s | 2.00 M/s |
| Memory accesses per instruction | 3.72 | 3.72 |

  Single captures ranged from 41 to 67 clocks per instruction.
- **Where the time goes** (share of clocks, clocks per instruction, memory accesses): `LDS @` 11.0% (116 clocks, 8 accesses), `LDD @` 8.4% (116, 8), `MOV R,*R+` 8.2% (63, 5), `AI` 5.7% (50, 4), `MOV *R+,R` 5.6% (72, 5), `MOV *R,R` 4.6% (55, 4), `CI` 4.6% (34, 3), `MOV R,R` 3.6% (42, 3). A jump takes 16 clocks; a register-to-register `MOV` 42; each memory access adds about 10 to 13 at board timing.
- **LDS and LDD take a fifth of the time.** The two slowest captures (67 clocks per instruction) are V6's cross-map word copy at >07B0: `LDS @`, `MOV *R2,R0`, `LDD @`, `MOV R0,*R2+`, `CI`, `JL`: about 400 clocks per word copied, 58% of it in LDS and LDD, each reading its six map words from memory every time. Parked in `docs/tomorrow.md`.
- **Boot ROM capture** (right after loading): 44.4 clocks per instruction, mostly `MOV *R+,R` and `MOV R,*R+`.

### 17.17 Block RAM main memory on the board (2026-12-14)

- **Build** (the user's request): `build.sh 100 perfbram` is the perf build with `MEM_KB` = 128 (§9.2), in `build/100mhz_perfbram/`. Setup slack +0.677 ns; 47.5 of 50 block RAM tiles (32 RAMB36 for memory, 15 for the ILA, the boot ROM and console FIFO in the rest).
- **Board run:** V6 boots with `Mem..128KB`, and the 10-minute workload of §17.16 (`date`, `ls -l /bin`, `cc` and the compiled programs in a loop) ran 101 commands without a hang or error. 12 captures, 98,059 instructions (233 idle records left out):

| | SRAM and cache (§17.16) | Block RAM, 128 KB |
|---|---|---|
| Clocks per instruction | 49.9 | 22.2 |
| Instruction rate at 100 MHz | 2.00 M/s | 4.51 M/s |
| Memory accesses per instruction | 3.72 | 3.50 |
| `LDS @`, `LDD @` | 116 clocks | 52 clocks |
| `MOV R,*R+`, `MOV *R+,R` | 63, 72 | 31, 31 |
| `MOV R,R` | 42 | 22 |
| Boot ROM capture | 44.4 | 22.1 |

  Each memory access now costs about 4 clocks instead of 10 to 13, and LDS and LDD fall from a fifth of the time to 3.3% each. The rest of an instruction (decode, the ALU, sequencing) is about 9 to 10 clocks, as measured in §17.14.
- **Simulation:** lint clean with `MEM_KB` 0 and 128; `tb_memsys` PASS; 12 of 13 core tests match sim990 on block RAM (`t_tilto` expects 512 KB). V6 smoke test (M4) on `tb_core_v6b128`: PASS, 99,857,954 instructions in 2,349,785,179 clocks, 29,622,209 of them in IDLE: 23.2 clocks per instruction outside IDLE (4.30 M/s at 100 MHz), against 50.1 for the SRAM with the cache at board timing (§17.15). 3.64 memory accesses per instruction; a memory request is open 58% of the clocks (83% on the SRAM before the cache, §17.14). Wall time 3718 s.

### 17.18 4-bit SD bus, faster memory handshake, map words in the cache, flash start (2026-12-14)

The user asked for 4-bit SD mode and the next-step items 1 to 3 (RTL loose ends, speed, start from flash).

| File | What |
|---|---|
| `rtl/sdbus.v` | SD card in SD bus mode, 4-bit with 1-bit fallback (§11.3; decision 59) |
| `tb/models/sdcard4.v` | Behavioural SD bus-mode card: version 1, version 2 byte- and block-addressed, DAT1–DAT2 open, absent; planted faults for each error path |
| `tb/unit/tb_sdbus.v` | Five controller-card pairs (SDHC at half periods 2 and 3, SDSC v2, SDSC v1 with `WIDE` = 0, open DAT1–DAT2, no card), random reads and writes, every error path with its restart, line clash counting |
| `rtl/tms99k_top.v`, `tb/tb_top.v`, `tb/tb_board.v`, `board/cmoda7/*` | `SD_MODE` (1: `sdbus`, default; 0: `sdspi`), the CMD/DAT pins, the PmodMicroSD pins with pull-ups, the ILA probes for `sdbus` and the `init` capture mode |
| `rtl/memsys.v` | Completion on the clock the data is ready; block RAM reads in 3 clocks and writes in 2, through a simple dual-port RAM (§9, §9.2) |
| `rtl/core.v`, `rtl/core_kinds.vh` | LDS and LDD read their map words as `K_GM`, which memsys caches (§9.1) |
| `rtl/muldiv.v` | MPY and MPYS take 2 cycles, with the product registered |
| `sw/core/t_ldsc.asm` | LDS and LDD with a map block in RAM that changes between loads (word, byte and workspace writes), in every operand mode |
| `board/cmoda7/flash.tcl`, `build.sh` | `build.sh flash`, `program` by build step, build step `bram` (192 KB) |

- **`tb_sdbus`:** PASS, 14,936 checks, no card-model violations, no line clashes (about 7 minutes in Icarus). Three planted faults are each caught: no data CRC check (8 errors), no restart after an error (20), no 1-bit fallback (81).
- **System:** `make top` PASS over the SD bus (`wide` 1, 6 card reads); `make top-date` (Verilator) boots V6 to `Year:` with 258 card reads and 14 writes, no violations.
- **Memory handshake:** all core tests match sim990 on the SRAM at both speeds; `t_smoke` takes 215 clocks instead of 251. On block RAM, 14 of 15 match (`t_tilto` expects 512 KB).
- **Map words in the cache:** `t_ldsc` matches sim990 on the SRAM, with wait states, and on block RAM. A memsys that does not update cache entries on writes fails it (and still passes `t_map`).
- **M4** (Verilator, fast SRAM, with the memsys handshake and map words in the cache, before the MPY change): PASS, all nine commands. 96,819,075 instructions in 3,224,544,532 clocks, 33.3 clocks per instruction (3.00 M/s at 100 MHz), against 38.7 with the cache alone (§17.15): 14% fewer clocks.
- **MPY:** `tb_muldiv` PASS; `t_fmt39` matches sim990 at both SRAM speeds. The full Icarus regression after it (lint, all unit tests, core tests at both SRAM speeds, M2, RTL-only tests, `make top`, `make sdimg`) passes.
- **First board start on the 4-bit bus failed** with LED 2 blinking fast (`failed`). An ILA snapshot showed `sdbus` in `S_FAIL` after CMD55 had no response (80 clocks waited). The card had been started in SPI mode by the earlier bitstreams and stays in SPI mode until it loses power, so with DAT3 (its CS) high it ignored CMD. After the card was taken out and put back, V6 booted from it on the 4-bit bus. The board README records this.
- **Board workload** (§17.16's loop of `date`, `ls -l /bin`, `cc` and the compiled programs): 300 commands in 10 minutes without a hang or error, against 101 on the SRAM build (§17.16) and on the 128 KB block RAM build (§17.17). The loop is mostly disk-bound, so most of the gain is the 4-bit bus.
- **Timing at 100 MHz:** the normal build (before the MPY change) met timing by +0.032 ns; the worst path now runs from the mapper's limit registers to memsys's no-memory decode. At 120 MHz the normal build misses by 0.70 ns on that path and on `disk.v`'s LBA multiply. The 192 KB `bram` build missed by 0.99 ns with the block RAM read and written straight from the mapper's output, by 0.36 ns with only the write moved to the second clock, and by 0.07 ns with the RAM simple dual port; it meets timing (+0.096 ns, 48.5 of 50 RAM tiles) with the read address registered as well, so a block RAM read takes 3 clocks and a write 2.
- **Final normal build** (with the MPY change): +0.187 ns at 100 MHz. On the board it booted V6 and ran the workload loop for 10 minutes: 300 commands, no hang.
- **Flash:** `build.sh flash` wrote and verified the normal build. The board's flash is a Macronix MX25L3273F (Vivado's ID check refused the first guess, Micron N25Q032, with nothing written). Started from the flash, the board brought the card up on the 4-bit bus (LED 2 steady) and booted V6, which was waiting at the date prompt; after the date and login, `cc` and the compiled programs ran.
- **Netlist simulation** of the earlier 4-bit bitstream (`netlist_sim.sh`): stopped by its 50-minute limit after 25 ms of board time, with 85 card reads and the card up, no console output yet. Not repeated for the final build; the board runs above cover it.

### 17.19 A 120 MHz core clock (2026-12-15)

The user asked for the fixes to the long paths that kept the board from 120 MHz (`docs/tomorrow.md`).

| File | Change |
|---|---|
| `rtl/memsys.v` | Registered decode (§9): the mapper's adder and limit compare end at registers; new state `M_ACC` replaces `M_LOOK`, `M_B0` and `M_ROM0` |
| `rtl/mapper.v` | Map file loads and the translation select their three limits and biases by a plain decode of the file number, not a shifter indexed by 3 × file |
| `rtl/disk.v` | The block number (track multiply, then sector multiply) is two pipeline registers; `S_SEC` waits 2 clocks for them, once per sector |
| `rtl/tms9902.v` | The receive hold counter's clear is registered (`hclr`); the hold lasts one clock longer after each event, out of `RX_HOLD` (2^20) |
| `rtl/muldiv.v` | DIV and DIVS decide overflow from registered values in a new state `S_DOV`: one cycle more (longest operation 19 cycles) |
| `tb/unit/tb_memsys.v` | Counts cache look-ups from `a_look` and `a_hit` |

- **Simulation:** lint clean (`MEM_KB` 0, 128, 192, `WSC_EN` 0). All 9 unit tests PASS. All 14 core tests match sim990 on the SRAM at both speeds; on block RAM 14 of 15 (`t_tilto` expects 512 KB). M2, the RTL-only tests (`t_int`, `t_meta`, `t_nmi`, `t_rtc`, `t_rxbuf`, `t_tty`), `make top` and `make sdimg` PASS. The core tests run from the boot ROM, so they take about 4% fewer clocks (`t_smoke` 215 → 203, `t_fmt1` 58,105 → 55,538 with fast SRAM).
- **M4** (Verilator, fast SRAM): PASS. 96,835,059 instructions in 3,225,218,896 clocks, 33.3 clocks per instruction, the same as before (§17.18: 96,819,075 in 3,224,544,532), so V6 pays no clock for the registered decode.
- **Timing:** `build.sh 120` meets timing with +0.097 ns; the worst paths are now `disk.v`'s state and counter enables from the DMA acknowledge. At 150 MHz the build misses by 1.23 ns with 749 failing endpoints (of 10,182), led by the same `disk.v` paths, so 150 MHz is broader work.
- **Board, 120 MHz over JTAG:** V6 boots from the card and runs the 10-minute workload loop: 330 commands, no hang, against 300 at 100 MHz (§17.18). The SD clock is 20 MHz at 120 MHz (`SD_BUS` = 3 system clocks a half period) instead of 25, and the loop is mostly disk, so its gain is small.
- **Flash** (decision 62): `build.sh flash 120` wrote and verified the 120 MHz build. Started from the flash, the board booted V6 from the card; after the date and login, `cc` and the compiled programs ran.

### 17.20 Step 9 of §14: the personality mechanism (2026-12-15)

Decision 63 (the personality field), decision 64 (the order of work). Register detail in §10.4 and §10.6; design notes in `compatibility-modes.md`, "Personality field". All of it is Claude's design.

| File | Change |
|---|---|
| `rtl/crusys.v` | The metaregister field (bits 13–15) with active and pending codes, the setup register at >7FA0 with the pending device map, `restart` applying them, the CPU ID from the active code, `PERS_OK`; a CRU write is acknowledged one clock later (`C_WT`) |
| `rtl/core.v` | New output `restart`: a pulse when NMI is taken, from the pin or LREX |
| `rtl/eia.v` (new) | The TTY/EIA interface at CRU >0000 (§10.6) |
| `rtl/console.v` (new) | The 9902 and the EIA, one of them on the console bridge by the active map |
| `rtl/irqroute.v` (new) | Device interrupt levels by the active map, registered priorities and requests, merged with `intctl` |
| `rtl/rtclock.v` | The level is an input, not a parameter |
| `rtl/disk.v` | DMA completion split over two clocks (`S_DMA`, then `S_DMAD`): `x_ack` loads only `x_req`, the state and the read data |
| `rtl/memsys.v` | `x_ack` and `x_rdata` are formed without the workspace-cache hit, which a DMA access can't have |
| `rtl/tms99k_top.v`, `tb/tb_core.v` | Wiring; `PERS_OK` is >01 in the top (10A only) and >07 in the testbench |
| `sw/rtl/t_pers.asm` (new) | Personality test, below |
| `sw/rtl/t_meta.asm` | The metaregister read-back now shows the field: >A5A4 written reads >05A4 (code 5 refused, active code 0) |

- **`t_pers`:** checks the 10A defaults and CPU ID, a reserved code refused, code 1 written with a 3-bit LDCR becoming pending only, an edit of the pending map, LREX to the /12 with its map and CPU ID, the 9902 not decoded, EIA output polled and by interrupt, input by interrupt on level 6, a warm restart keeping code 1, and the clock (level 5) taken before the EIA (level 6) when both are pending. Mutations caught: restart not applying the code, a wrong /12 default level, refused codes accepted, reversed priority, the winner not selected.
- **Simulation:** lint clean; all unit tests PASS; the 15 core tests match sim990 at both SRAM speeds; M2, M3, all 7 RTL-only tests at both speeds, `make top` and `make top-date` (V6 to `Year:` over the pins) PASS. M4 not rerun.
- **Timing:** `build.sh 120` meets timing with +0.036 ns, 5,214 LUTs (25%). On the way: with combinational routing the build missed by 0.19–0.48 ns. The full 15-level priority encoder, which had folded down to three fixed levels before, was back in the interrupt path. It was followed by the DMA acknowledge into `disk.v`, then each device's request in turn. The worst path is now the core's memory acknowledge through the workspace cache.
- **Board, 120 MHz over JTAG:** V6 booted from the card. The M4 smoke steps all passed (date, login, `cc`, `make`, `romans`, `ps`, `sync`). Then a 10-minute loop of compiles, runs, `ls`, `ps` and `sync` gave 210 commands with no failure or hang. The loop is not the one of §17.19, so the counts don't compare. The flash still holds the §17.19 build (decision 62).

### 17.21 Step 10 of §14, first part: the flash controller (2026-12-15)

Register detail in §10.7. The design is Claude's.

| File | Change |
|---|---|
| `rtl/spiflash.v` (new) | Byte-level SPI master at CRU >7F80: byte, chip select, BUSY, present bit; eight start-up clocks after reset |
| `rtl/tms99k_top.v` | Ports `spi_sck`, `spi_cs_n`, `spi_mosi`, `spi_miso`; parameter `SPI_HALF`; the controller's CRU read OR-ed with the console's |
| `board/cmoda7/cmoda7_top.v`, `cmoda7.xdc` | STARTUPE2 for the clock on CCLK; CS# K19, DQ0 D18, DQ1 D19, DQ2 and DQ3 driven high; the pins are false paths, as the SD pins are |
| `board/cmoda7/build.tcl`, `build.sh` | `spiflash.v` in the file list; new step `probe`: a build with `sw/board/flashprobe.asm` as the boot ROM, in `build/<MHZ>mhz_probe/` |
| `tb/models/spiflash_mx.v` (new) | Behavioural MX25L3273F (§10.7) |
| `tb/unit/tb_spiflash.v` (new) | Start-up clocks, RDID, RDSR, WREN, sector erase polled to its end, page program and read back, FAST READ, a byte lost while BUSY, a page program without WREN refused. Mutations caught: no start-up clocks, bits received in the wrong order, no BUSY guard, input sampled at the wrong edge |
| `tb/tb_core.v`, `tb/tb_top.v`, `tb/tb_board.v` | The controller (`tb_core`) and the model; `tb_board` ties the pins off |
| `sw/rtl/t_flash.asm` (new) | The same protocol as software drives it, on the core bench |
| `sw/board/flashprobe.asm` (new) | Read-only board probe: prints the ID, the status, the bitstream's first 32 bytes and 16 bytes of the last sector on the 9902 console. It sends only RDID, RDSR and READ |

- **Simulation:** lint clean; all 10 unit tests PASS; the 15 core tests match sim990 at both SRAM speeds and on the Verilator build; M2, M3, all 8 RTL-only tests at both speeds, `make top` and `make top-date` PASS. The suites were run in parallel, one process per test.
- **Timing at 120 MHz:** the normal build meets timing with +0.009 ns, 5,335 LUTs; the probe build +0.107 ns. The worst path is the core's memory acknowledge, as in §17.20; no flash path is among the 20 worst.
- **Board, over JTAG:** the probe build printed `FLASH ID C22016 SR 40` (status bit 6 is Quad Enable, set when Vivado wrote the x4 configuration image), 32 bytes of `FF` at >000000, `00 00 00 BB 11 22 00 44 FF…` at >000020, the same bytes as the image written to the flash (§17.18), and `FF` at >3FF000. So the clock reaches the flash through STARTUPE2, and commands, addresses and data all pass. The normal build then ran V6: the smoke steps passed, except that `make` printed nothing: the card already held `hello` and `romans` from the run of §17.20, so the step's check (which wants `romans` in the output) is only good on a fresh card. `romans` ran correctly on the next line. The 10-minute loop gave 210 commands with no failure. The flash still holds the §17.19 build (decision 62); nothing was written to it.
- **Not yet:** writing the flash from the core (erase and program are tested only on the model), and the BIOS that will use it.

### 17.22 Step 10 of §14, second part: the BIOS overlay and the first BIOS (2026-12-15)

Hardware and behaviour in §10.8. The design is Claude's.

| File | Change |
|---|---|
| `rtl/crusys.v` | Boot control register at CRU >7F60 (bit address >3FB0): pending and active overlay bits, applied by the restart; port `ovl_init` (the value after a hard reset) and output `ovl` |
| `rtl/memsys.v` | Parameter `BIOS_FILE`, input `ovl`; a 5,632-word ROM that answers core accesses to physical >00D000–>00F7FF and >1FFC00–>1FFFFF while `ovl` is on (the decision is registered with the address, as the rest of the decode); DMA is not affected |
| `rtl/tms99k_top.v`, `board/cmoda7/cmoda7_top.v` | Parameters `BIOS_FILE` and `BIOS_EN` |
| `board/cmoda7/build.tcl`, `build.sh` | `build.sh` assembles `bios/bios.hex` before every build; every step but `probe` builds with `BIOS_EN` = 1 |
| `bios/bios.asm`, `bios/mkbios.py`, `bios/README.md` (new) | The BIOS (§10.8) and its image converter |
| `tb/tb_core.v` | Plusargs `+bios=FILE` (loads the overlay and starts in it), `+flash=FILE` and `+flashout=FILE` (the flash model's contents in and out) |
| `tb/tb_top.v` | Parameters `BIOS`, `BIOS_EN` |
| `sim/bios_rtl.py` (new), `sim/Makefile` | `make bios-tests`: three scenarios on `tb_core` with the flash model. `defaults`: no settings, the countdown runs out, the BIOS hands over and `boot10a` starts with the error register reading the 10A's ID. `setup`: a key enters setup; the delay and three entries are edited (one with a device map), saved twice (copy A then B, sequence 1 then 2), loaded back, and booted: entry 1 (99105A) is refused as not in this build, entry 2 (990/12) boots with the error register reading >0001. `page`: a bare return stops the countdown and another at the prompt, each printing the banner page again, then B boots. `saved`: the flash from `setup` is loaded and the BIOS boots from copy B. The flash model in `tb_core` is busy for 30,000 clocks after an erase or program (it was 300, short enough to hide a polling bug). `make top-bios`: V6 to "Year:" through the BIOS on the system top (a faster line clock) |
| `tools/setup-toolchain.sh`, `.gitignore` | `bios.hex` is built there, like `boot10a.hex`, and not kept in git |

- **Bugs found by the scenarios:** an indexed read through R0 (`@HEXD(R0)` is `@HEXD` on the 990), a `MOVB` compare that saw the register's old low byte, the setup command lost in R0 across `CRLF`, a routine that returned its result in EQ but restored R11 with a `MOV` afterwards (MOV sets the status), and a register used both as a loop count and as the copy number. The first board save then failed its read-back: the busy poll tested the wrong bit (`STCR` puts the status byte in the left half, so WIP is bit 7, but `SLA R0,8` put bit 8 in the sign), so the BIOS never waited for the erase. The model hid it, being busy only 300 clocks; with 30,000 the scenario failed the same way, with 6 protocol violations, and passed after the fix.
- **Simulation:** lint clean (19 modules); 10 unit tests PASS; the 15 core tests match sim990 at both SRAM speeds and on Verilator (one core-waits run timed out in the sim990 driver while ten jobs ran and matched when run again); M2, M3, all 8 RTL-only tests at both speeds, `top`, `top-date`, `top-bios` and the three BIOS scenarios PASS.
- **Timing at 120 MHz** (BIOS build): +0.191 ns, 5,393 LUTs, 2.5 block-RAM tiles.
- **Board, over JTAG** (the BIOS build): the BIOS printed its page, found no settings, counted down and booted V6 to `Year:` 5.2 s after the load. The first save (the user's approval) failed its read-back, from the polling bug above; nothing else was written. With the fix: a bare return during the countdown and another at the prompt each printed the banner page; S printed `Saved to copy A`; after a second JTAG load (a hard reset) the BIOS printed `Settings: A, sequence >0001` and booted V6 to `Year:`. So the core erases, programs and reads the real flash. The flash now holds copy A at >3FE000; the bitstream in the flash is still the §17.19 build.
- **Not yet:** the BIOS build in the flash. By decision 65 it stays out until the other personalities exist; board tests load it over JTAG.

### 17.23 Step 11 of §14, first part: 990/12 integer, bit, field and conversion instructions (2026-12-15)

Decision 66; behaviour in §6.7. The implementation is Claude's design.

| File | Change |
|---|---|
| `rtl/core.v` | Parameter `ISA12`, input `isa12`; state width 7 bits; the /12 decoder `x12dec`, the second instruction word, the DINT flag, autoincrement by a byte count (`ea_startn`), the multiple-precision engine's registers |
| `rtl/core12.vh` (new) | The /12 states, included in the core's state case |
| `rtl/crusys.v` | Input `pers_init`: the personality after a hard reset (testbench) |
| `rtl/tms99k_top.v` | Parameter `ISA12` (0 in the board build so far); `isa12` = personality code 1 |
| `tb/tb_core.v` | `ISA12` = 1; plusarg `+pers=N`; the test device's delayed request (LDCR 16 at >0C40 sets the delay, SBO *n* at >0C20 arms level *n*); wires `err_so`, `m_ph` |
| `rtl/mapper.v`, `tb/unit/tb_mapper.v` | Map code 3: physical address `{ph, la}`, no error (SLSP) |
| `sim/core_diff.py`, `sim/rtl_expect.py` | Directive `* MODEL 12`: assemble with `-m 12`, run sim990 as a 990/12 (its 8 KB ROM is padded), start the RTL in code 1 |
| `sim/Makefile` | Lint of the core with `ISA12` = 1 |
| `sw/core/t_12short.asm`, `t_12mp.asm`, `t_12fld.asm`, `t_12bdc.asm` (new) | Compared with sim990 `-m 12`: STPC, LIM, MOVA, SRJ, ARJ, BLSK, DINT/EINT, TMB/TCMB/TSMB; format 11, 13, 21 with the Asm Ref examples; IOF, INSF, XV, XF; BDC, DBC |
| `rtl/crusys.v` | Input `err_so`: error bit 8 (>0080), stack overflow |
| `sw/core/t_12str.asm`, `t_12cmp.asm`, `t_12lst.asm` (new) | Compared with sim990 `-m 12`: the moves and stack strings, CS/SEQB/SNEB/TS/CRC, SLSL/SLSP, with the Asm Ref examples |
| `sw/core/t_x12ill.asm` (new) | Under the 10A personality all 42 /12 opcodes so far trap as illegal |
| `sw/rtl/t_x12dif.asm`, `t_x12str.asm`, `t_x12lst.asm`, `t_x12dec.asm`, `t_x12pfx.asm` (new) | RTL only, the cases of §13.4 where sim990 differs: field and conversion results, string and list interrupts (also under LDS/LDD, resuming through map file 2), stack overflow, tags, the exact decode |

| `rtl/tms99k_top.v`, `board/cmoda7/cmoda7_top.v`, `build.tcl`, `build.sh` | Board step `x12`: `ISA12` = 1, personality codes 0 and 1 accepted (`PERS_OK` = 3), in `build/<MHz>mhz_x12/` |

- **Simulation** (2026-12-15, the final RTL):
  - lint is clean and the unit tests pass, including `tb_mapper` with map code 3;
  - all 23 core tests match sim990 at both SRAM speeds and on Verilator (two runs timed out in the sim990 driver under load and matched when rerun alone);
  - all 13 RTL-only tests pass at both speeds and on Verilator;
  - M2, M3, `top`, `top-bios` (V6 to `Year:`) and the four BIOS scenarios pass.
  
  Faults planted to check the new tests were each caught: CK off by two in the strings (`t_x12str`), the list-search interrupt applying the autoincrements (`t_x12lst`), and the saved PC on the instruction instead of its LDS/LDD prefix (`t_x12pfx`).
- **Timing** (decision 68: the /12 build need not meet 120 MHz):
  - `build.sh 120 x12`: −2.281 ns;
  - `build.sh 100 x12`, after the S_SGP split: −0.607 ns;
  - `build.sh 80 x12`: **+0.850 ns**, bitstream written. 10,211 LUTs (49%) and 4,026 registers, against 5,393 LUTs for the 10A build.
  
  The failing paths are in `docs/tomorrow.md`. The /12 bitstream has not been loaded on the board yet. The 10A build (`ISA12` = 0) was not rebuilt for this step. It also gets the mapper's map code 3 and the stack-overflow error input, so it should be timed at 120 MHz again before its next board load.

### 17.24 Step 11 of §14, second part: V6 990/12 boots on the RTL (2026-12-16)

The V6 Unix 1.3.1 kernel built for the 990/12 (`MODEL=TI990_12 CONSOLE=TTYEIA`: LIM in low.s, the TTY/EIA console at CRU >0000, interrupt 6) runs on the RTL under personality 1 with `ISA12` = 1. The build and the sim990 reference are Claude's work; nothing here is a new user decision.

| File | Change |
|---|---|
| `tools/setup-toolchain.sh` | `--v6` also builds the /12 image: a copy of the built tree, the kernel, `uname` and the disk image rebuilt with `MODEL=TI990_12 CONSOLE=TTYEIA` (the runtime library and other user programs don't depend on the model). Writes `~/ti990/v6/v6unix12.dsk`, `unix12.map`, `boot10a-8k.rom` (sim990 `-m 12` loads 8 KB) and `v6-12-min.cfg` (`a ce >0000 6 TTY`, the disk at >F800 level 13) |
| `sim/v6_to_date.py`, `sim/m4_rtl.py` | Option `--pers N`: `+pers=N`, the personality code at the hard reset |
| `rtl/eia.v`, `rtl/console.v` | `rx_ready` waits for the character to be read, not only for RRQ to clear (§10.6); input `rd_stb`, parameter `RX_HOLD` |
| `sw/rtl/t_eiarx.asm` (new) | RTL only, personality 1: EIA input in V6's order (clear RRQ, then read), read-then-clear, a character discarded without reading (the `RX_HOLD` fallback), status reads that must not count as reading the character |

- **sim990 reference:** the /12 image under `sim990 -m 12` with `boot10a` passes all nine steps of `v6smoke.py`.
- **RTL, first run:** V6 reached `Year:` in 69,180,929 clocks, but the input `2026` arrived as `226`. The kernel's EIA interrupt clears RRQ before `acarint` reads the character, and the model let the next character from the bridge's FIFO overwrite the unread one. The board would lose typed-ahead input the same way. Fixed in `eia.v` with the 9902's rule (decision 54).
- **RTL, M4 with `--pers 1`** (Verilator, fast SRAM): **PASS**, all nine smoke steps. 97,195,753 instructions in 3,235,415,077 clocks, 8,853 s wall time; the 10A build takes 96,835,059 instructions (§17.19).
- **Other tests:** lint clean; unit tests pass; the 14 RTL-only tests pass (`t_eiarx` at both SRAM speeds); planting the old rule (`rx_ready = !rrq`) makes `t_eiarx` lose characters. All 23 core tests match sim990 (fast SRAM).
- **System top, `make top-bios12`** (new): `tb_top` takes `ISA12` and `PERS_OK` (defaults 0 and >01, as before), built like the board's x12 step. The console types CR, `1`, `1`, CR, CR, `B` into the BIOS (entry 1 becomes the 990/12 from the SD card, then boot), and V6 990/12 reaches `Year:` over the pins in 119,676,468 clocks: 256 card reads, no card or UART faults. `top_rtl.py` has a new option `--keys`.
- **Board, 80 MHz x12 bitstream over JTAG** (2026-12-16): the /12 image written to the card with `tools/sdimg.py` (verified). In the BIOS, entry 1 was set to the 990/12 (not saved to the flash) and booted. V6 990/12 answered the date prompts and the login, and all nine smoke steps passed (`ls`, `date`, `cc`, `hello`, `make`, `romans`, `ps`, `sync`). `uname -a` printed `Unix V6 1.3.1 TI-990/12 990/12`. The bitstream predates the `eia.v` fix above; input was typed one character every 20 ms, so nothing was typed ahead. A first try after the card was put back and btn0 pressed stayed silent after the BIOS's `Boot 1` line. After a JTAG reload, the same steps booted, so this looks like a card start-up problem after reinsertion (cause not found; the README's SPI-mode note doesn't apply to a 4-bit-only history).


### 17.25 The 990/10 personality, and the 10A build back at 120 MHz (2026-12-16)

Personality code 2 (the 990/10: EIA console at CRU >0000 level 6, CPU ID >0000; §10.4) now also has the 990/10 instruction set. V6 Unix built for the 990/10 runs on it in sim990, on the RTL and on the board. The work is Claude's; nothing here is a new user decision.

| File | Change |
|---|---|
| `rtl/core.v` | Input `isa10` (`tms99k_top` and `tb_core` drive it with `pers == 2`): set B (BIND, DIVS, MPYS, LST, LWP; Asm Ref §3.5.3, the 10A, /12 and S300 only) takes the illegal-opcode error, as sim990 gates it with `model < 11`. The 990/12 states (`core12.vh`) moved under the state case's `default`, inside `if (ISA12 != 0)` |
| `rtl/mapper.v` | Parameter `PHYS` (default 1; the tops pass `ISA12`): map code 3 (a physical address, SLSP) exists only with `PHYS` = 1 |
| `sw/core/t_10ill.asm` (new) | MODEL 10: each set-B instruction, STPC and LIM trap with error >2000 and the saved PC on the next instruction; STST, STWP, MPY and DIV still work |
| `sim/core_diff.py`, `sim/rtl_expect.py` | `MODEL 10` runs the RTL at personality 2 (`+pers=2`), `MODEL 12` at 1 |
| `tools/setup-toolchain.sh` | `--v6` also builds the /10 image: a separate copy of the tree and a separate compiler and library install (`~/ti990/cc99-10`), since the runtime library depends on the model (`crt/idiv.s` uses DIVS and `libc/syscall/seek.s` MPYS when `EIS` = 1, which it is for the 10A and /12). Writes `~/ti990/v6/v6unix10.dsk`, `unix10.map` and `v6-10-min.cfg` |
| `board/cmoda7/build.tcl` | The x12 step accepts codes 0, 1 and 2 (`PERS_OK` = >07). After routing, a build that misses timing gets one `phys_opt_design -directive AggressiveExplore` pass |
| `sim/Makefile` | `tb_top_x12` accepts codes 0–2; new target `top-bios10` (BIOS keys CR `1` `2` CR CR `B`, the /10 image) |

**The 10A build at 120 MHz.** Retimed for this step as §17.23 asked, the normal build (`ISA12` = 0) missed 120 MHz by 0.534 ns at 7,820 LUTs, against 5,393 before the /12 work. As plain case items, the /12 states stayed in the netlist: synthesis can't tell that the state register never takes their values. Under the constant test they go: 5,389 LUTs after synthesis, slack −0.237 ns. The worst path then ran from the map file select through the mapper's map code 3 into memsys's overlay decode (`rovl`); `PHYS` = 0 took it to −0.019 ns on one path, and the post-route pass to **+0.155 ns** (5,387 LUTs, 3,062 registers; the core 2,287 LUTs). The x12 build at 80 MHz with codes 0–2: **+0.620 ns**, 10,218 LUTs (49%), 4,060 registers.

Results:

- **`t_10ill`** matches `sim990 -m 10` (74 instructions) at both SRAM speeds. Running it at personality 0 instead makes it differ.
- **sim990 reference:** `v6unix10.dsk` under `sim990 -m 10` with `boot10a` passes all nine steps of `v6smoke.py`.
- **RTL, M4 with `--pers 2`** (Verilator, fast SRAM): PASS, 94,361,115 instructions in 3,172,019,393 cycles. The run boots, logs in, checks `ls`, `date`, `cc` and `hello`, then `make` builds `hello` and `romans` and `romans` prints `2014 + 3 = 2017`; `ps` and `sync` end it.
- **Regression:** all passes. Lint is clean, also with `ISA12` = 1. The 10 unit tests pass. The 24 sim990 tests match in Icarus and Verilator, each at both SRAM speeds (96), and the 14 RTL-only tests pass in the same four ways (56). M2 privtest passes (Icarus and Verilator), M3 passes, and so do the `sdimg` checks and `top`. The 4 BIOS tests pass. `top-date`, `top-bios`, `top-bios12` and `top-bios10` each boot V6 to `Year:` over the pins.
- **Board, 80 MHz x12 bitstream over JTAG:** the /10 image written to its own card with `tools/sdimg.py`; entry 1 set to the 990/10 in the BIOS (not saved) and booted. The BIOS lists `990/10A  990/12   990/10`. The date answers and a 62-character line were sent each in one burst, typed ahead: all arrived (the `eia.v` fix of §17.24 on the board). All nine smoke steps passed; `uname -a` printed `Unix V6 1.3.1 TI-990 990/10`.
- **Board, 120 MHz 10A bitstream over JTAG**, on the 10A card: the same steps pass, `uname -a` printed `Unix V6 1.3.1 TI-990/10A 990/10A`. `make` printed nothing at first because `hello` and `romans` were already built on that card; after touching the sources it rebuilt both. At the user's request it was then written to the configuration flash (`build.sh flash 120`, verified), replacing the 2026-12-15 120 MHz build, and the board started from it to `Year:` (decision 62: the flash holds the normal build; decision 65: not the BIOS build).
- **The silent boots of §17.24:** not reproduced. The later silences today had other causes: a card holding an image for another personality (each image prints only on its own personality's console), and a card write that went to a file named `/dev/sdX` instead of the card (LED 2 then blinks slowly: card started, no valid volume header).

### 17.26 990/12 floating point (2026-12-16)

The 23 floating-point instructions of decision 66 (AR CIR SR MR DR LR STR CRI NEGR CRE CER; AD CID SD MD DD LD STD CDI NEGD CDE CED; XIT as a no-op), under the same `ISA12` parameter. Rules in §6.8; differences from sim990 in §13.4.

- **Files:** `rtl/fpu.v` (new: the sequential IBM-hex unit, 74 clocks at most, for double divide); `rtl/core.v` and `rtl/core12.vh` (decode `X_FPS`/`X_FPR`, states `S_FP1`–`S_FP4`; the state register is now 8 bits); `tb/unit/tb_fpu.v` and `sim/fpvec.c` (vectors from sim990's own `ibmfloat.c`); `sw/core/t_12flt.asm` (arithmetic) and `sw/core/t_12fcv.asm` (conversions and addressing modes), both compared with sim990; `sw/rtl/t_x12flt.asm` (RTL only: the Asm Ref status rules where sim990 differs).
- **Unit test:** `tb_fpu` passes 80,011 vectors with 0 errors (one run of 800,011 also gave 0). Mutations checked to fail: no guard digit (472 errors), no divisor scaling (3,803), wrong negate (2,474), the old single/double status bug (850).
- **Regression:** all passes. Lint is clean. The 11 unit tests pass. The 26 sim990 tests match in Icarus and Verilator at both SRAM speeds (104), and the 15 RTL-only tests pass the same four ways (60). M2 and M3 pass, as do `top` and the 4 BIOS tests; `top-bios`, `top-bios12` and `top-bios10` boot V6 to `Year:` over the pins.
- **Board, 80 MHz x12:** timing met, worst setup slack +0.563 ns, 12,470 LUTs (60 %). Loaded over JTAG with the /12 card; entry 1 set to the 990/12 (not saved). V6 passes the smoke steps, and `uname -a` prints `TI-990/12`. V6 doesn't use floating point (its assembler has no floating-point mnemonics and its C compiler's float code is an unfinished PDP-11 port), so the board run shows only that nothing else broke.

### 17.27 The 99115A personality, first part (2026-12-16)

Personality code 4 (decision 69) on the /12 logic: rules in §6.9; open points (how 99115A software loads map files, the Macrostore) in `tomorrow.md`.

- **Files:** `rtl/core.v` (input `isa99`; `mid99` from the DM's MID list; the 99000 LDS/LDD with `ldmap`, the other of map files 0 and 1, in place of map file 2; LREX without NMI; CR and MM decode, states `S_CR1`, `S_MM1`); `rtl/core12.vh` (second-word checks for AM SM SLAM SRAM TMB TCMB TSMB; the decision 70 conversion status; CR and MM on the multiple-precision engine); `rtl/tms99k_top.v`, `tb/tb_core.v`, `sim/Makefile`, `board/cmoda7/build.tcl` (`PERS_OK` = >17 in the x12 step and the testbench); `sim/core_diff.py`, `sim/rtl_expect.py` (`* MODEL 99115A`: asm990 `-m 12`, `+pers=4`); `sim/bios_rtl.py` (the refused boot entry is now code 5, reserved, since the testbench accepts code 4); `sw/rtl/t_99dec.asm` (MID traps and saved PCs, bad second words, AM SLAM TMB XIT LREX, FP status, LDD, LDS in user mode) and `sw/rtl/t_99crmm.asm` (CR's status in all sign cases and on overflow, MM's products, status and mode-3 steps). Both are written from the data manual; sim990 has no 99000 model.
- **Checks:** run as the 990/12, `t_99dec` fails (LREX takes the NMI and the program never ends); with CR's overflow rule taken out, `t_99crmm` fails on the overflow case.
- **Regression:** all passes. Lint is clean. The 11 unit tests pass. The 26 sim990 tests match in Icarus and Verilator at both SRAM speeds (104), and the 17 RTL-only tests pass the same four ways (68). M2 and M3 pass, as do `top` and the 4 BIOS tests; `top-bios`, `top-bios12` and `top-bios10` boot V6 to `Year:` over the pins.
- **Board, 80 MHz x12:** timing met, worst setup slack +0.269 ns, 12,730 LUTs (61 %). Not loaded: nothing runs on code 4 yet.

### 17.28 Map-chip registers for the 99115A (2026-12-16)

Decision 71: 99115A software loads map files through the 10A map-chip registers at parallel CRU >9F80–>9FFE, with the 99000's bit-parallel LDCR and STCR. Rules in §8.6.

- **Files:** `rtl/core.v` (bit-parallel I/O when R12 bit 0 is 1: one byte or word transfer, CNT 3 and 11 step R12; states `S_PIO1`, `S_PIO2`; the map-chip window decoded as `pio_map`; outputs `ml_dw`, input `ml_rdata`; user-mode LDCR in >9C00–>FFFE is PRIVOP); `rtl/mapper.v` (input `dw_we`: one limit or bias word written straight into a map file); `rtl/tms99k_top.v`, `tb/tb_core.v` (wiring; the mapper's read port serves STCR); `sw/rtl/t_99map.asm` (loads files 0 and 1 with `LDCR *R1+,11`, reads them back with STCR CNT 10 and 11, maps through them with LDD, LDS, LDD and LDS together and a register source, and checks user-mode LDCR at >9F80 traps with PRIVOP).
- **Check:** with `ldmap` forced to map file 2 (the 990 rule), `t_99map` fails on the first mapped read.
- **Regression:** all passes. Lint is clean. The 11 unit tests pass. The 26 sim990 tests match at both SRAM speeds in Icarus and Verilator. The 18 RTL-only tests pass in Icarus and Verilator at both speeds. M2, M3, `top` and the 4 BIOS tests pass; `top-bios`, `top-bios12` and `top-bios10` boot V6 to `Year:` over the pins.
- **Board, 80 MHz x12:** timing met, worst setup slack +0.701 ns, 13,216 LUTs (64 %). Not loaded.

### 17.29 The 99115A's XOP and trap status (2026-12-16)

Under code 4, XOP with ST11 = 0 clears ST7–ST11 (the 990 clears ST7 and ST8), and interrupts and traps keep ST6 and clear ST7–ST11 (the 990 rule, as sim990, clears ST6 and keeps ST9); DM §4.3, §10.5.4, Table 15. XOP with ST11 = 1 already took the level-2 ILLOP trap (§6.3), as a MID does on the 99000 with Macrostore off. Decision 73 (the MID mode and mapper as setup fields under code 4) recorded; the fields come next.

- **Files:** `rtl/core.v` (the two status rules, under `x99_on`); `sw/rtl/t_99xop.asm` (XOP with ST11 = 1: saved PC, saved ST, ILLOP, no XOP vector taken; the status inside an XOP routine and inside the trap handler); `tb/unit/tb_mapper.v` (ties off `dw_we`, left unconnected in §17.28, which iverilog warned about).
- **Check:** run as the 990/12, `t_99xop` fails on both status words.
- **Regression:** all passes: lint, the 11 unit tests, the 26 sim990 tests at both speeds in Icarus and Verilator, the 19 RTL-only tests the same four ways, M2, M3, `top`, the 4 BIOS tests, and V6 to `Year:` in `top-bios`, `top-bios12` and `top-bios10`.

### 17.30 The 99115A setup fields (2026-12-16)

Decision 73's setup fields at CRU >7F40 (§6.9, §10.4): the MID mode and the mapper, pending and active like the device map, in effect under code 4 only. Mapper "none" works; the Macrostore-first MID mode and the 99000-style mapper are stored and act as baseline and the 10A mapper until they exist.

- **Files:** `rtl/crusys.v` (the field, `s99_map` out, 0 under other codes); `rtl/mapper.v` (input `nomap`: mapping stays off); `rtl/tms99k_top.v`, `tb/tb_core.v`, `tb/unit/tb_mapper.v` (wiring); `sw/rtl/t_99set.asm` (under the 10A: the field holds what is written, choosing code 4 loads 0, mapper none set; LREX; under code 4: the field and code read back, and LDD with mapping on writes logical >0300).
- **Check:** with `nomap` tied to 0, `t_99set` fails on the LDD write.
- **Regression:** all passes: lint, the 11 unit tests, the 26 sim990 tests at both speeds in Icarus and Verilator, the 20 RTL-only tests the same four ways, M2, M3, `top`, the 4 BIOS tests, and V6 to `Year:` in `top-bios`, `top-bios12` and `top-bios10`.
- **Board, 80 MHz x12:** timing met, worst setup slack +0.340 ns, 13,223 LUTs (64 %). Loaded over JTAG: the BIOS boots the 990/10A and V6 runs (login, `cc`, `ps`).

### 17.31 The 99115A setup fields in the BIOS; the board test (2026-12-16)

The BIOS entries carry decision 73's setup fields, and a 99115A test program runs on the board.

- **BIOS (`bios/bios.asm`):** bytes 24–27 of the settings record hold each entry's 99115A setup value. Editing a code 4 entry asks for the MID mode (0–1), the mapper (0–3) and the options as one hex number (decisions 83, 85: 1 PROT, 2 IDS, 4 LDI, 8 MSV, 10 RST; byte bits 4–7, and bit 3 for RST); the list shows them when not 0, in hex; the boot writes the value to CRU >7F40 with the code (LDCR 9: bits 0–2 pending, the options at once, bit 3 the lock as 0, bit 8 from the byte's bit 3, so an entry without options turns them off). Records saved before these bytes existed hold 0 there, the defaults.
- **Simulation:** a new BIOS scenario `x99` in `sim/bios_rtl.py` makes entry 1 a 99115A entry with mapper "none" and boots it: the list and the boot line are checked, and the run ends with code 4 and setup value 4 active (`tb_core` now prints the active code and setup value at the end). With the LDCR to >7F40 taken out of the BIOS, `x99` fails ("(4, 0), want (4, 4)").
- **Board test (`sw/board/t99board.asm`):** a boot ROM for the `t99` build step (`board/cmoda7/build.sh`: the x12 build with this program as the boot ROM, in `build/<MHz>mhz_t99/`). The BIOS boots it as a code 4 entry. It runs 17 checks and prints each on the console, then PASS or FAIL: metaregister and error register, the MID trap (ILLOP, saved PC), XOP with ST11 set (a MID) and clear (its status rule), AM, MM, CIR/AR/CRI, CR, and an LDD write whose result depends on the mapper field (>CAFE at logical >0300 with mapper "none", >0000 with the 10A mapper). On `tb_core` under code 4 all 17 pass.
- **Regression:** all passes: lint, the 11 unit tests, the 26 sim990 tests at both speeds (the SRAM-wait run once timed out in sim990 and passed when rerun), the RTL-only tests in Icarus and Verilator, M2, M3, `top`, the 5 BIOS tests, and V6 to `Year:` in `top-bios`, `top-bios12` and `top-bios10`.
- **Board, 80 MHz t99:** timing met, worst setup slack +0.543 ns, 13,342 LUTs (64 %). Loaded over JTAG twice (a hard reset between): the BIOS entry edited in setup and booted without saving, so the flash is unchanged. With mapper "none" (setup >0004) all 17 checks pass and LDD gives >CAFE; with the 10A mapper (setup >0000) all 17 pass and LDD gives >0000.

### 17.32 The 99115A platform: the disk on the CRU, boot sources (2026-12-16)

Decisions 74 and 75 (§6.9): under code 4 the >F800 window is gone, the disk controller's registers are parallel CRU words at >9F40–>9F4E, its buffer address is 24 bits, and the BIOS loads the boot entry's device into RAM before the hand-over. `docs/disk-programming.md` is the programmer's guide to the controller in both placements.

- **Files:**
  - `rtl/mapper.v`: input `nowin`, no TPCS window.
  - `rtl/memsys.v`: input `nodev`, no device page; the boot ROM's read-only copy at >1FF000; a 24-bit `x_pa`, where bits 23–21 not 0 mean no memory.
  - `rtl/disk.v`: input `a24`, W6 bits 7–0 as address bits 23–16.
  - `rtl/crusys.v`: the disk's registers at bit addresses >4FA0–>4FA7 under code 4, through a new `dq_*` port and state `C_DSK`.
  - `rtl/tms99k_top.v`, `tb/tb_core.v`: `c4` = `ISA12` and code 4; the disk's register port takes memsys or crusys.
  - Unit testbenches: the new ports.
  - `sim/rtl_expect.py`: `ROMRAM` (implied by `MODEL 99115A`) and `DISK`.
  - `sw/rtl/t_99dsk.asm` (new); `sw/rtl/t_99set.asm` (`ROMRAM`).
  - `bios/bios.asm`: devices 2 and 3; `LOAD4`, `DSKRD`.
  - `sw/board/hello99.asm`: an example boot image.
  - `sim/bios_rtl.py`: scenarios `x99` (now the boot ROM), `x99d`, `x99f`, `x99n`.
- **t_99dsk:** W7 after reset; a 32-byte read through LDCR with count 11; the same read with W6 = >0820, which stores nothing and completes; W6 read back; a byte read (left byte) and an ignored byte write; interrupt 13 with the handler's acknowledge; >F800 and >F80E as RAM, the controller untouched; error register 0.
- **BIOS scenarios:**
  - `x99`: the boot ROM copied, then boot10a entered from RAM under code 4.
  - `x99d`: hello99 from sectors 0–1 of a disk image prints its line, past the first sector.
  - `x99f`: the same from the flash model with mapper field 1.
  - `x99n`: a disk with no image is refused, and nothing else boots.
- **Mutation checks** (each fails as it should):
  - the window kept under code 4: `t_99dsk`, `x99d`, `x99f`;
  - `a24` tied to 0: `t_99dsk`;
  - the CRU decode moved: `t_99dsk`;
  - a BIOS that loads only the first sector: `x99d`.
  - `x99` can't see the window mutation, since the ROM in RAM and the ROM are the same.
- **Regression (2026-12-16):** all suites pass: check, core, core-waits, rtl-tests, m2, m3, vl, vl-tests, top, bios-tests (8 PASS), and V6 to "Year:" through the BIOS in top-bios, top-bios12 and top-bios10.
- **Board:** the x12 build (80 MHz, slack +0.381 ns) and the `h99` build, which is x12 with `sw/board/hello99r.asm` as its boot ROM (`build.sh 80 h99`; slack +0.204 ns). The BIOS entry was set to 99115A, boot ROM, MID 0 and mapper 0, then booted without saving. The ROM printed its line, and read W7 >A100 then >C000 around a store registers command through the CRU. The command's DMA gave the SD card's geometry (>1560 >2600 >2B2F: 38 sectors of 144 words, 5 heads, 815 cylinders).

### 17.33 The sdbus buffer's registered read (2026-12-16)

Claude's change, asked for by the user after the T20 synthesis (`docs/resource-usage.md`). The sector buffer `dbuf` (144 × 16) had a combinational read for the data engine, besides the block port's registered one. A part with no LUT RAM (the Trion T20) then needs a second copy of the buffer in flip-flops. Now there is one registered read port: in S_RDEL and the new state S_RDQ it reads the block port's word, else the data engine's. The engine moves only on card-clock edges, at least two clocks apart, so the word is ready in time. The block port takes one more clock per word.

- **Efinity (T20):** sdbus went from 3,602 LUT4 and 2,874 FFs to 1,442 and 571. The 10A build needs at least 8,502 LEs (43 %), the x12 22,048 (112 %).
- **Vivado (x12, 80 MHz):** sdbus went from 912 LUTs (132 LUT RAM) to 750, with the buffer in an 18 Kbit block RAM; slack +0.758 ns.
- **Tests:** check (tb_sdbus), top, top-bios, top-bios12, top-bios10, vl, vl-tests, bios-tests and sdimg pass.
- **Board:** the x12 bitstream booted V6 on the 10A from the SD card. It logged in, ran `cc` and `romans`, and wrote with `sync`.

### 17.34 One adder for the multiple-precision engine (2026-12-16)

Claude's change, asked for by the user after the cost table (`docs/resource-usage.md`). AM, SM and the negations in BDC (0 - source) and DBC (0 - result) had three 128-bit adders; one unit now computes `x + (y ^ inv) + inv`: AM mbb + mba; SM mbb + ~mba + 1, whose carry out is C (no borrow); BDC 0 + ~mba + 1; DBC 0 + ~mbb + 1. DBC's times-ten-plus-digit (`m_dec`) stays separate.

- **Efinity (T20, x12):** 22,048 to 21,552 LEs (258 fewer adder cells).
- **Tests:** check, core and core-waits (t_12mp and t_12bdc against sim990), rtl-tests, vl, vl-tests, top-bios12 (V6 990/12 to "Year:") pass.
- **Mutation check:** SM's carry inverted makes t_12mp differ from sim990 at its first SM.

### 17.35 Build option: no FPU (2026-12-16)

Asked for by the user, for a T20 image; the design is Claude's. Parameter `FPU` on `core`, `tms99k_top`, `tb_core` and the Cmod A7 wrapper, default 1. With `FPU = 0` and `ISA12 = 1`:

- The FPU module is not built (`g_fpu` tests `FPU` as well as `ISA12`).
- AR..STD (format 6), CRI..CED (format 7) and the 99115A's CR decode as illegal and take the illegal-opcode trap, the saved PC at the word after the opcode. On the 99115A this is what a 99105A does with them (MID). XIT, which needs no FPU, stays a no-op.
- Everything else is as with the FPU. The V6 990/12 kernel and its C compiler use no floating point.
- Builds: `board/cmoda7/build.sh <MHZ> x12nf`; `tools/efx_synth.sh <dir> x12nf`. Tests: `make rtl-nofpu` runs `sw/rtl/nofpu/t_nofp12.asm` (990/12) and `t_nofp99.asm` (99115A) on `tb_core` with `FPU = 0`; on the FPU build both fail, as they should. `make lint` covers `FPU = 0`.
- **Efinity (T20):** x12nf needs at least 18,211 LEs (92 %), against 21,552 for x12 with the FPU.
- **Vivado (Cmod A7, 80 MHz, before §17.36):** x12nf 10,652 LUTs, 4,109 FFs, 3 RAM tiles, slack +0.063 ns; core 7,611 LUTs. On the board, V6 on the 990/12 (personality 1, set in BIOS setup without saving) boots and passes login, ls, date, cc, make, romans, ps and sync.

### 17.36 Multiple-precision word step

Claude's design, to cut the multiple-precision engine for the T20. AM, SM, ANDM, ORM, XORM, SWPM's comparison, and the BDC (0 - source) and DBC (0 - destination) negations run as eight 16-bit steps (state `S_MW`, then `S_MW2`) from the least significant word, with `mba` and `mbb` rotating right by a word each step. The step keeps a carry (`mcy`, set to 1 at the start for SM and the negations), whether any result word is non-zero (`mnz`; for SWPM, whether any word differs) and an unsigned greater-than (`mgt`). The eighth step has the top words and sets the status: L> from `mnz`, A> from `mnz` and the result's sign, EQ from `!mnz`; C and OV for AM and SM from the top word; SWPM's L> from `mgt` and A> from a signed comparison of the top words. Fields are left-aligned in the 128-bit registers, so the words below a short field are zero and do not change the result.

- The 128-bit adder, logic operations, comparisons and zero tests are gone. Each instruction takes 8 more clocks (decision 68: function first; decision 47: timing is not cycle-exact).
- Test: `sw/core/t_12mw.asm` (sim990-compared): carries and borrows through 16-byte fields, odd-address fields that cross words, overflow, zero results and results non-zero only in the low word, SWPM unsigned against signed, equal 16-byte fields. Mutations (no carry between words; SWPM's running comparison ignored) make it differ.
- Regression: check, core, core-waits, rtl-tests, rtl-nofpu, vl, vl-tests and top-bios12 pass.
- **Efinity (T20):** x12 19,351 LUT4 + 1,641 ADD = 20,992 LEs (106 %); x12nf 15,868 + 1,276 = 17,144 (87 %).
- **Vivado (x12, 80 MHz):** 11,683 LUTs (13,100 before), 4,648 FFs, slack +0.538 ns; core 8,666 LUTs.
- **Vivado (80 MHz, after §17.36):** x12nf 9,915 LUTs, 4,106 FFs, 3 RAM tiles, slack +0.877 ns; core 6,900 LUTs. V6 on the 990/12 boots on the board from this build, and it is the build in the configuration flash (decision 76).

### 17.37 BDC one digit per clock

Claude's design, for the T20. BDC's double dabble used to add 3 to each of the 39 digits of `mbcd` in parallel for every source bit. Now each source bit takes 39 digit steps (counter `mk`, cleared in `S_MOP`): the low digit gets its add-3, its bits 2–0 with the carry from the digit below (the source bit for the first step) rotate in at the top, and its bit 3 (`mcy`) carries to the next step. After 39 steps the digits are back in place, shifted left by one bit. A 16-byte field takes about 5,000 clocks (decision 68; decision 47).

- Tests: `t_12bdc`, `t_12mw`, `t_12mp` match sim990; `t_x12dif`, `t_99dec` pass. With the digit carry dropped, `t_12bdc` differs.
- **Efinity (T20):** x12 19,066 LUT4 + 1,639 ADD = 20,705 LEs; x12nf 15,780 + 1,278 = 17,058.

### 17.38 Macrostore (decision 77)

The 99000 Macrostore model of DM §7.3, as §6.10 describes it.
- **Files:**
  - `rtl/crusys.v`: the RAM (`MS_AW`, built when `PERS_OK` accepts code 4), one port shared by the core and the load port at >7F00/>7F20; `ms_on` = code 4 with MID mode 1.
  - `rtl/core.v`, `rtl/core12.vh`: the `ms` state, the Macrostore map code (`MAP_MS`) on the memory call, the base-register split (mask >77CC), entry states `S_MSE0`–`S_MSE7`, EVAD states `S_EV*`, the RTWP forms, SBO/SBZ, the LDS/LDD flags and the first LDS/LDD address.
  - `rtl/tms99k_top.v`, `tb/tb_core.v`: the `mst_*` wires.
- **Claude's choices:** a table word of >0000 gives the baseline trap; a MID inside Macrostore leaves as >0382; TB does nothing; writing R3 does not change the long-distance flags; R4 is not touched by EVAD; the load port ignores writes other than 16 bits, and a byte read gives the left byte; the RAM keeps its contents over restarts.
- **Tests:** `sw/rtl/t_99ms.asm` passes. With the base-register mask changed (>778C, >77CE), EVAD's EQ inverted, >0382 not setting ILLOP, or SBZ ignoring EQ, it fails.
- **Resources:** Efinity x12 20,871 LUT4 + 1,670 ADD = 22,541 LEs (+1,836); x12nf 17,854 + 1,309 = 19,163 (+2,105). Vivado x12nf at 80 MHz: 10,646 LUTs (+731), 4,265 FFs, 5 BRAM tiles (+2 for the RAM), slack +0.904 ns; core 7,528 LUTs, crusys 681.
- Regression: check, core, core-waits, rtl-tests, rtl-nofpu, m2, m3, vl, vl-tests, top, top-bios, top-bios12, top-bios10, bios-tests pass.

### 17.39 Macrostore in the boot image (decision 78)

A 99115A boot image may carry a Macrostore section: magic >9916, header words 5 and 6 its Macrostore address and length in words, the words after the image's own (format in `disk-programming.md` §8, Claude's design). The BIOS loads image and section together from the SD card or the flash, then sends the section through the load port with mapping on and LDS through map file 2 (the identity), so a section at >F800 and up reads correctly.
- **Files:** `bios/bios.asm` (HCHK: the magic and the lengths; MSLD: the copy), `sw/board/hello99ms.asm` (example and test image), `sim/bios_rtl.py` (scenarios `x99m` from the SD card, `x99mf` from the flash).
- **Tests:** the 10 BIOS scenarios pass. With MSLD skipped, `x99m` prints "Macrostore FAIL".

### 17.40 Block volumes (decision 80)

The disk controller's block mode for 99115A disks, as §11.2 describes it: a volume header with sector length 512 makes the volume a block volume, numbered by the 32-bit W2:W3, 512 bytes a block, no geometry checks.
- **Files:** `rtl/disk.v` (`bm`, `blk`, `lastw`), `rtl/sdbus.v` (256-word buffer; `g_blk`, `full`), `rtl/sdspi.v` (`g_blk`, `dlen`), `rtl/tms99k_top.v`, `tb/tb_core.v`, `tb/models/blkimg.v` (512-byte sectors), `tb/models/sdcard.v` and `sdcard4.v` (`blkvol`), `tb/unit/tb_sdbus.v`, `tb/unit/tb_sdspi.v`, `sim/mkdisk.py` (model `BLK`), `sw/rtl/t_99blk.asm`.
- Legacy (288) volumes are unchanged; the regression's V6 boots and the sim990-compared disk tests check that.

### 17.41 The boot-image tool

`tools/bootimg.py` (Claude's design) makes 99115A boot images (§6.9; `disk-programming.md` §8) from asm990 source or absolute objects, checks them with the BIOS's rules, and places them: into a sim990 disk image file (a new block volume, a new legacy volume of a `sim/mkdisk.py` model, or an existing image) or into a file for the configuration flash at >3C0000. `board/cmoda7/build.sh flashimg` writes such a file with `flash.tcl -data`, which erases only the sectors the file covers. `tools/sdimg.py` now takes block volumes too.
- **Tests:** `sim/bootimg_test.py` (`make bootimg`); `sim/sdimg_test.py` adds a block-volume round trip; `sim/bios_rtl.py` builds its images and disks with the tool, and its 11 scenarios pass on them.
- **Not yet run:** `build.sh flashimg` on the board (a flash write, left until needed).

### 17.42 The TIM99610 mapper (decision 81)

Mapper setting 1 under code 4 is now a faithful TIM99610 (§8.7; `docs/mapper99.md`): 16 page registers on the CRU at >9F80–>9F9E, mapping only when PSEL is low, pass-through otherwise, no protection, no instruction/data split. Files: `rtl/mapper.v`, `rtl/core.v`, `rtl/tms99k_top.v`, `tb/tb_core.v`, `tb/unit/tb_mapper.v`, `sw/rtl/t_99p610.asm`. Later modes for protection and instruction/data separation are noted in `mapper99.md` section 6.

On the board (2026-12-17): `sw/board/p610board.asm` is `t_99p610` as a boot image that prints its results; booted from a block volume with a 99115A entry, mapper 1, on the x12nf 80 MHz build (slack +0.600 ns), it printed `TIM99610: 0000 0013 0013 1111 CAFE 2222 CAFE 8182 5555 OK`. The same image runs in `sim/bios_rtl.py` as scenario `x99p`.

### 17.43 CPU ID and Macrostore lock (decision 82)

Under code 4 the error register's CPU ID bits read >0003 (§10.1), and >7F40 bit 3 is the Macrostore lock (§6.10, §10.4). Files: `rtl/crusys.v`; the test `sw/rtl/t_99lock.asm` (CPU ID in both codes; the lock sets at once, ignores SBZ, survives the code change and the restart, drops a load-port write and still steps the address). The tests that read the whole error register under code 4 now expect >0003 in bits 0–3 (`t_99dec`, `t_99dsk`, `t_99map`, `t_99ms`, `t_99xop`, `nofpu/t_nofp99`, the BIOS scenarios). Mutation: without the lock's write gate, `t_99lock` fails.

### 17.44 Long-distance flags in Macrostore

The R3 item of `tomorrow.md` is closed without a change of behaviour: the user kept the DM's model (R3 a copy, writes ignored; §6.10). Its test, `sw/rtl/t_99ldf.asm` (code 4, MID mode 1, the TIM99610 with page 7 at frame >013), found a bug: `core.v` cleared LDS/LDD at the end of the first instruction in Macrostore, so a routine's later accesses through R6 and R8 (R7 and R12) were not long distance and >0384 had nothing left to carry. The flags now hold while the core is in Macrostore. The test checks R3 at entry and after a write, an access through R8 later in the routine, >0380 clearing the flags, >0384 keeping LDS for the next main-memory MOV, and >0384 after an R3 write that would mean LDS and LDD setting nothing. It fails without the fix.

### 17.45 TIM99610 protection and instruction/data separation (decision 83)

Mapper setting 1 gains three options at >7F40 bits 4–6 (§8.7, §10.4): PROT (per-page not-valid and write-protect bits, a mapping error on a violation, fault registers at >9FC0 and >9FC2), IDS (a second register set at >9FA0–>9FBE for instruction fetches and immediates) and LDI (LDS/LDD operands to that set). Files: `rtl/mapper.v`, `rtl/crusys.v`, `rtl/core.v`, `rtl/tms99k_top.v`, `tb/tb_core.v`, `tb/unit/tb_mapper.v`, `sw/rtl/t_99prot.asm`. The test checks: register bits 0–1 hidden with the options off; user-mode faults on a read of a not-valid page, a write to a protected page (whose read is allowed; the write not done) and a fetch from a not-valid page, each with error bit 11, the saved PC and the fault registers; a user program running at >3000 from the instruction set while reading its data at >3000 from the data set; LDS with LDI off and on, and LDD with LDI writing the instruction set's frame; the plain 610 again with the options off. Mutations: with the instruction set never selected, with no fault, or with `m_ldx` held at 0, `t_99prot` fails. Restartable faults and the mapped supervisor followed (decision 85, §17.46).

On the board (2026-12-17): `sw/board/protboard.asm` is `t_99prot` as a boot image that prints its 34 results; booted from a block volume with a 99115A entry, MID 0, mapper 1, on the x12nf 80 MHz build (WNS +0.687 ns), it printed all 34 as expected and `OK`. The same image runs in `sim/bios_rtl.py` as scenario `x99q`.

### 17.46 Restartable faults and the mapped supervisor (decision 85)

>7F40 bit 7 (MSV) adds the TIM99610's supervisor set at >9FE0–>9FFE (§8.7) and bit 8 (RST) makes mapping errors restartable under code 4 (§8.8); the BIOS sets both per entry with the other options. Files: `rtl/mapper.v`, `rtl/crusys.v`, `rtl/core.v`, `rtl/core12.vh`, `rtl/tms99k_top.v`, `tb/tb_core.v`, `tb/unit/tb_mapper.v`, `sw/rtl/t_99rst.asm`, `sw/rtl/t_99rst0.asm`, `bios/bios.asm`, `sim/bios_rtl.py`. `tb_mapper` checks the supervisor set: unmapped with MSV off, mapped with it on, vector fetches passed through, PROT's faults with status >0200, readback and writes kept apart from the fault registers. `t_99rst` (PROT on, a level-2 handler that maps the faulting page and returns with RTWP): a user `MOV *R1+,*R2+` to a write-protected page restarts at the MOV with R1 and R2 as before, then completes; a supervisor `LDS; MOV *R3+,R4` from a not-valid user page restarts at the LDS; a user fetch from a not-valid page restarts at the fetch address; with RST off the same MOV gives the 990 handling (PC past it, registers incremented, the MOV skipped); the supervisor set maps a supervisor read while MSV is on. BIOS scenario x99d enters options hex 11 (PROT and RST) and checks them in the list and in crusys. Mutations: with no restart, no undo log, the restart at the instruction instead of its LDS prefix, or no supervisor set, `t_99rst` fails. `t_99rst0` does the same with the 10A mapper (setting 0): a user `MOV *R1+,*R2+` past map file 1's limits restarts at the MOV with R1 and R2 as before, the handler raises the limit, and the rerun completes; without RST it fails.

The MID development example (2026-12-17; `docs/mid-development.md`, `sw/board/middev.asm`, BIOS scenario `x99v`) runs a CRC-16 instruction as a level-2 routine under MID mode 0 and then, after LOAD, from Macrostore under MID mode 1, and checks RST and MSV behind the BIOS. All 21 checks pass in simulation and on the board (x12nf, 80 MHz, worst setup slack +0.470 ns; LOAD pressed by hand).

### 17.47 The 99110A's floating point, bit for bit (decisions 88, 89, 90)

2026-12-18. `sim/fp99rom.py` runs the 99110A's Macrostore ROM on the core (MID mode, the ROM loaded into Macrostore) and compares its results with the core's own instructions; `--model` compares `sim/fp99model.py` instead. The model gave 0 differences with the ROM in 66,000 cases. Decision 88 added `rtl/fpu99.v`, a second unit built from the model. Claude then merged it into `fpu.v` (input `rom`, one unit, no output multiplexers), which saved 445 LEs on the T35. Decision 89 removed the path after Claude misread the user's wish; decision 90 restored it in the merged form, with MR's multiply cut from 56 steps to 24 and DR's correction to 16. The core sends AR SR MR DR CRI CRE LR STR NEGR CR to `fpu` with `rom` set under code 4 (`fp_rom`, `fp_rop` in `core.v`; C and OV from it except for LR STR NEGR; CRI stores R0–R1; CR's status in `S_CR1` is the `rom` path's). Tests: `tb_fpu99` (27,000 vectors from `sim/fp99vec.py`, in `make unit`, now on `fpu` with `rom` = 1; 270,000 by hand), 0 errors; `tb_fpu` unchanged, 80,011, 0 errors; `fp99rom.py` with the hardware path: 0 differences. The case generator gained values with a zero fraction but a sign or exponent, and with a zero high word; they found the LR STR NEGR and CR status differences.

The board build goes back to x12, with the FPU (decision 88); x12nf stays a build step.

The board check (2026-12-18; Claude's design): `sw/board/fp99brd.asm`, a 99115A boot image for an entry with MID mode 1 and mapper 2, carries the ROM and 1,200 cases (`sw/board/fp99brd.inc`, written by `sim/fp99brd.py`). It loads the ROM into Macrostore itself, runs each case natively and through the ROM, compares the nine result words and prints the first eight that differ, the counts and OK or FAIL. BIOS scenario `x99fp` (` 141\r12\rB`): `cases 04B0  differ 0000`, OK; on the board with `fpu99.v` (decision 88) the same. `tools/bootimg.py make` and `bios_rtl.py` pass the source's directory to asm990 with `-I`, for COPY files beside it; `bios_rtl.py` runs only the scenarios named on its command line, if any.

### 17.48 The x12 build at 100 MHz (Claude's design)

2026-12-18, at the user's request ("Do A, B and C and try the 100MHz build"). The routed 80 MHz x12 build of decision 90 had 1,063 paths over 10 ns, worst −2.36 ns: the core's decode into the FPU's first state (599 paths), the interrupt request into the core's next state and memory request, the FPU's 990/12 add, and some of the core's decode and memory paths. Three changes:

- **A. FPU launch stage** (`fpu.v`): the ports are now `start_i op_i rom_i dbl_i a_i b_i`; with `start_i` they are taken into registers, and the operation begins on the next clock. One clock more per floating-point instruction.
- **B. The FPU's add in two states:** P_ADD registers the sum or difference (`aw`), its sign and the equal-magnitude case; P_ADD2 normalizes. One clock more per AR SR AD SD.
- **C. The interrupt request registered** (`core.v`): `irq_lvl` and `irq_pend` from the interrupt controller are registered before the selection, so a new request is seen a clock later (decision 47). The mask in ST and the error register's request (`err_irq`) stay live, so LIMI and RTWP take effect at once and the S_ERRW wait still covers errors. An instruction that writes the CRU (flag `f_cw`) also goes through S_ERRW, so a request it clears is gone by the boundary.

Tests: `tb_fpu` 80,011 and `tb_fpu99` 27,000 vectors, 0 errors; `fp99rom.py` 12,000 cases, 0 differences; the full regression passes. Vivado, `build.sh 100 x12`: 15,098 LUTs, worst setup slack +0.018 ns (`sn` to `state`), hold +0.042 ns. On the board over JTAG: `fp99brd`, 1,200 cases, 0 differences; V6 990/12 boots and runs. The other decode and memory paths (option D) were not changed; the margin at 100 MHz is small.
