# Boot sequence: a BIOS-style boot firmware

Status, 2026-12-10: the user decided that the boot firmware is **BIOS-like**, with a configuration console, and that **the boot source comes from saved settings, not from probing the external bus for a ROM on the fly** (decision 42 in `design-decision-log.md`). This replaces the probe-both-locations flow of decisions 29–30. The rest of this document is Claude's sketch (proposals) unless it cites a decision.

Decisions that still stand and shape the design:
- Hard reset zeroes the metaregister: 990/10A personality (decisions 18–19). Reboot and warm start keep it.
- The FPGA's own cold start is the NMI boot through >FFFC (decision 29, first half).
- No jumpers or external contrivances (decision 41): options are set in software and saved.
- A platform ROM is part of the platform, entered the way its own machine cold-starts (decisions 20–22, 27–28): a 990-style ROM at the top through LOAD/NMI at >FFFC, a 99000-style ROM at the bottom through RESET at >0000.
- No bus timeout; a ROM's presence is checked by reading its validation words, more than once (decision 38).
- The product is a CPU module; a build without SD still works if the platform supplies a ROM (decision 21).

## Overview

```
 hard reset
    │
    ▼
 STAGE 0: internal boot ROM (block RAM, small)       always present, never changes
    • NMI boot at >FFFC, minimal init, console up
    • read saved settings from the SPI config flash (CRC check; defaults if bad)
    • recovery check: console break / key, debug command, long hard-reset press
    • load STAGE 1 from flash into internal RAM (header + CRC; slot A, else slot B)
    • if no good STAGE 1, or recovery asked for: RESCUE MONITOR
    │
    ▼
 STAGE 1: the BIOS proper (in config flash, runs from internal RAM)
    • apply settings: timers, interrupt map, disk placement, console, slave window...
    • optional: load a Macrostore image (decision 34)
    • install the resident part (LOAD/NMI vector, panel monitor) at the 990 loader-ROM address
    • SETUP menu if asked for (or if nothing is bootable)
    • boot by the saved BOOT ORDER
    │
    ├─ SD card / flash disk ─► 990 loader contract (as boot10a does today); OS loader
    │                          may set the personality and warm-start
    ├─ platform ROM, top ────► check its validation words, set the requested 990
    │                          personality, LREX: real LOAD through the platform's >FFFC
    ├─ platform ROM, bottom ─► check its validation words, hand-over command: 99000
    │                          personality, TPCS window off, real RESET trap via >0000
    └─ nothing bootable ─────► SETUP / monitor on the console; "no boot device" on the panel lights
```

## Stage 0: the internal boot ROM

Kept as small as possible (target 2–4 KB of block RAM) because it can only change by rebuilding the FPGA:
- **Entry:** hard reset starts it at its own >FFFC vector (NMI boot). 990/10A personality, mapping off, overlay on.
- **Console:** brings up the internal serial console at a fixed default speed (and the saved speed once settings are read).
- **Settings:** reads the settings record from the configuration flash, checks it, and falls back to built-in defaults if it is missing or corrupt.
- **Recovery check** (no jumpers, decision 41): during a short window it looks for a break or a key on the console, a debug-unit command, or the hard-reset input held for several seconds. Any of them means "ignore saved settings and go to the rescue monitor".
- **Loads stage 1** from the configuration flash into internal RAM: checks a header (magic, version, length, load address) and a CRC. Two slots (A and B): if the active slot is bad it tries the other.
- **Rescue monitor:** a minimal console monitor that can examine and change memory, boot the SD card directly with built-in defaults, and **receive a new stage 1 image over the console** (XMODEM-style) and write it to the inactive flash slot. This is what keeps a bad update from bricking the module.

## Stage 1: the BIOS

Lives in the configuration flash, so it can be updated without rebuilding the FPGA; a build with spare block RAM may put it in ROM instead. It runs from internal fast RAM and is gone after hand-over, except for the resident part.

