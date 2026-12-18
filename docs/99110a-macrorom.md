# The TMS99110A Macrostore ROM

`macrorom.bin` is the 99110A's on-chip Macrostore ROM (MROM): 1 KB at Macrostore >0800–>0BFF, big-endian words. `macrorom.txt` is a disassembly of it (512 words; the two agree word for word). The user added both on 2026-12-16. The disassembler knew only 9900 mnemonics, so the 99000 instructions appear as `DATA` words; the table below names them.

The readings below are **Claude's reading of the code** (2026-12-16), checked where marked against the TMS99105A/TMS99110A Preliminary Data Manual (November 1982, `docs/TMS99105A_and_TMS99110A_16-Bit_Microprocessors_Preliminary_Data_Manual_Nov82-text.pdf`, also added by the user on 2026-12-16; "DM" below). Appendix B of the DM describes the 99110A's additions. It matters for the 99115A personality (decision 69): the 99115A is to do in hardware what this ROM does in Macrostore.

## 99000 instructions the disassembly shows as DATA

| Word | Instruction | Where |
|---|---|---|
| >001C, >001D + second word | SRAM, SLAM (shift multiple precision) | the fraction shifts throughout |
| >0029, >002A + second word | SM, AM (subtract, add multiple precision) | the 48-bit fraction add and subtract |
| >0101, >0102, >0105 | EVAD (evaluate address, Macrostore only) | operand addresses for CR, MM and format 6 |
| >0165 + >0BBE | BIND @>0BBE(R5) | the jump table |
| >0382, >0384 | Macrostore-only RTWP forms | MID pass-on, LDS/LDD return |

## Entry points

The entry table at >0800–>0812 has ten words. Six send their opcodes straight on to >0BE0; four have handlers.

| Entry | Goes to | Handles (from what the handler tests in R5, the opcode) |
|---|---|---|
| 3 (>0806) | >0B1C | CR (>0301) and MM (>0302); anything above >0302 is passed on |
| 4 (>0808) | >0B6E | format 7 at >0C00–>0C3F: CRI >0C00, NEGR >0C02, CRE >0C04, CER >0C06 by jump table; XIT >0C0E/>0C0F returns at once (no-op); the rest, including the 990/12's double forms CDI, NEGD, CDE and CED, are passed on |
| 5 (>080A) | >0B80 | format 6 at >0C40–>0DFF: AR, CIR, SR, MR, DR, LR, STR by jump table |
| 7 (>080E) | >0AF6 | LDS and LDD in the 99000 form (opcode & >F83F = 0, so R0 as the operand) |
| others | >0BE0 | passed on: if Macrostore >1000 holds >AAAA, branch to >1002 (external Macrostore); otherwise the >0382 return, a MID trap in main memory |

The jump table at >0BBE is indexed by the op field: CRI >09CE, NEGR >08E4, CRE >09D2, CER >0A86, AR >081E, CIR >0A80, SR >0814, MR >08F4, DR >0946, LR >08D2, STR >08D8.

So the 99110A adds, beyond the 99105A: the 11 single-precision instructions with the 990/12's encodings, CR, MM, LDS/LDD (99000 form) and XIT. It has no double-precision arithmetic. DM Table B.1 lists the same set (without XIT): "12 single precision floating point instructions, 2 memory mapper control instructions and a 32 X 32 signed integer multiply" (B.4.3 calls MM's product unsigned).

## The FPA and operands

