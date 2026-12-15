# Other TI operating systems on the 990/10A model

What the other systems on Dave Pitts' site (https://www.cozx.com/dpitts/ti990.html) need from our platform beyond what V6 Unix uses. **Claude's findings, 2026-12-15**, from runs of sim990 3.6.0 with `-m 10A -s 512k`. Nothing here is a user decision; no RTL has changed.

## Summary

| System | Media | Runs on sim990's 10A model | Boots through `boot10a.rom` | Devices it needs that the board lacks |
|---|---|---|---|---|
| Unix V6 1.3.1 | TILINE disk | yes (the RTL 1 target) | yes | none |
| DX10 3.7.0 (stock image) | TILINE disk, DS50 | yes: SCI, IDT, SMS, LDC, sysgen | yes (`br d0`) | a TTY/EIA interface at CRU >0000, level 6 |
| DNOS 1.3.0 (stock image) | TILINE disk, DS50 | yes: date, login SYSTEM/SYSTEM, SCI, SMS | yes (`br d0`) | a TTY/EIA interface at CRU >0000, level 6 |
| TX990 2.4.0 (`txprod.fpy`) | FD800 floppy | yes: banner and `$` prompt on the EIA TTY | no: the ROM has no FD800 path | FD800 at CRU >0080, level 7; the EIA TTY; an FD800 boot path in the ROM |
| UCSD Pascal, Micro Processor Pascal | FD800 floppies | not run | no | FD800 and a 911 VDT (their configurations have no serial console) |
| DX10 3.2.3, 3.3.0, 3.6.0; DNOS 1.2.1; DOCS | TILINE disk | not run | not run | expected to match DX10 3.7.0 / DNOS 1.3.0; DOCS is diagnostics |

The CPU is not the obstacle. Both disk systems, and TX990, run on the 10A model as packaged.

## What the stock disk images need

Both stock sysgens list:
- 911 VDTs at >0100 (level 10) and >0120 (level 8);
- a KEYBOARD terminal (the 733 driver over the TTY/EIA interface) at >0000, level 6;
- FD800 drives at >0080, level 7;
- disks at >F800, level 13, and >F820;
- tape at >F880;
- a printer at >0060;
- a card reader and punch at >0040 and >0020.

None of these has to be present except the boot disk and one terminal. With only these attached:

```
a ce/t >0 6 2002          EIA TTY terminal, telnet port 2002
a d0 >F800 13 <image>     the system disk
br d0                     boot through the ROM
```

- **DX10 and DNOS both work** in TTY mode.
- **The attention key on a TTY is ESC then `!`.** It gives the SCI prompt `[]`. A bare `!` does nothing.
- **DX10** then shows "SYSTEM IS NOT INITIALIZED"; IDT sets the date.
- **DNOS** asks for the date at once, then USER ID and PASSCODE (`SYSTEM` / `SYSTEM`).

`boot10a.rom` loads both: its disk path of the universal ROM loader protocol is enough. (sim990's plain `b` command loads the boot program itself and skips the ROM; `br` goes through the ROM.)

### The TTY/EIA interface (as sim990 `simeia.c` implements it)

A CRU device at base >0000, interrupt level 6.

| Bit | Output (SBO/SBZ, LDCR) | Input (TB, STCR) |
|---|---|---|
| 0–7 | transmit character (LDCR 8) | received character (STCR 8); TB 0 = TTYI |
| 8 | | XMTING |
| 9 | DTR | TIMERR |
| 10 | RTS (output is sent only while set) | RCR |
| 11 | clear write request | WRQ (transmitter ready) |
| 12 | clear read request | RRQ (character received) |
| 13 | clear NSF | DCD (reads 1) |
| 14 | interrupt enable | DSR (reads 1) |
| 15 | diagnostic mode | INT (RRQ or WRQ) |

A 16-bit LDCR with count 0 loads the control bits: >0200 DTR, >0400 RTS, >4000 interrupt enable. It also clears WRQ and RRQ.

## A re-sysgen for the 9902 (tried, not working yet)

DX10's GEN990 (XGEN) accepts a KSR device with DSR type TPD and interface type `9902`.

- **Built and installed:** a system `T10A` with a 743 on the 9902 at >1700, level 8, 9600 baud. The steps were XGEN, ALGS, PGS, then TGS or IGS.
- **PGS is required** before TGS or IGS. Without it the system's release level is "-1", and the loader stops with panel code >0012.
- **What works:** T10A boots on the 10A model. LDC lists `ST04 KEYBOARD 1700 8`.
- **What doesn't:** ST04 never answered, either to `!` or to ESC `!`, over sim990's 9902 telnet terminal (`a c2/t >1700 8 2002`).
- **Not separated yet:** whether the cause is the "full duplex modem: YES" answer, the TPD driver, sim990's 9902, or the sharing of level 8 with the 911 at >0120.

## FD800 floppy systems

- **Format:** the images are 256,256 bytes: 77 tracks × 26 sectors × 128 bytes, single-sided single-density 8-inch.
- **TX990:** runs on the 10A model with the EIA TTY and one FD800.
- **UCSD Pascal and MPP:** expect a 911 VDT as their terminal.
- **Several images:** these systems are where several images, and the card-detect convenience of decision 61, matter.

## Features, by what they would open up

1. **TTY/EIA interface at CRU >0000, level 6, on the console UART.**
   - It runs the stock DX10 3.7.0 and DNOS 1.3.0 images unchanged, in TTY mode.
   - Small: about the size of the 9902 model.
   - Open point: the board has one USB-UART, now on the 9902. Either the UART is switched between the two devices, or the EIA gets its own pins.
2. **Larger disk use:**
   - DX10 and DNOS use only unit 0 in the tests above.
   - The DS50 image (44.6 MB) fits the SD layout.
   - No change seen to be needed. The RTL has not yet run either system.
3. **FD800 at CRU >0080, level 7, plus an FD800 boot path in the ROM.**
   - Opens TX990 (with the EIA TTY) and, with item 4, UCSD Pascal and MPP.
   - The images would need an SD layout for 128-byte sectors.
4. **911 VDT emulation at CRU >0100, level 10.**
   - The full-screen terminal of DX10, DNOS, UCSD Pascal and MPP.
   - Larger: screen memory, cursor and keyboard over CRU, and a host-side terminal mapping. sim990's telnet mapping is in `sim911.c`.
5. **Getting the 9902 TPD terminal to work in a re-sysgen.**
   - An alternative to item 1 that keeps the hardware as it is. It costs a sysgen per OS.

The next check that needs no new hardware is to run DX10 3.7.0 in the RTL testbench (`tb/`, the M4 set-up), with a stand-in EIA device. It would show whether our core runs DX10 as sim990 does.
