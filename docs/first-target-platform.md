# First target platform: a 990/10A running V6 Unix

Status: **Decided by the user, 2026-12-10** (decision 13 in `design-decision-log.md`). The user's reasons: an easy win for a behavioural simulation of the architecture, and it retraces TI's own path for the 99xxx family (the 990/10A was TI's TMS99000-based 990). Based on the README for the user's V6 Unix 1.3.1 binary image (project doc `README.txt`).

## What the V6 Unix port supports

V6 Unix 1.3.1 (2024/04/23) runs on the TI-990/10, 990/10A and 990/12 with at least 512 KB of memory, and on the Powertran Cortex (TMS9995 with extended memory). Build options: `MODEL` = TI990, TI990_10A (adds the on-board TMS9902 console and the 10A's extra instructions), TI990_12 (extended instructions) or TI_CTX. Source and image are on Pitts' site (see `sim990-reference-model.md`); conflicts can be patched in source.

Devices it uses:

| Device | Address | Interrupt |
|---|---|---|
| TILINE disk (10 MB or larger; DS10–DS300 geometries) | TPCS >F800 | 13 |
| TILINE tape | >F880 | 9 |
| Serial printer | CRU >60 | 14 |
| Console, TTY/EIA card | CRU >0 | 6 |
| Console, TMS9902 (990/10A) | CRU >1700 | 8 |
| 911 VDT ports 0/1 (glass tty) | CRU >100 / >120 | 10 / 8 |
| CI403 4-port serial mux (tty3 is SLIP network) | TPCS >F980 | 11 |

Swap area 1024 blocks; root filesystem at most 65535 blocks; up to 16 partitions per disk.

## Why the 990/10A

- **It is the real machine closest to this project:** a TMS99000 plus a mapping chip plus a TMS9902 console on the CRU (`990-family-reference-findings.md` §2). Our core is, in effect, a 990/10A on a chip.
- **Smallest device set** that boots V6 with the `TI990_10A` + `TTY9902` build:
  1. CPU in 990/10A mode (990/10 instructions + BIND, DIVS, MPYS, LST, LWP; 990 LDS/LDD/LMF).
  2. 990 segment mapper, map files 0/1/2, map control at CRU >1FA0, TPCS window >F800–>FBFF → top of TILINE space, error status at >1FC0.
  3. TMS9902-compatible serial port at CRU >1700, interrupt 8.
  4. One TILINE disk controller at >F800, interrupt 13, backed by an SD card or similar, presenting a DS-series geometry.
  5. ≥ 512 KB RAM behind the mapper, loader/boot ROM at >FC00–>FFFF. (Decision 50: on the Cmod A7 this is the on-board 512 KB SRAM behind a 16-bit wrapper; disk is an SD card on the Pmod, console the USB-UART; no external bus.)
  6. Line-frequency clock interrupt (990 real-time clock, CKON/CKOF).
- **V6 fits the 990 mapper naturally:** three segments per map file match text/data/stack in a swapping Unix, so demand paging and precise restartable faults can be deferred.
- **Reference behaviour is available:** sim990 runs the same image, so instruction traces and device behaviour can be compared.
- Later additions, in order: tape (>F880) or skip it; CI403 mux (for SLIP networking); then 990/12 mode and its extended instructions.

## Status (2026-12-10)

- sim990 3.6.0, asm990, lnk990 and V6 Unix 1.3.1 built in a Claude workspace (recipe in `sim990-reference-model.md` and `boot10a/README.md`).
- **Our boot ROM works** (`boot10a/`): written to `v6-boot-contract.md`, it boots the `TI990_10A` + `TTY9902` V6 build on sim990's 990/10A model to the TMS9902 console and a working shell. A nine-step smoke test (`boot10a/tools/v6smoke.py`: `ls`, `date`, `cc` compile and run, `make` with `lex`, stdin test, `ps`, `sync`) passes. No original 10A ROM was needed.
- **V6 1.3.1 needed a one-line-class fix for this configuration:** the 10A + 9902 kernel linked with undefined 911-driver tables and `_edata` = 0, so it wiped itself at start-up. Patch in `boot10a/v6unix-1.3.1-10a-low.s.patch`.
- **The "shell stops responding" problem is resolved:** it was `init` respawning logins on ttys with no device attached (stock `/etc/ttys` enables tty0, tty1 and tty4). With a console-only `/etc/ttys`, or all devices attached, the system runs normally. Not a sim990 or ROM fault. Details in `boot10a/README.md`. Consequence for verification: sim990 can be trusted as a behavioural reference for this workload, with the caveats in `sim990-reference-model.md`.
- **For the FPGA:** the same applies to a hardware target. An unattached tty with an enabled login costs CPU time, so the shipped disk image should enable only the ttys the design provides.

## Boot ROM

- Ours, in `boot10a/` (source, listing, hex image, converter, README). Disk-only subset of the 990 universal ROM loader, ~250 bytes. The same image is intended for the FPGA.
- Not pursued: asking Dave Pitts for a 10A ROM dump. Per his site he donated his hardware to a museum (user, 2026-12-10).

## Inputs still needed

- Disk controller register definitions: from sim990's `simdsk.c` and the TI disk controller manuals on bitsavers.
- TMS9902 data manual (on bitsavers: `components/ti/TMS9900/TMS_9902_Asynchronous_Communications_Controller_Jan77.pdf`).

## Out of scope

- **unix99 r3:** dropped for now (user, 2026-12-10). It appears to have been built to run under MAME on a modified TI-99/4 emulation, not on 990 hardware.