- The FPA is the caller's R0–R1, read and written through R13 (`MOV *R13,R0`, `MOV R0,*R13`), as on the 990/12.
- Format 6 operands: EVAD; a mode-3 operand is incremented by 4, or by 2 for CIR (one integer word). This is the same as the 990/12 rule in spec §6.8.
- CR and MM are two-word instructions. The second word holds a source field in bits 10–15 (mask >003F) and a destination field in bits 4–9 (mask >0FC0), like a format 1 pair. Mode-3 increments are 4 for the source; for the destination, 4 for CR and 8 for MM.
- **CR** (compare reals): source minus destination through the AR/SR path (>0830), with no store. It sets L>, A> and EQ.
- **MM** (Multiply Multiple, DM B.4.3): not floating point. A 32 × 32 integer multiply: (SA,SA+2) × (DA,DA+2) → DA … DA+6, a 64-bit product, "unsigned integer" in B.4.3. The ROM builds it from four MPYs and AM-style adds (>0900–>091C) and stores the four words through `*R7+`. Status (DM Table B.3): L> and A> cleared, EQ if the product is 0, C and OV cleared. The DM's B.1 text calls it signed; B.4.3 and the ROM (MPY is unsigned) say unsigned.

## Status: differs from the 990/12 Asm Ref

Every handler first clears L>, A>, EQ, C and OV in the caller's ST (`ANDI R15,>07FF`), then sets bits.

| Instructions | 99110A MROM | 990/12 (Asm Ref; spec §6.8, as built) | sim990 |
|---|---|---|---|
| CRI, CRE | C and OV set together only when the value is out of range (DM Table B.3 agrees: "If real source cannot be represented") (`ORI R15,>1800`, >097C); in range C = 0 | C = 1 always (Asm Ref 3-74, 3-75: "Status bit 3 is set to one"); OV on overflow | as the MROM |
| CIR, CER | C = 1 always (`ORI R15,>1000`, >0A86), OV = 0 (DM Table B.3: C "Set unconditionally", OV "Cleared unconditionally") | C and OV reset | C and OV unchanged |
| LR, STR, NEGR | C and OV kept from before (`ANDI R2,>1800` of the old ST), L>, A>, EQ set | only L>, A>, EQ change | same |
| AR, SR, MR, DR | overflow C and OV (>097C); underflow OV only (`ORI R15,>0800`, >09B0) | the same | the same |
| CR | L> if the difference is not 0, A> if (SA) > (DA), EQ if equal; C and OV cleared (DM Table B.3) | — | — |
| MM | L>, A>, C, OV cleared; EQ if the product is 0 (DM Table B.3) | — | — |

The 99110A sets C on the conversions to real, and the 990/12 manual sets it on the conversions to integer; the ROM and DM Table B.3 agree with each other. The 990/12 personality keeps the Asm Ref rule (the authority order in `CLAUDE.md`). The 99115A personality follows the MROM and Table B.3 (decision 70), so the FPU's status output takes the personality into account.

## Still to check

- Rounding and normalization: **checked 2026-12-17** (below, "The ROM against the FPU").

- The exact opcode range each entry covers, in the DM's Macrostore section (§7.3.1).
- The LDS/LDD handler's privilege test (`CZC @>0B1A,R15` tests ST bit 7, >0100) and its `>0384` return.

## The ROM against the FPU (2026-12-17)

`sim/fp99rom.py` runs this ROM on the RTL as the reference for the 99115A's floating point (Claude's harness). `sw/rtl/fp99rom.asm` loads the ROM into Macrostore under MID mode 1. It sends MID opcode >0210 (entry >0804) to a six-word shim at Macrostore >1100, which puts the opcode to test into R5 and branches to the ROM's handler: >0B1C for CR and MM, >0B6E for >0C00–>0C3F, >0B80 for >0C40–>0DFF. Each case runs twice from the same state: in the core's FPU under code 4, and through the ROM. The runner compares the FPA, the status and both operand buffers. Its cases mix normalized values, zeros, unnormalized values, exponents near both ends, values near 1, integers near the conversion limits, and a random C and OV before each case. Command: `cd sim && python3 fp99rom.py [--seed N] [--batches N] [--per N]`; differences go to `build/fp99rom/diffs.txt`.

A first run of 6,000 cases (seed 1, Verilator, 16 s):

| | Cases | Differ |
|---|---|---|
| CER, CIR, CR, LR, MM, NEGR, STR | 3,229 | 0 |
| AR, SR | 922 | 21 |
| MR | 455 | 93 |
| DR | 445 | 126 |
| CRE | 466 | 87 |
| CRI | 483 | 446 |

