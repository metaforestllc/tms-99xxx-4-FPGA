# External bus: signals, semantics and timing

The module's contract with platforms. Status 2026-12-10. Decisions are cited by number from `design-decision-log.md`; anything not cited as a decision is Claude's proposal.

Decisions this rests on: 16 (non-multiplexed), 17 (no TILINE), 24 (bit-field CRU inside), 25 (ALATCH), 26 (CLKOUT), 32 (99000 bus semantics outside), 33 (bus-status lines), 34 (no external Macrostore), 36–37 (address width, 990 mapping default), 38 (no timeout), 39 (decoupled bus interface, HOLD), 40 (interrupt pass-through), 42 (BIOS boot, no probing), 43 (64-pin module, USB, power; R/W, RD and WE/IOCLK all kept; no /APP; no clock input), 72 (pinout: the 99105A's layout, demultiplexed), 79 (PSEL as on the 99000).

Main source: TMS99105A data manual §3 (local bus), §4 (interrupts), §5 (I/O), Table 2 (bus status codes), Table 13 (pins). Its timing figures don't survive OCR; edge placements marked "to check" need the figures read from the scan.

## 1. Pin allocation (64 pins)

| Group | Signals | Pins | 99105A equivalent |
|---|---|---|---|
| Data | D0–D15, bidirectional. **D0 = serial CRU in, D15 = serial CRU out** during serial I/O cycles | 16 | AD0–AD15 in the data phase (A0/D0/IN, PSEL/D15/OUT) |
| Address | word address lines, TI numbering (MSB first): A0–A14 and the extension EA1–EA8; see §2 | 23 | A0–A14 in the address phase |
| Cycle control | ALATCH, RD, WE/IOCLK, R/W, MEM, BST1, BST2, BST3 | 8 | same |
| Handshake | READY (in), HOLD (in) | 2 | same |
| Paging, clock | PSEL (decision 79), CLKOUT | 2 | PSEL (on AD15 in the address phase), CLKOUT |
| Interrupts | INTREQ, IC0–IC3 (in) | 5 | same |
| Reset, load | RESET, NMI/LOAD (in) | 2 | RESET, NMI |
| Power | +5 V (jumper to USB VBUS), +3.3 V aux out | 2 | Vcc |
| Ground | pins 6 and 57 | 2 | Vss (pins 6 and 33) |
| HOLDA | HOLDA (out) | 1 | HOLDA status code only |
| Spare | pin 60 | 1 | — |
| **Total** | | **64** | |

Not present (decisions 43, 34): XTAL1/CLKIN, XTAL2, /APP.

- **HOLDA: status code and a dedicated pin** (user, 2026-12-10). On the 99000, hold acknowledge is only the HOLDA *bus status code* (§3.4.3): BST1–3 and R/W driven high, then floated, for external logic to latch; the module does the same. It also has a **HOLDA output pin**, driven for the whole hold, because the platform needs a steady signal to switch its address and control buffers inbound so the module can watch the bus (decision 45); a latched status code from lines that then float is a poor buffer-direction control.
- **The 99000 bus is word-addressed.** A0–A14 carry a 15-bit word address; bytes are selected inside the processor (byte writes are read-modify-write). So a 24-bit (16 MB) physical byte space needs **23 word-address lines**, and the 990's 21-bit space 20.

### Pin numbering: the 99105A's layout, demultiplexed (decision 72)

The module's pinout follows the TMS99105A's 40-pin layout (DM Figure 31), with the multiplexed address/data bus split in two (decision 72, replacing decision 44's TMS9900 layout). The rule: the 99105A's control, interrupt, status, clock and power pins keep their order at the two top corners of the package (pins 1–15 and 55–64 here, 1–15 and 31–40 there). The 99105A's AD bus runs from pin 16 down the left side and up the right side to pin 31; here the data bus takes the left side from pin 16 and the address bus the right side, ending with A14 next to PSEL as on the 99105A (A14/D14 at 30, PSEL/D15 at 31). Pin 1 is at the top left; pins 32 and 33 are at the bottom.

```
               +-----------\_/-----------+
  WE/IOCLK   1 |                         | 64  MEM
        RD   2 |                         | 63  BST1
     RESET   3 |                         | 62  BST2
     HOLDA   4 |                         | 61  BST3
      HOLD   5 |                         | 60  spare
       GND   6 |                         | 59  +3.3V out
     READY   7 |                         | 58  CLKOUT
    INTREQ   8 |                         | 57  GND
  NMI/LOAD   9 |                         | 56  ALATCH
       IC0  10 |                         | 55  PSEL
       IC1  11 |                         | 54  A14
       IC2  12 |                         | 53  A13
       IC3  13 |                         | 52  A12
       R/W  14 |                         | 51  A11
       +5V  15 |                         | 50  A10
        D0  16 |                         | 49  A9
        D1  17 |                         | 48  A8
        D2  18 |                         | 47  A7
        D3  19 |                         | 46  A6
        D4  20 |                         | 45  A5
        D5  21 |                         | 44  A4
        D6  22 |                         | 43  A3
        D7  23 |                         | 42  A2
        D8  24 |                         | 41  A1
        D9  25 |                         | 40  A0
       D10  26 |                         | 39  EA1
       D11  27 |                         | 38  EA2
       D12  28 |                         | 37  EA3
       D13  29 |                         | 36  EA4
       D14  30 |                         | 35  EA5
       D15  31 |                         | 34  EA6
       EA8  32 |                         | 33  EA7
               +-------------------------+
                top view, pin 1 top left
```

The same, with the 99105A pin each takes (— where the 99105A has none):

| Pin | Module | 99105A pin | Pin | Module | 99105A pin |
|---|---|---|---|---|---|
| 1 | WE/IOCLK | 1 | 64 | MEM | 40 |
| 2 | RD | 2 | 63 | BST1 | 39 |
| 3 | RESET | 3 | 62 | BST2 | 38 |
| 4 | HOLDA | 4 (/APP) | 61 | BST3 | 37 |
| 5 | HOLD | 5 | 60 | spare | 36 (XTAL1/CLKIN) |
| 6 | GND | 6 (Vss) | 59 | +3.3V out | 35 (XTAL2) |
| 7 | READY | 7 | 58 | CLKOUT | 34 |
| 8 | INTREQ | 8 | 57 | GND | 33 (Vss) |
| 9 | NMI/LOAD | 9 | 56 | ALATCH | 32 |
| 10 | IC0 | 10 | 55 | PSEL | 31 (PSEL/D15/OUT) |
| 11 | IC1 | 11 | 54 | A14 | 30 (A14/D14) |
| 12 | IC2 | 12 | 53 | A13 | 29 (A13/D13) |
| 13 | IC3 | 13 | 52 | A12 | 28 (A12/D12) |
| 14 | R/W | 14 | 51 | A11 | 27 (A11/D11) |
| 15 | +5V | 15 (Vcc) | 50 | A10 | 26 (A10/D10) |
| 16 | D0 | 16 (A0/D0/IN) | 49 | A9 | 25 (A9/D9) |
| 17 | D1 | 17 (A1/D1) | 48 | A8 | 24 (A8/D8) |
| 18 | D2 | 18 (A2/D2) | 47 | A7 | 23 (A7/D7) |
| 19 | D3 | 19 (A3/D3) | 46 | A6 | 22 (A6/D6) |
| 20 | D4 | 20 (A4/D4) | 45 | A5 | 21 (A5/D5) |
| 21 | D5 | 21 (A5/D5) | 44 | A4 | 20 (A4/D4) |
| 22 | D6 | 22 (A6/D6) | 43 | A3 | 19 (A3/D3) |
| 23 | D7 | 23 (A7/D7) | 42 | A2 | 18 (A2/D2) |
| 24 | D8 | 24 (A8/D8) | 41 | A1 | 17 (A1/D1) |
| 25 | D9 | 25 (A9/D9) | 40 | A0 | 16 (A0/D0/IN) |
| 26 | D10 | 26 (A10/D10) | 39 | EA1 | — |
| 27 | D11 | 27 (A11/D11) | 38 | EA2 | — |
| 28 | D12 | 28 (A12/D12) | 37 | EA3 | — |
| 29 | D13 | 29 (A13/D13) | 36 | EA4 | — |
| 30 | D14 | 30 (A14/D14) | 35 | EA5 | — |
| 31 | D15 | 31 (PSEL/D15/OUT) | 34 | EA6 | — |
| 32 | EA8 | — | 33 | EA7 | — |

HOLDA (pin 4) is an output driven for the whole hold; /APP is not present (decision 34). Pin 60 is reserved, no connect. EA8 is the address MSB, A14 the word-address LSB. +5 V has a jumper to USB VBUS.

- **Address lines** run in one sequence around the bottom of the package: EA8 (pin 32, the most significant), EA7 (33) up to EA1 (39), then A0 (40) up to A14 (54). EA1 is the next bit above A0. A build using only the 990's 2 MB space drives EA6–EA8 low.
- **Data lines** D0–D15 are on pins 16–31, the pins of the 99105A's AD0–AD4 and the left half of its bus; D0 keeps the 99105A's AD0 pin (16).
- **Serial CRU data** stays where the 99105A carries it: input on D0, output on D15 (A0/D0/IN and PSEL/D15/OUT there). PSEL has its own pin, as the address phase no longer shares D15.
- **Power and ground** keep the 99105A's pins: +5 V at 15 (Vcc), ground at 6 and 57 (the 99105A's Vss at 6 and 33, the second next to CLKOUT). The pins freed by the missing clock inputs carry the +3.3 V aux output (59, XTAL2's place) and a spare (60, XTAL1/CLKIN's place, where a clock input could go if a later build wants one). /APP's pin carries HOLDA, next to HOLD.
- **A 99105A platform** maps pin for pin on the control side: a board's control, interrupt and status wiring keeps its order. The bus side differs, since the platform no longer needs address latches: it takes A0–A14 and D0–D15 from separate pins, and ALATCH remains for latching the status lines or for 99000 hardware that expects it.
- **Not socket-compatible:** a 99105A socket has 40 pins, and in a TMS9900 socket the 9900's supplies would land on signal pins (−5 V on pin 1, WE/IOCLK here; +12 V on pin 27, D11 here), so a 9900 board must never be powered with the module in its socket.

## 2. Address lines

- Physical **byte** address width is a build parameter (decision 36); the pins carry the **word** address, bits 0–22 in TI order for 16 MB. Default mapping is the 990 mapper, 21-bit space (decision 37): the top lines stay low unless a mapper option is in use.
- **CRU cycles** put the 15-bit CRU bit address on the low 15 word-address lines, as A0–A14 did on the 99000 (address MSB = 0: serial half; 1: parallel half). In 990 personalities, external CRU devices see 12-bit addresses (decision 32); the upper bits are driven low.
- **PSEL** (decision 79): as the 99000 documents it (DM §3.2.3, §4, §5, §7.3, B.3), in every personality and with any mapper setting. On memory cycles it is the complement of ST8. It is forced high for RTWP, XOP, all interrupts (the vector fetches) and all I/O cycles. LST changes it when it changes ST8. During the source (LDS) or destination (LDD) operand access of the instruction after LDS/LDD it is inverted, unless that operand is register direct. Macrostore accesses don't reach the bus (decision 34); if a debug empty cycle shows one, PSEL is the complement of ST8, inverted for an SOP or DOP access while the matching LDS or LDD is active. Kept as its own pin so 99000-style banking and the TIM99610 mapper's MM input work as on the original.
- 990-platform ROM location >1FFC00 is the top of the 21-bit space in every build (decision 37).

## 3. Bus semantics (decision 32)

The external bus always behaves like a 99000 bus, in every personality, with three deliberate departures:
1. **Not multiplexed** (decision 16): address and data have their own pins and both stay valid for the whole cycle.
2. **No empty external cycles:** internal work (ALU cycles, Macrostore, WP/ST updates, MID) never appears on the bus. External READY therefore never stretches internal work, which removes the 99000's READY pitfall (§3.3: internal cycles could be wait-stated).
3. **ALATCH marks only real transactions** (decision 25).

Everything inside a real transaction follows the 99000.

### Cycle types

| Cycle | MEM | Strobe | Data | Minimum length |
|---|---|---|---|---|
| Memory read | low | RD | D0–D15 in | 1 machine state |
| Memory write | low | WE/IOCLK | D0–D15 out | 1 machine state |
| Serial I/O read (TB, each STCR bit) | high | RD | D0 (IN) | 2 machine states |
| Serial I/O write (SBO, SBZ, each LDCR bit) | high | WE/IOCLK | D15 (OUT) | 2 machine states |
| Parallel I/O byte/word | high | RD or WE/IOCLK | D0–D7 or D0–D15 | 2 machine states |

Minimum lengths are the 99000's (§3.1: memory and non-I/O cycles at least one machine state, I/O cycles at least two). One machine state = one CLKOUT period.

- **Serial CRU fields:** the bus interface turns one internal LDCR/STCR transaction into N one-bit I/O cycles at consecutive addresses, lowest bit first, each with its own ALATCH, address and strobe (decisions 24, 32). TMS9901/9902/9903 and 74LS259/251 attach directly.
- **R/W** is valid from the start of every cycle to its end: high for reads, low for writes, for memory and I/O alike (§3.1); it is the early direction indication for platform data buffers. **RD and WE/IOCLK** are the strobes (decision 43: all three kept; at our bus speed, early direction from R/W gives platform buffers and decoders more time).
- **Platform ROM, memory and I/O** are all ordinary cycles; nothing on the bus is special to booting (decision 42).

### Bus status codes (decision 33)

MEM and BST1–BST3 are valid from ALATCH to the end of every cycle (§3.4), as on the 99000 (Table 2):

- Memory cycles (MEM low): IAQ (instruction fetch), IOP (immediate/second word/symbolic address), SOP, SOPL (source operand with the MPILCK interlock, for ABS/TSMB/TCMB), DOP, WS (workspace-register access), INTA (vector fetch for interrupts, XOP, NMI and reset), GM (general memory).
- I/O cycles: IO.
- Hold: HOLDA (see §1).
- Reset: RESET code while the RESET input is held (§3.2.5: with HOLD and RESET both low at power-up, RESET is output before HOLDA, allowing DMA loading of memory after power-up).
- **Internal-only codes** AUMS, AUMSL, WP, ST, MID: never on the bus, except with the debug empty-cycle flag (proposal in the decision log). An empty debug cycle is recognised as on the 99000: one of these codes with RD and WE/IOCLK both inactive.
- **MPILCK and HOLD (decision 46):** the interlocked read-modify-write of ABS, TSMB and TCMB (SOPL read … write-back) is **never broken by HOLD**. The module defers the hold acknowledge until the write-back (or the decision that no write is needed) is complete, in every personality. Because the internal AUMSL cycle doesn't appear on our bus, the SOP write is the bus cycle right after SOPL, and SOPL's own meaning (lock through the next bus cycle) covers it (see §4, Fig. 17). This matches the 990, where the CPU asserted TLHOLD- for the whole ABS operation so no other master could get at the location (990/10 HW Ref §3, TILINE Hold; Asm Ref: ABS, TSMB and TCMB keep control of memory). It is stricter than the 99000, which does honour HOLD during MPILCK by replacing the code with HOLDA (§3.4.4), so 99000 DMA hardware had to avoid asserting HOLD while it saw MPILCK; such hardware still works unchanged here.

Platforms use the codes to split instruction and data memory, steer vector fetches (INTA), protect workspaces, or watch the bus.

## 4. Timing

Read from the 99105A manual's timing figures (uploaded as project files, 2026-12-11): memory write (Fig. 10), memory read (Fig. 11), DMA hold (Fig. 15), wait states (Figs. 16 and 25), interlock (Fig. 17), interrupt sequence (Fig. 18), reset (Fig. 19), NMI (Fig. 20), I/O input and output (Figs. 23 and 24), attached-processor interface (Fig. 30A/B). Where a statement is ours rather than the 99000's, it says "proposal".

### Clocks

- **No clock input** (decision 43): an oscillator on the module drives the core clock. **CLKOUT** (decision 26) is the bus clock, an integer division of the core clock in the same clock domain (decision 39). Proposal: core clock = 4 × CLKOUT, giving four quarter-phases Q1–Q4 per machine state, the same ratio as the 99000's crystal to CLKOUT (Table 13: CLKOUT is ¼ of the oscillator).
- CLKOUT is free-running, including idle and reset ("CLKOUT remains the system clock throughout", Fig. 30A note 6). Its frequency is a build and settings choice, much faster than a real 99105A's is expected.
- **Real-time clock** is divided from the core clock (decision 41), not from CLKOUT, so changing the bus speed doesn't change the line-clock rate.

### The machine state (from Figs. 10, 11, 16)

One machine state is one CLKOUT period. On the 99000 a state begins in the middle of CLKOUT's low phase, so with four quarter-phases:

| Quarter | CLKOUT | What happens |
|---|---|---|
| Q1 | low | New cycle starts: address, PSEL, MEM, BST1–3 and R/W change at the start of Q1; **ALATCH high** |
| (Q1→Q2) | **rising edge** | ALATCH falls |
| Q2–Q3 | high | Strobe active: **RD low** (read) or **WE/IOCLK low** (write); write data driven from Q2 |
| (Q3→Q4) | **falling edge** | **READY sampled; read data captured** (read data must be valid at this edge, Fig. 11 note 3); strobe goes inactive here unless a wait state follows |
| Q4 | low | Strobe inactive; address, control and write data held until the next cycle's Q1 |

- **Wait states (Figs. 10, 11, 16):** READY is sampled at every CLKOUT falling edge of the cycle. If it is low, a whole machine state is added and the strobe stays active through it; the cycle ends at the first falling edge where READY is high. Any number of wait states (decision 38). READY is a synchronous input: the platform must meet setup and hold to the CLKOUT falling edge, as on the 99000 (no synchroniser, which would add a state of latency).
- **Memory cycles** are one machine state minimum (Fig. 10 write, Fig. 11 read). On the 99000 the A/D bus carried the address in Q1 and data from Q2; on our non-multiplexed bus the address stays on the address pins for the whole cycle, and the data pins carry only data.
- **I/O cycles** are two machine states minimum (Figs. 23–25):
  - ALATCH in Q1 of the first state; MEM high; PSEL high; address valid for both states.
  - **Input:** RD low from Q2 of the first state to the CLKOUT falling edge of the second; the bit (serial half, on D0/IN) or byte/word (parallel half) must be valid at that second falling edge.
  - **Output:** the bit (D15/OUT) or byte/word is valid from Q2 of the first state; **WE/IOCLK pulses low only in Q2–Q3 of the second state**.
  - READY is first sampled at the second state's falling edge (Fig. 25); low adds a state.
  - **Serial fields:** LDCR/STCR of N bits are N back-to-back I/O cycles, each with its own ALATCH, address and strobe, no idle state between (Figs. 23–24, "multiple bits").
- **R/W** changes at the start of the cycle and holds for the whole cycle, for memory and I/O alike.

Because the module's outputs are registered on core-clock edges, its own skew is small and repeatable; the platform's buffers dominate the timing budget.

### Interlocked read-modify-write (Fig. 17; decision 46)

- On the 99000, ABS, TSMB and TCMB put out SOPL (read), AUMSL (internal ALU cycle), SOP (write); "the SOPL or AUMSL code indicates that the lock is in effect through the next bus cycle". With a register (Ts = 0) source the sequence is WS–AUMS–WS and there is no interlock.
- **On our bus** the AUMSL cycle is internal and doesn't appear, so the SOP write is the very next bus cycle after SOPL. SOPL's own meaning ("lock through the next bus cycle") then covers the write exactly; nothing extra has to be held on the status lines. Platform interlock logic written for the 99000 works unchanged.
- The write must be the next external cycle: not posted behind other writes, not reordered, and no HOLD granted between (decision 46).

### HOLD (decisions 39, 43)

- HOLD is sampled once per CLKOUT period (Fig. 15 note 1). Proposal: treat it as asynchronous and synchronise it in the module; the extra latency only delays the start of a hold.
- Granted only between external transactions, never inside a cycle held by READY, and never inside an MPILCK interlock (decision 46).
- **What the 99000 does (Fig. 15):** the current cycle finishes; in the first hold state BST1–3 and R/W are driven high (the HOLDA code, with MEM high) and then floated; MEM, RD and WE are driven high and then floated; the data bus is floated as is; **ALATCH is driven high late in that first hold state and then floated**. From then on, pull-ups hold every control and status line high, so the bus keeps showing the HOLDA code, and ALATCH is left high, keeping any shared address latches open for the new master. When HOLD is sampled inactive, all outputs become active again at the start of the next state (Fig. 15 note 4).
- **What the module adds:** the **HOLDA pin** (pin 4) as a steady direction control for the platform's buffers (decision 45).
- **Order (rule: the FPGA's lines always switch first,** user, 2026-12-10, so the external buffers never drive a line the FPGA still drives):
  - **Entering hold:** first hold state as on the 99000 (above). All the FPGA's address, data, status and control outputs, ALATCH included, are floated by the end of that state. **The HOLDA pin then asserts on the CLKOUT rising edge in the following state** (proposal), at least one quarter-state after the last FPGA output has floated. The user's earlier description had HOLDA asserting as ALATCH falls on the CLKOUT rising edge; Fig. 15 shows ALATCH rising and then floating in the hold state rather than falling, so the edge above is the proposal that keeps the FPGA-first rule. To confirm.
  - **Leaving hold:** the HOLDA pin deasserts first, on a CLKOUT rising edge, turning the platform's buffers back outward; the FPGA re-enables its outputs at least one CLKOUT period later (proposal; could be a setting for slow buffers), at the start of a state.
  - Platform requirement: its buffers' enable and disable times must fit inside those gaps.
- **ALATCH and other masters:** because ALATCH ends high and floating, another master (a second module, a 99000, a DMA controller that produces ALATCH) can drive it; the module's first ALATCH pulse after the hold announces that it has the bus back.
- The core keeps running from internal memory during HOLD (decision 39). Whether an external master can reach internal RAM through the second port is still open.
- If READY is low when HOLD is released, the hold is extended until READY goes high (§3.2.5).

### Snooping during HOLD (decision 45; mechanism is a proposal)

While the bus is held, the module's address, data and control pins are inputs, and it watches every transaction the external master makes.

**What it reacts to:**
- **Writes that hit something the module has cached:** the workspace cache (decision 39 notes; 990/12-style, write-back), any instruction cache or prefetch queue, and posted writes. A snooped write to a cached address **invalidates** (or updates) that entry.
- **Accesses to the module's own resources:** if the address falls in the slave window (decision 39 open item: internal RAM, MID RAM, block-move registers), the module **responds**: drives the data bus on a read, takes the data on a write, and drives READY to stretch the cycle while it does. Off after hard reset; enabled by setting.

**Keeping it simple (proposal):**
- **Flush before granting HOLDA:** write back dirty workspace registers and drain the posted-write buffer before the HOLDA code goes out. Then memory is always current while the bus is held, and the external master's reads never need data from the module's cache. Snooping only has to invalidate on writes; the module never has to step in on a read of memory (which would fight the memory device for the data bus).
- **Physical tags:** snooped addresses are physical, so cache tags are physical addresses (after the mapper), not logical ones.
- **What to watch:** MEM, the address lines, and the RD and WE/IOCLK strobes, sampled on the strobe's rising edge. A master that drives ALATCH and the status lines (another 99000-style master) gives extra information, but a simple DMA device may drive neither, so the snoop doesn't depend on them.
- **Address width:** a DMA device may drive only some address lines; the undriven ones float to the platform's pull-up/pull-down level. The platform has to tell the module (setting) which lines its masters drive, or the snoop compares only those.

**Platform requirement:** the platform's bus drivers (decision 43) must turn around during hold so the module can see the bus, using the **HOLDA pin** as the direction control for the address and control buffers: address, MEM and the strobes inbound to the module, data in whichever direction the external transaction runs. With one-way address and control buffers, snooping and the slave window can't work, and the module must instead flush and invalidate its caches completely around each hold (proposed as a setting for such platforms).

### Interrupts, NMI and reset (Figs. 18–20)

All three are sampled on the **CLKOUT falling edge** on the 99000. Proposal: synchronise them in the module (they are asynchronous to the platform's logic in practice); the extra latency is a state or two.

- **INTREQ and IC0–IC3 (Fig. 18):** first sampled during the IAQ (instruction fetch) cycle; if the following cycle has wait states, sampling continues until one clock before its end, and only the last sample counts. INTREQ is not sampled during the first instruction fetch after an interrupt context switch. The level code must be held with INTREQ until the processor has taken the interrupt; devices keep requesting until software clears them (level-sensitive). **Proposal for our core:** sample INTREQ and IC0–IC3 together at each instruction boundary; require the platform to hold them stable for at least two CLKOUT periods; merge with internal sources by priority (decision 40). The 99000's bus sequence for taking the interrupt (ST, INTA for WP, INTA for PC, WP, WS for the saves) appears on our bus only as its real memory cycles: the two INTA vector fetches and the WS stores.
- **NMI/LOAD (Fig. 20):** always sampled, but acknowledged only after the IAQ cycle; the prefetched instruction is discarded. **Edge-like:** once an NMI context switch has started, NMI can stay low indefinitely without causing another; it must go high and be sampled high at least once before it can trigger again. The trap vector is at >FFFC and the interrupt mask is cleared. Same rule for us.
- **RESET (Fig. 19):** sampled at every CLKOUT falling edge; must be low for **at least three samples**. The processor stops at the end of the current bus cycle; WE/IOCLK, RD and MEM are forced high and R/W low (bus floating); the RESET status code is output; the reset context switch starts **two CLKOUT cycles after RESET is sampled high**. **Our module:** the same minimum width and the same two-clock delay; drive the RESET code steadily on the status lines with ALATCH low (no empty cycles; proposal: one ALATCH pulse on entering reset so a platform can latch the code, as for HOLDA); RESET takes the module to the 990/10A personality and boot stage 0 (decisions 19, 42). With HOLD also low during reset, the RESET code is output before the HOLDA code, letting a platform DMA-load memory after power-up (§3.2.5); the module keeps that.

### Attached-processor interface (Fig. 30A/B), for reference

Not implemented (decision 34, no /APP). On the 99000: on a MID opcode the processor outputs MID, samples /APP while READY holds the state; if an attached processor is present, the processor stores the old PC, WP and ST into a new workspace (ST, INTA, WP, WS cycles), then enters hold; the attached processor drives the bus and can change the stored WP, PC and ST in memory; to hand back it asserts HOLD and releases /APP, and the processor leaves hold and fetches the updated WP, PC and ST. An attached processor that fetches instructions for chained operations can also use /APP as a **breakpoint request** (Fig. 30B note 4).

Possible reuse (ideas only, not proposals yet):
- **Debug unit as an internal attached processor:** halting the core by this protocol leaves the context in memory where the debugger (or the laptop front panel over USB) can read and change it, then resume. The same handshake, entirely inside the FPGA.
- **Spare pin 60 as an external breakpoint/halt request,** in the spirit of /APP's breakpoint use, for platform debug hardware.

## 4a. Sidecar SRAM (decision 49)

An optional SRAM on the module board, on the FPGA side of the external bus pins.

- **Wiring:** the SRAM's address and data pins are the external bus's own address and data lines; its output and write enables are the bus's RD and WE/IOCLK; **its chip select is the one extra FPGA pin**. The 99000 bus is word-wide with no byte enables (byte writes are read-modify-write inside the core), so a ×16 SRAM needs no byte-select pins. A 256K × 16 (512 KB) part uses the low 18 word-address lines.
- **Chip-select decode:** a combinational block in the FPGA compares the address pins with the sidecar's address range and drives CS. It reads the pins whether the FPGA is driving them or they are inputs, so:
  - when the module is bus master, its own cycles in the range select the SRAM;
  - **during HOLD, an external master's cycles in the range select it too,** with no core involvement: a direct DMA path into module RAM (part of the slave window, decision 39).
  - **CS is gated with MEM** (user, 2026-12-11: required, to put the SRAM in the correct address domain), so I/O and other non-memory cycles never select it.
- **Its cycles are ordinary external bus cycles** (ALATCH, status, strobes, READY), in an address range the platform must leave undecoded.
- **The address select is a metaregister setting** (user, 2026-12-11): it defaults to where 990 software expects RAM (proposal: physical >000000 upward, so a platform with no RAM of its own still runs 990 software) and can be remapped to suit the user's platform. The BIOS settings record (decision 42) can store the user's choice.
- **Timing:** zero wait states are expected for a fast SRAM close to the FPGA; the module can insert its own wait states for the sidecar range (setting) without platform READY logic. The SRAM sees the loading of the connector and the platform's buffer inputs.
- **Given up:** the core can't run from the sidecar SRAM during a HOLD, since the bus belongs to the external master. Code that must keep running then lives in internal block RAM.
- **Optional:** a build or board without the SRAM leaves the CS pin unused. On larger FPGA packages the SRAM is preferred on its own dedicated bus for performance (build parameter); the decode and settings stay the same, only the pins differ.
- **Snoop:** cache tags already cover physical addresses (decision 45), so an external master's writes into the sidecar SRAM invalidate cached copies like any other memory.

## 5. Memory map seen from the bus

- Low memory from physical >000000 is platform RAM (990 software keeps its vectors and kernel there). V6 needs at least 512 KB.
- **990 personalities:** logical >F800–>FFFF under map 0 (physical >1FF800–>1FFFFF) is internal: the TPCS device window, the resident 990-style loader/panel block at >FC00–>FFFF (decision 42); no bus cycles there, unless a platform ROM at the top is the boot entry and the overlay is off.
- **99000 personalities:** a clean 64K plus mapper options; the TPCS window isn't decoded (decision 30's clean 64K stands); a platform ROM at >000000 if the boot order names it.
- **Internal disk controller:** memory or CRU placement, privileged or not, by setting (decision 31). TPCS >F800 in the 990 personalities; the parallel CRU words at >9F40–>9F4E, privileged, under the 99115A (decision 74; `disk-programming.md`). As an internal device it takes whole CRU fields in one transaction; it never appears on the bus.
- Everything else is platform-defined.

## 6. Background findings kept for reference

- **The 99000 puts empty cycles on its bus** (§3.1–3.3, §7.2.4.1, Table 19): every machine cycle starts with ALATCH and a status code, including internal ALU cycles, on-chip Macrostore accesses (AUMS/AUMSL with RD and WE inactive), WP, ST and MID cycles. ALATCH on a 99000 therefore says nothing about whether data moves; on our bus it does.
- **9900-style CRU on the 99000:** the serial half of I/O space (address MSB = 0) is bit-serial, one cycle per bit, two machine states minimum; the parallel half (MSB = 1) moves a byte or word per cycle (§5.2–5.4). Software never depended on the bit sequencing; hardware like the 9901/9902/74LS259 does.
- **R/W on the 99000** is an early predictor of whether the data buffers will float, for both memory and non-memory cycles (§3.1).

## 7. Open

- Electrical numbers (setup and hold to CLKOUT, output delays) per build, once CLKOUT rates are known; the figures give the edges, not nanoseconds.
- HOLDA pin assertion edge (proposal above vs the earlier "as ALATCH falls").
- External-master access to internal memory: targets, window address, reset default (decision 39 open item); snoop details: which caches exist, invalidate vs update, how a platform declares its masters' address width (decision 45).
- CLKOUT range per build; core-clock ratio (4 proposed).
- Debug empty-cycle flag: stall vs best effort (decision log).
- Interrupt level-code polarity and encoding per the 99105A §4 (to check).
