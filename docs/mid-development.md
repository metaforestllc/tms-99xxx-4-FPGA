# Developing a MID instruction: a worked example

This note follows one new instruction from source to Macrostore with the tools in this repo. It shows the workflow of decision 87: prove the MID code in main memory as an ordinary routine under MID mode 0, then load it into Macrostore and run it as an instruction under MID mode 1. The same run checks the options of decision 85 (restartable faults and the mapped supervisor). The program, `sw/board/middev.asm`, and this note are Claude's work. The setup register, Macrostore and the BIOS entries they use are covered by decisions 73, 77, 81–85 and spec §6.9, §6.10, §8.7, §8.8.

## The instruction

`CRC16`, opcode `>0040`, a MID opcode (spec §6.9) with entry-table word `>0800`. It folds the bytes at the caller's R1, R2 of them, into the CRC-16/CCITT in the caller's R0 (polynomial `>1021`, no reflection). It leaves R1 past the buffer and R2 at 0. Starting from `>FFFF`, the CRC of the ASCII string `123456789` is `>29B1`, the standard check value.

## One body for both places

The body, `CRCM` (26 words), uses only what Macrostore gives a routine on entry (spec §6.10):

- R13, R14 and R15 hold the caller's WP, PC and ST, and R14 is the word after the opcode;
- the caller's registers are reached as `*R13`, `@2(R13)` and `@4(R13)`;
- the buffer is read through R6, a base register that reaches main memory;
- the exit is `RTWP`.

It holds no absolute address, so the same words run from main memory and from Macrostore:

| | MID mode 0 (development) | MID mode 1 (in use) |
|---|---|---|
| How the opcode gets there | level-2 trap, ILLOP in the error register >1FC0 | the entry table at Macrostore >0800 |
| R13–R15 | saved by the trap's context switch | saved by the Macrostore entry |
| R5 = the opcode | the handler loads it from `@-2(R14)` | set by the entry |
| Workspace | the level-2 handler's (>0380) | Macrostore >0000 |
| What the handler does first | reads and clears >1FC0, checks the opcode, then `B @CRCM` | nothing: the table word is the body's address |
| Where R6 and R13 point | main memory, through the supervisor's map | main memory, through the caller's map |

The main-memory handler stands in for the Macrostore entry. Everything after it is the code that ships. A bug in `CRCM` shows up in pass 1, where the normal tools apply: breakpoints in main memory, a trace from `tb_core +trace`, and stepping with NMI.

One difference is not covered by the handler. In pass 1, R6 and R13 go through the supervisor's map. From Macrostore they go through the caller's map, so a user program's buffer is reached at the user's addresses. Pass 2 checks this with a user program whose buffer sits on a page that the TIM99610 maps to frame `>013`.

## The program

`sw/board/middev.asm` is a 99115A boot image (load address >2000, console the 9902 at CRU >1700). Boot it from a BIOS entry with code 4, MID 0 and mapper 1, and no options; the image sets the options itself.

1. **Pass 1, MID mode 0.**
   - Run the CRC as a plain subroutine, `CRCREF`, as a reference.
   - Run `CRC16` through the level-2 handler, and count the level-2 entries.
   - Load `CRCM` into Macrostore at >1000 through the load port: the address by `LDCR` to >7F00, the data by 16-bit `LDCR`s to >7F20.
   - Read `CRCM` back and compare it word by word.
   - Write >1000 into the entry-table word >0800.
   - Set MID mode 1 pending at >7F40 (bit 0).
   - Point the LOAD vector at the image's own entry.
   - Print "press LOAD" and wait in `IDLE`.
2. **LOAD.** The restart (NMI) makes the pending MID mode active. On the board this is button 1; in `tb_core` it is `+nmi_at`. LREX doesn't restart a 99115A: under code 4 it is only the CRU external instruction (conflict 10 in `compatibility-modes.md`, spec §6.9). So a program can set MID mode 1 for itself only through LOAD, or through a BIOS entry that boots with MID 1.
3. **Pass 2, MID mode 1.**
   - Run `CRC16` again. It must give the same result without a level-2 entry.
   - Load the TIM99610's D set and its supervisor set.
   - Turn mapping on, and set PROT (bit 4) and RST (bit 8).
   - A user program runs `CRC16` on its own page 3, which is frame >013.
   - A user `MOV *R1+,*R2+` to the write-protected page 6 faults. The restart PC is the MOV, and R1 and R2 are as before it (decision 85). The handler clears the protection and returns, and the MOV runs again.
   - With MSV (bit 7), the supervisor reads >9000 through frame 5. Without it, >9000 is read directly.

It prints one line a check (the value, `ok` or `FAIL` with the expected value, and what it is), then `OK` or `FAIL`.

## Tools and commands

All of these are in the repo. Run them from the repo root with `PATH=~/ti990/bin:$PATH`.

| Step | Command |
|---|---|
| Assemble and make the boot image (header check included) | `tools/bootimg.py make sw/board/middev.asm middev.img` |
| Put it on a block-volume disk image | `tools/bootimg.py disk middev.img middev.dsk` |
| Run it in simulation behind the BIOS (scenario `x99v`) | `cd sim && make bios-tests` (all scenarios) |
| Write the disk image to an SD card | `tools/sdimg.py` (see its `--help`; needs write access to the card's device) |
| Load the board's bitstream over JTAG (no flash write) | `board/cmoda7/build.sh program 80 x12nf` |

In the BIOS, edit the boot entry to code 4, SD card, MID 0, mapper 1, options 0, and boot it with `B`. Don't save the settings for a one-off run.

## Results

In simulation (`sim/bios_rtl.py` scenario `x99v`, Verilator, 2026-12-17), all 21 checks are `ok`, then `OK`:

```
29B1 ok   reference subroutine: CRC of "123456789"
29B1 ok   CRC16, MID mode 0 (level-2 handler)
0001 ok     level-2 entries
0000 ok   Macrostore load: words read back wrong
29B1 ok   CRC16, MID mode 1 (Macrostore)
0001 ok     level-2 entries, unchanged
29B1 ok   CRC16 from a user program, its buffer at >3000 = frame >013
0803 ok   restartable fault: the error register
3000 ok     R1 as before the MOV
6000 ok     R2 as before the MOV
3132 ok     run again: the word moved
5555 ok   mapped supervisor: >9000 through frame 5
OK
```

(These are excerpts; the scenario checks every line.)

On the board (2026-12-17): x12nf at 80 MHz (worst setup slack +0.470 ns), loaded over JTAG, the image on an SD card in a block volume, booted from a BIOS entry with code 4, MID 0, mapper 1 and options 0, and LOAD pressed at the prompt. All 21 checks printed `ok`, then `OK`, the same values as in simulation.

## Limits found on the way

- **LREX doesn't restart a 99115A** (above). The first draft of the program used LREX, and pass 2 ran under MID mode 0 without any error. The second `CRC16` simply went through the level-2 handler again. The program now counts the level-2 entries, so that case fails.
- **A mapping fault inside Macrostore** does not trap, and is not restartable: the core takes no traps at an instruction boundary inside Macrostore (spec §8.8). A MID routine that touches the caller's memory therefore has to be given addresses that are mapped. In this program the user's buffer page is valid.
- **The BIOS options act at once and stay on** (decision 83, 85). A first board try booted the entry with options >0B because a stray key reached the options prompt. With I/D separation on and the I set never loaded, the user program's fetches went astray and took an ILLOP trap. A program that depends on the options should set all of them itself.
- **Macrostore load port:** `LDCR` with a count of 0 moves 16 bits and doesn't step R12. Every word goes to >7F20, and the address auto-increments.