Where the result is in range, the status always agrees, so decision 70's status rules hold. The differences are in the values:

- **CRI writes R1.** The ROM leaves through the common exit at >09C6, which stores R0 and R1, so R1 gets a working value: usually a copy of R0, sometimes 0 or something else. The FPU leaves R1 alone, as the 990/12 does. This accounts for every CRI difference that has no overflow.
- **Small operands in add and subtract.** At >0858 the ROM clears the smaller operand when the exponents differ by 6 digits or more. The FPU (the 990/12 rule, from sim990) keeps that operand's top digit as a guard digit. So when the difference is exactly 6, the last digit can differ by 1. Four of the 922 cases with normalized operands do.
- **Add to a zero FPA.** At >0822 the ROM returns the operand as it is, without normalizing it. The FPU normalizes. This only matters when the operand is unnormalized.
- **Divide.** Six of the 445 cases with normalized operands differ by 1 in the last digit. In those six, the ROM's quotient is the nearer one, and the FPU's is truncated. The ROM builds the quotient from two DIVs and a correction (>096C–>09A4). This is Claude's reading of the code; the exact rule is not yet worked out.
- **Unnormalized operands in MR and DR.** Results differ by 1 in the last digit, and DR's normalization differs in some cases.
- **Overflow and underflow (AR SR MR DR CRI CRE).** C and OV agree. The ROM then stores whatever R0 and R1 hold when the test fails, so the value differs, and L>, A> and EQ follow that value. The FPU stores the 990/12 result: a wrapped exponent for MR and DR, and the low 16 bits for CRI.

The ROM itself explains the add and subtract cases and CRI. Our own 99000 instructions run the ROM (SLAM, SRAM, AM, SM, EVAD, BIND), so an error in them could show up here as a difference. The differences found are rare, one digit, and follow the ROM's code, which suggests the instructions are correct, but it doesn't prove it. `t_99dec` and `t_99ms` test these instructions only lightly.

**Decided:** the instructions follow the data manual's definitions, computed by `fpu.v`; the ROM's differing results are accepted (decision 89, 2026-12-18, which replaces decision 88). Under decision 88 the core briefly had a hardware copy of the ROM's arithmetic; what was learned then stays here as a record.

Under decision 88 (2026-12-18) the user asked for the ROM's values bit for bit, in hardware. `sim/fp99model.py` is Claude's step-for-step reading of the ROM's AR SR MR DR CRI CRE LR STR NEGR CIR CER CR MM; `sim/fp99rom.py --model` checks it against the ROM running on the core (0 differences in 66,000 cases, seeds 1–3 and 11–18). `rtl/fpu99.v` follows the model (`tb_fpu99`, 27,000 vectors in the regression; 600,000 more for the first six instructions by hand, 0 errors), and the core uses it under code 4 for AR SR MR DR CRI CRE LR STR NEGR CR. Three more findings came out of the model, with test values that have a zero fraction but a sign or exponent, or a zero high word:

- LR, STR and NEGR set the status from both words (>09B4): a value with a zero fraction but a sign or exponent is L> (and A> if +), not EQ. NEGR of a zero high word returns 0 in both words (>08E4 to >09A6). fpu.v looks at the fraction.
- Every overflow exit through >0A22 keeps R1 as it is; only CRI's out-of-range exit at >0A20 clears it first.
- CR drops an operand 6 or more digits below the other, as AR and SR do, so a value with a zero fraction compares equal to a much smaller one (EQ), where the FPU's subtract gave L>.

After the change, `fp99rom.py` (the ROM against the core's own instructions) gives 0 differences in 60,000 cases (seeds 24, 25, 31–38).

After decision 89 the core's own instructions are back to `fpu.v`; `sw/board/fp99brd.asm` with `sim/fp99brd.py`'s default cases reports 219 of 1,200 cases differing (BIOS scenario `x99fp`).