- **Applies the settings** to the control block and devices: timer rates and levels (decision 41), interrupt level map (decision 40), disk controller placement (decision 31), console speed, external-master slave window (decision 39), mapper options (decision 37). The personality and its device map come from the boot entry (decision 63; "Personalities and the BIOS" below).
- **Macrostore:** optionally loads a Macrostore image from flash through the load port and sets "Macrostore valid" (decision 34).
- **Resident part:** installs a small 990-style loader/panel block at the 990 loader-ROM address (TPCS >FC00–>FFFF, physical >1FFC00) and write-protects it. It holds the LOAD/NMI vector at >FFFC, the front-panel monitor (decision 40 notes: display/enter WP, PC, ST, MA, memory, single-step) and the warm-boot loader. To 990 software it looks exactly like the loader ROM of a real 990. (In 99000 personalities the TPCS window is not decoded, so the platform owns >FFFC; decision 30's clean 64K stands.)
- **Setup menu** on the console: edits and saves the settings, sets the boot order, shows what the build contains (instruction groups, address width, devices; from the control block's build readout), updates stage 1 from SD or the console.
- **Boot order:** a saved list of boot entries tried in turn, each with the personality to use:
  - SD card (internal disk controller), with an optional partition/unit;
  - a disk image in the configuration flash (a boot device with no SD card);
  - platform ROM at the top (990 platform);
  - platform ROM at the bottom (99000 platform);
  - later: network (the smart networking device, decision 40).

## Platform ROMs under decision 42

- A platform ROM is booted **only if the boot order names it**. Stage 1 then reads that one location's validation words (several times, in alternating order, decision 38) as a sanity check before handing over. No scanning of both locations, and nothing read from the external bus unless the settings say a ROM is there.
- **Validation words, unchanged:** >AA55, >9900, version/flags (personality within the family, ROM size, checksum flag), optional checksum; at >FFF4–>FFFA (top) or >0080–>0086 (bottom).
- **Hand-over, unchanged from the earlier design:**
  - Top (990 platform): set the requested 990 personality, turn the overlay off, execute LREX, which raises NMI in the 990 personalities: a genuine LOAD through the platform's >FFFC with INTA status.
  - Bottom (99000 platform): one control-block command that atomically sets the 99000 personality, drops the TPCS window, scratch RAM and overlay, clears error flags, and takes a real level-0 (reset) trap through >0000 with PSEL high and INTA status. Atomic because the RAM the hand-over code runs from disappears with the TPCS window.
- **Personality:** comes from the boot entry, refined by the ROM's flags within its family.
- **Platform requirements** (interrupt levels of its devices, clock, placements): entered in setup, or imported from a descriptor in the platform ROM when that ROM is the boot entry. This replaces the separate "descriptor ROM" idea.
- **Disabling the platform ROM** (decision 22) becomes a settings change: take it out of the boot order. A platform-side latch still works for a platform that wants it.

### Trade-off: a fresh module

With no probing, a module with empty settings doesn't know a platform ROM is there. Proposed defaults with no saved settings: boot order = SD card, then flash disk, then the setup console. So a module moved to a ROM-only platform needs one trip through setup (or comes preconfigured). If that proves annoying, an **optional** boot entry "platform ROM, either location" can be added to the boot order; it is still only tried because the settings name it.

## Personalities and the BIOS (decisions 63, 64)

Decision 63 makes the personality a 3-bit metaregister field that also chooses the device map and the loader. Decision 64 puts this mechanism first, then a first BIOS that uses it. How the two fit (Claude's proposal; register detail in `compatibility-modes.md`, "Personality field"):

```
hard reset ─► 990/10A, the reset ROM (stage 0, or the first BIOS in block RAM)
               • console up; read the settings from the SPI flash (CRC; defaults if bad)
               • key on the console in a short window ─► SETUP menu
                    edit boot entries: device + personality + device-map changes
                    save to the SPI flash
               • take the first bootable entry:
                    write its personality code    (pending; loads that code's default map)
                    write its device-map changes  (setup register >7FA0, pending)
                    install that personality's loader at its address
                    restart (LREX → NMI)          (pending becomes active)
            ─► the chosen machine: its loader boots the SD image, or hands over to a platform ROM
```

- **The settings choose the personality,** through the boot entry. The setup menu edits the entries; the settings record in the SPI flash keeps them.
- **"The personality selects the boot ROM"** (decision 63): the BIOS installs that personality's loader before the restart. All 990 personalities can share one loader at >FC00–>FFFF; `boot10a` already uses only the 990/10 subset. A 99000 personality needs a loader entered through >0000.
- **Device map:** each code loads its machine's defaults (for example, the /12 console on the TTY/EIA interface at >0000, level 6). A boot entry stores only its changes to those defaults.
- **Warm start:** the active personality and map survive LOAD and LREX (decision 19). The resident loader's warm boot re-runs the boot entry without the BIOS, so a /12 stays a /12 across reboots.
- **Getting back to the BIOS:** a hard reset always returns to 990/10A and the reset ROM. That needs a reset input that is clearly a hard reset, separate from LOAD (see `compatibility-modes.md`, "Reset and persistence").
- **The first BIOS** (decision 64 step 2), as built (Claude's design; spec §10.8): an 11 KB block-RAM ROM that overlays >D000–>F7FF and >FC00–>FFFF (7 KB from >E000 until decision 97) while a boot-control bit is on, which it is after a hard reset. `boot10a` stays as the resident 1 KB loader at >FC00 under the overlay. The BIOS boots an entry by setting its personality, its device map and the overlay off, all pending, then LREX: the restart applies them and the resident loader's LOAD vector boots the disk. LOAD later goes straight to the resident loader, so the personality survives warm boots without the BIOS; a hard reset returns to the BIOS. Splitting it into stage 0 and a stage 1 in flash comes later.

### What the Cmod A7 has for this

- **Flash space:** the board's flash is 4 MB and the compressed 120 MHz bitstream about 0.8 MB, so more than 3 MB is free above it for the settings, stage 1 slots, Macrostore images, and perhaps a small flash disk.
- **Flash access:** the flash's clock pin is the FPGA configuration clock, which on 7-series parts is reached only through the STARTUPE2 primitive. That goes in the board wrapper. The core gets an SPI flash controller in the control block, privileged.

## Warm start and reboot

- LOAD/NMI after hand-over goes to whoever owns >FFFC: the resident block in a 990 personality booted from storage, or the platform ROM's own vector.
- The resident block's warm boot re-runs the boot order with the saved settings (no reload of stage 1, no setup unless the console key is pressed). The metaregister is kept (decision 19), so a storage loader that selected /12 stays /12 across reboots.
- Hard reset always goes back to stage 0, 10A personality, overlay on.

## Configuration flash layout (proposal)

| Region | Contents |
|---|---|
| FPGA bitstream | as the vendor tools place it |
| Stage 1, slot A / slot B | BIOS images with header and CRC |
| Settings | the settings record, two copies with sequence numbers (power-fail safe, spreads wear) |
| Macrostore images | optional, named by the settings |
| Flash disk | optional disk image used as a boot device (no SD card needed) |

To check per board: flash size against the bitstream size (Cmod A7 and the T20 board's external flash), erase-sector size, and how the flash is reached after configuration. On 7-series parts the configuration clock pin needs a device primitive; that goes in the thin vendor wrapper (portability rules).

## New hardware this needs

- Stage 0 ROM (small), internal fast RAM to run stage 1 from.
- An SPI flash controller (read, program, erase), shared with the FPGA configuration flash; reachable from the control block, privileged.
- The write-protectable resident block at TPCS >FC00–>FFFF (replaces the fixed loader ROM there).
- The personality field, the pending device map and the setup register (decision 63; `compatibility-modes.md`).
- Unchanged from before: overlay on/off bit, LREX → NMI in the 990 personalities, the 99000 hand-over command, no TPCS decode in the 99000 personalities.
- No longer needed: the probe routine in scratch RAM, probing both locations. The 10A-style scratch RAM at >FA00 can stay as a convenience for stage 0 but isn't required.

## Effect on existing work

- `boot10a/boot10a.asm` is the SD/disk boot path. It becomes the storage loader inside stage 1 and the warm-boot loader in the resident block; it keeps working unchanged in sim990 as the storage path.
- sim990 has no SPI flash or control block, so stages 0 and 1 need the RTL testbench (or a sim990 patch); the storage boot keeps using sim990.

## Vectors at cold start: ROM needed, RAM wanted (checked 2026-12-10, still valid)

- **TI-99/4A and simple 9900 boards:** ROM at >0000 permanently, RAM hooks.
- **TMS9995:** reset vector in ROM at >0000; NMI vector at >FFFC in on-chip RAM.
- **990/10 and 990/12:** low memory all RAM; the loader ROM at the top holds the LOAD/NMI vector at >FFFC; power-up goes in through LOAD.
- **990/10A:** the CRU chip forces NMI while RESET is held, so the 99000's reset vector never matters and the ROM at >FFFC runs first (10A General Description §1.5.5.1).
- **99000 boards:** INTA status and PSEL high on every vector fetch let hardware serve vectors from ROM or a device.
- **Ours:** 990 personalities use the 990 layout (RAM vectors, resident block at >FFFC). 99000 platforms choose as 99000 boards did: ROM at >0000 with RAM hooks, a boot overlay the platform hides, INTA steering (bus-status lines, decision 33), the mapper, or RAM behind >FFFC. No vector base register.

## Open

- Stage 0 size and exactly what it contains; console default speed.
- Settings record format and the full list of settings.
- Stage 1 header format; update procedure; whether stage 1 can also be loaded from SD.
- Resident block size (1 KB like the 990, or more) and its write-protect bit.
- Recovery trigger(s) to implement.
- Flash disk format (a 990 disk image like the SD card's, presumably).
- Validation word contents; platform descriptor format.
