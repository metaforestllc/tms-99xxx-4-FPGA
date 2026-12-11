# V6 Unix boot contract for the 990/10A target

What our boot ROM and hardware must provide so that V6 Unix 1.3.1 (`MODEL=TI990_10A CONSOLE=TTY9902`) boots. Worked out 2026-12-10 from the V6 source (`host/fsutil/uboot.asm`, `host/fsutil/mkudisk.c`, `v6/boot_990.s`, `v6/low.s`, `v6/hdr.s`) and the 990/10 ROM disassembly (bitsavers `bits/TI/990/tiDissams/TI990_10_universal.txt`, Raphael Nabet 2000). No 990/10A ROM dump exists, and none is needed: we write our own ROM to this contract.

## Boot chain

| Stage | Code | Loaded at | Mapping |
|---|---|---|---|
| 0 | Our boot ROM | >FC00–>FFFF | off |
| 1 | Track-1 loader `uboot` (on disk) | >00A0, entry >00A8 | off |
| 2 | Unix loader `boot_990.s` (block 0 of root) | >8000 | off |
| 3 | Kernel `/unix` | >0000 | turned on by the kernel |

All of stages 0–2 run unmapped: logical = physical for the low 64 KB, with RAM required at >0000–>F7FF (stage 2 and the kernel use workspaces at >F000–>F2FF and the u-area at >E000).

## Stage 0: what our ROM must do (the 990 "universal ROM loader" protocol, disk path only)

- **LOAD vector at >FFFC: WP = >0080, PC = >FC00.** The ROM workspace at >0080 stays in use by stages 1 and 2, and the kernel's reset vector also uses WP >0080.
- Disk: TILINE controller at **>F800**, unit 0 select **>0800** (units 1–3: >0400, >0200, >0100). Commands: restore >0700, store registers >0000 (6 bytes: sectors/track in byte at +2, heads in top 5 bits of word +4), read unformatted >0400, read data >0200, write data >0300, seek >0600.
- Sequence (from the 990/10 ROM, FEB2–FF40): restore → store registers → read unformatted → read **sector 0** (volume header) into scratch RAM. From the header: word **>18** = load point, **>1A** = length, **>24** = boot-program track address (>0E = alternate track; the real ROM uses it once and rewrites sector 0 — we can skip that). Read the boot program to **>00A0**.
- **Hand-off registers:** R0 = >ABC0, R1 = controller TILINE address (>F800), R2 = unit select (>0800), WP = >0080. Execute **RSET**, then **B *R15** with R15 = load point (>00A8 as written by `mkudisk`; the words at >00A0/>00A2 are >00A8/>00A0).
- Optional, not needed by V6: programmer-panel handling, MDU and tape boot, ROM checksum, self-test.

## Stage 1: `uboot` (on disk, unchanged)

- Runs in the ROM workspace. Uses its own BLWP disk handler at the controller in R1.
- Controller register block as used by `ISSUE`: word +0 cleared (attention/status), +2 command | head, +4 sector/format, +6 cylinder, +8 byte count, +>A buffer address, +>C unit select; writing +>E (clear) starts the command; **+>E bit 0 (MSB) set = done**; error mask >21FF on +>E. For seek/restore it also waits for the unit's attention bit in word +0.
- Reads root block 0 to >8000, enters it with R1 = device address, R2 = unit, R3 = heads, R4 = sectors/track, R5 = 0 for 512-byte sectors (else −1).
- On error: front panel CRU >1FE0 (LDCR status, SBO 11 fault LED), IDLE.

## Stage 2: Unix loader (unchanged)

- Finds `unix` in the root directory, loads text + data to >0000 (skipping the 16-byte a.out header).
- `LWPI >0080`, restores R1–R5, then **BLWP @>0000**: the kernel starts through its own reset vector (WP >0080, PC `start`).

## Stage 3: kernel start-up — hardware it touches

| What | Where | Used for |
|---|---|---|
| Map files 0 and 1 | `LMF r12,0` / `LMF r12,1` | System and user maps |
| Map control | CRU >1FA0: bit 3 = map on, bit 4 = clear map error | Mapper enable |
| Error status / CPU ID | CRU >1FC0, `STCR r0,0`, low 4 bits = CPU ID; bit 15 = TILINE timeout | Model detection, error interrupt |
| Front panel | CRU >1FE0 (LDCR 8+8 bits = display, bit 11 = fault LED) | Errors, IDLE halt |
| Long-distance access | `LDS @_usrmap`, `LDD @_usrmap` (990 form, operand = map file image) | copyin/copyout |
| Console TMS9902 | CRU **>1700**, interrupt **8** | tty0 |
| 10A console control latch | CRU >1700 + bits 32 (DTR), 38 (interrupt enable), 39 (ACA enable), i.e. base >1740 | 10A-specific |
| Line clock | `CKON` / `CKOF`, **120 Hz**, interrupt level **5** | `_clock` |
| Disk | TILINE >F800, interrupt **13** | root, swap |
| Privileged/user switch | `BLWP @gouser`, RTWP, LIMI | user mode |

TMS9902 programming used: SBO 31 (reset), LDCR 8 bits control = >8300, SBZ 13 (skip interval register), LDCR rate = >002B, SBO 16 (RTS), SBO 18/19 (rx/tx interrupt enable). Rate >002B gives 9600 baud with **the 9902 clocked at 2.5 MHz**; our 9902 model needs that clock (or V6 patched). Status bits read: 16 rx int, 17 tx int, 21 receive buffer loaded, 22 transmit buffer empty.

Interrupt vectors (low.s): 0 reset (WP >0080), 1 power fail, 2 error, 5 clock, 8 tty (10A), 13 disk; others no-op unless the device is configured.

## Consequences for the design

- **Boot ROM:** a few hundred bytes: disk-only universal-loader subset plus a fault/IDLE path. Test it in sim990 with `-m 10A -r <ourrom>`.
- **Confirms decision 12:** the kernel uses the 990 form of LDS/LDD and LMF.
- **Minimum CRU devices:** >1FA0 map control, >1FC0 error status/CPU ID, >1FE0 panel (can be a stub with a fault LED), 9902 at >1700 plus the 10A latch at >1740.
- **TILINE disk controller:** must implement the WD900/DS-series register block above and the six commands; that's the whole interface the boot path and (to check) the V6 disk driver `dsk_990.c` need.
- Clock: 120 Hz line clock on level 5, gated by CKON/CKOF.
