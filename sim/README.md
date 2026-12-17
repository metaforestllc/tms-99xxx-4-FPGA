# Running the tests

How to run the RTL 1 tests and what each one checks. The test plan itself is in `docs/rtl1-core-spec.md` §13, and the results of each step are in §17.

## Setup

Once per machine:

```
tools/setup-toolchain.sh --v6        # asm990, sim990, boot10a.rom, V6 disk image in ~/ti990
export PATH=~/ti990/bin:$PATH        # or set SIM990 / ASM990 to the binaries
```

You also need Icarus Verilog 12 or later (`iverilog`, `vvp`), Verilator (lint only) and Python 3. The V6 tests look for the disk image at `~/ti990/v6/v6unix.dsk`, or at `$V6DISK` if that is set.

Run everything below from `sim/`. Outputs go to `sim/build/`, which `make clean` removes.

## Quick reference

| Command | What it checks | Needs |
|---|---|---|
| `make check` | lint and the unit tests | Icarus, Verilator |
| `make lint` | `verilator --lint-only -Wall` on every RTL module; each must print `clean` | Verilator |
| `make unit` | every unit test in `tb/unit/` must print `PASS` | Icarus |
| `make tb_alu` | one unit test (also `tb_muldiv`, `tb_fpu`, `tb_mapper`, `tb_sram16`, `tb_con_uart`, `tb_sdspi`, `tb_sdbus`, `tb_disk`, `tb_memsys`) | Icarus |
| `make core` | each `sw/core/t_*.asm` on sim990 and on the RTL; must print `MATCH` | asm990, sim990 |
| `make core-waits` | the same with slow SRAM (`SRAM_WAIT` = 3) | asm990, sim990 |
| `make rtl-tests` | each `sw/rtl/t_*.asm` on the RTL at both SRAM speeds, checked against its own expected values; must print `PASS` | asm990 |
| `make top` | the board's system `rtl/tms99k_top.v` on pin-level models (SRAM, SD card on the 4-bit SD bus, UART): M3 from a card | Icarus, V6 image |
| `make top-date` | the same on Verilator, V6 to `Year:` (about 4 minutes with the build) | Verilator 5, V6 image |
| `make top-bios` | V6 to `Year:` through the BIOS (hard reset, BIOS countdown, `boot10a`; about 5 minutes) | Verilator 5, V6 image, asm990 |
| `make top-bios12` | the same as the board's x12 step: the BIOS entry is set to the 990/12 and V6 990/12 (`~/ti990/v6/v6unix12.dsk`) runs to `Year:` (about 6 minutes, plus the testbench build) | Verilator 5, the /12 image, asm990 |
| `make top-bios10` | the same with the entry set to the 990/10 and V6 990/10 (`~/ti990/v6/v6unix10.dsk`) | Verilator 5, the /10 image, asm990 |
| `make bios-tests` | the BIOS on `tb_core` with the flash model: defaults, setup and save, boot from saved settings | Verilator 5, asm990 |
| `make sdimg` | the SD host tool `tools/sdimg.py`, on card files and through `sdspi` (`tb_sdimg`); must print `PASS` | Icarus |
| `make bootimg` | the boot-image tool `tools/bootimg.py`; must print `PASS` | none |
| `make m2` | milestone M2: `sim990-tests/privtest.asm` against the privilege rules of decisions 11 and 15 | asm990 |
| `make m3` | milestone M3: boot10a loads uboot from the V6 image, and uboot enters the Unix loader | V6 image |
| `make vl` | Verilator builds of the core testbench in `build/vl/` | Verilator 5 |
| `make vl-tests` | `core`, `core-waits`, `m2`, `m3` and `rtl-tests` on the Verilator builds | Verilator 5, asm990, sim990 |
| `python3 v6_to_date.py` | boots V6 until it asks for the date (about 2 minutes on Verilator; see below) | V6 image |
| `make m4` (or `python3 m4_rtl.py`) | milestone M4: V6 boots, logs in and passes the smoke test (about 1 h 45 min on Verilator; see below) | Verilator 5, V6 image |

A full check before a commit:

```
make check core core-waits m2 m3 rtl-tests sdimg bootimg
```

This takes a few minutes. A failing make target stops the run, so read the output from the top.

## The test kinds

### Unit tests (`tb/unit/`)

Self-checking testbenches for single modules. Each prints `PASS` or `FAIL` with a check count. Most compare against reference models written from sim990's C code, using random and directed cases. `tb_sdspi` runs the SD controller against the card model `tb/models/sdcard.v`, which also counts protocol violations; it takes about a minute. `tb_sdbus` does the same for the SD bus controller on `tb/models/sdcard4.v`, with five controller-card pairs; it takes about 7 minutes. `tb_disk` runs `disk.v` on `sdspi` and the card model, including each way the card can fail. `tb_fpu` runs the floating point unit on vectors that sim990's own `ibmfloat.c` computes: `sim/fpvec.c` is linked with it unchanged (from `$SIM990_SRC`, default `~/ti990/src/sim990`) and writes `build/fpu_vec.txt` first.

### Differential tests (`sw/core/`, `core_diff.py`)

Each test is an asm990 program placed in the 1 KB boot ROM at >FC00, with its LOAD vector at >FFFC. It ends with `IDLE` at mask 0. `core_diff.py` runs it on sim990 3.6.0 and on the RTL, then compares:

- PC, WP, ST, the opcode and R0–R15 before every instruction (sim990's `tr` trace against the testbench trace);
- a memory range after the run;
- for disk tests, the disk image after the run.

Directives are comment lines in the test:

| Line | Meaning |
|---|---|
| `* DUMP >0200 64` | memory to compare: start address and number of words (default >0100, 64) |
| `* DISK DS31` | attach a patterned image (`mkdisk.py`) at TPCS >F800, level 13, a separate copy for each side; the two images must be the same afterwards |
| `* NOTRACE` | compare memory (and disk) only. Use it when the instruction stream depends on device timing, as in disk tests that poll for completion |

Run one test with `python3 core_diff.py ../sw/core/t_disk.asm`, adding `--waits` for slow SRAM. On a difference it prints the first differing instruction with the two before it, or the first differing memory word. The files for each test are in `build/core/<test>/`: `sim990.trace`, `rtl.trace`, `sim990.log`, `rtl.log`, the listing and the dumps.

sim990 differs from the spec in places (spec §13.4); the tests avoid those cases rather than filter them out.

### RTL-only tests (`sw/rtl/`, `rtl_expect.py`)

These are for behaviour sim990 can't show: devices it lacks or runs on host time (real-time clock, 9902 timing, the test interrupt device), or cases where the spec differs from it on purpose. Directives:

| Line | Meaning |
|---|---|
| `* DUMP >0200 16` | memory range to dump at the end |
| `* EXPECT >0202 >0009` | expected word at an address; the value may also be a label of the test |
| `* PLUSARGS +conin_at=8000` | extra testbench options |
| `* CONIN abc` | console input (C escapes such as `\r`) |
| `* CONOUT HI\r\n` | the whole expected console output |

Run one test with `python3 rtl_expect.py ../sw/rtl/t_tty.asm`, adding `--waits` for slow SRAM. Its files are in `build/rtl/<test>/`.

### Milestones

- **M2** (`privtest_rtl.py`): runs privtest until it reaches its HANG loop, then checks the six records (saved PC, ST, error register, probe) against the spec.
- **M3** (`m3_rtl.py`): runs boot10a on a copy of the V6 image. It checks the hand-off at >00A8 (WP >0080, R0 >ABC0, R1 >F800, R2 >0800, R15 >00A8), then that the Unix loader starts at >8000.
- **M4** (`m4_rtl.py`): see below.

### Icarus and Verilator builds

The core testbench `tb/tb_core.v` builds with both simulators from the same sources. Under Verilator (`` `ifdef VERILATOR ``) it uses `tb/models/sram8_fast.v`, an untimed SRAM with no tri-state bus, instead of `sram8.v`.

| | Icarus (`build/*.vvp`) | Verilator (`build/vl/*`) |
|---|---|---|
| Speed | about 46,000 clocks a second | about 740,000 clocks a second |
| X (unknown) values | modelled | not modelled (two-state) |
| SRAM timing checks | yes | no |
| Use | the default for `make core`, `m2`, `m3`, `rtl-tests` | long runs (V6); `make vl-tests` |

The two give the same instruction and clock counts. On the V6 boot to `Year:` they agree on the clock count, the final state and the disk counts. Run the Icarus suite after RTL changes that could produce unknown values or touch the SRAM interface.

The runners take either kind of build with `--vvp FILE`: a name ending in `.vvp` runs under `vvp`, anything else runs directly.

### V6 boot to the date prompt (`v6_to_date.py`)

```
python3 v6_to_date.py                      # until "Year:", at most 3,000,000,000 clocks
python3 v6_to_date.py --maxcycles 200000000 --progress 10000000
```

- **Testbench:** it uses the Verilator build `build/vl/tb_core_v6` when `verilator` is on `PATH`, otherwise (or with `--icarus`) `build/tb_core_v6.vvp`. Either is brought up to date with make first. Both have the real-time clock ticking every 100,000 clocks (120 Hz at the board's 12 MHz).
- **Speed:** V6 reaches `Year:` after about 95 million clocks: about 2 minutes on Verilator, 34 minutes on Icarus. Ctrl-C stops a run and still writes the log.
- **While it runs:** a progress line every `--progress` clocks shows elapsed time, PC, WP, ST, the error register, console characters and disk sectors read/written. Console output goes to `build/v6run/console.txt` as it arrives.
- **The log:** `build/v6run/run.log` is short. It has the result, wall time, git revision, the final state, the last 16 instruction addresses, the last 8 progress lines and the last 1,000 console characters.

Options: `--stop TEXT` (up to 16 characters), `--maxcycles N`, `--progress N`, `--image FILE`, `--icarus`, `--vvp FILE`, `--pers N` (the personality code at the hard reset: 1 boots the 990/12 build `~/ti990/v6/v6unix12.dsk` on its TTY/EIA console, spec §17.24; 2 boots the 990/10 build `~/ti990/v6/v6unix10.dsk`, spec §17.25).

### M4: V6 login and smoke test (`m4_rtl.py`)

```
make m4                     # or: python3 m4_rtl.py
```

- **What it does:** it boots V6 on the RTL and runs the same dialogue and checks as `boot10a/tools/v6smoke.py` on sim990:
  - answers the date prompts and logs in as root;
  - runs `ls /`, `date`, compiles and runs `hello.c`, runs `make` (lex and cc for `romans`), runs `romans` on two numbers, then `ps` and `sync`;
  - checks each command's output against the same patterns as `v6smoke.py`.
- **How input is sent:** the dialogue runs inside the simulation (`tb_core +script=`; the record format is in `tb/tb_core.v`). Each answer or command goes as one line at 115,200 baud (8,680 clocks a character at 100 MHz). The testbench offers a character only when the console (the 9902, or the EIA under `--pers 1` and `--pers 2`) has taken the last one, as the console bridge's receive FIFO does on the board (decision 54).
- **The 990/12 build:** `python3 m4_rtl.py --pers 1 --image ~/ti990/v6/v6unix12.dsk --out build/m4_12` (about 2 h 30 min on Verilator).
- **The 990/10 build:** `python3 m4_rtl.py --pers 2 --image ~/ti990/v6/v6unix10.dsk --out build/m4_10`.
- **Testbench:** the Verilator build `build/vl/tb_core_v6` (`--icarus` for the other; much too slow for M4), on a copy of the image in `build/m4/`. `--vvp build/vl/tb_core_v6w3` runs it with the board's SRAM timing (3 clocks per byte cycle); `--out DIR` puts the image copy and logs elsewhere, so two runs can go at once.
- **Speed counters:** `tb_core` ends with a `speed:` line: clocks in IDLE, clocks with a memory request open, and memory accesses. Results in `docs/rtl1-core-spec.md` §17.14.
- **Stopping:** the run stops after the last command. It also stops if the console output stops matching for `--stall` clocks while a step waits (default 6,000,000,000), or at `--maxcycles` (15,000,000,000). `make` compiling `romans.c` alone takes over 1,500,000,000 clocks.
- **Output:** console text goes to `build/m4/console.txt` as it arrives. The short log `build/m4/run.log` has:
  - the result, wall time, revision and testbench;
  - one line per command (ok, BAD, no prompt after it, not reached) with its last output line;
  - the final summary and script step;
  - the last 16 instruction addresses and the last 8 progress lines;
  - the last 1,500 console characters.
- **Exit status:** 0 when every command gave the expected output.

Options: `--maxcycles N`, `--stall N`, `--progress N`, `--image FILE` (it needs the console-only `/etc/ttys`, `boot10a/README.md`), `--icarus`, `--vvp FILE`.

## Running the testbench by hand

```
make build/tb_core.vvp
vvp -n build/tb_core.vvp +rom=FILE.hex [options]
```

| Option | Meaning |
|---|---|
| `+rom=` | boot ROM, one hex word per line (512 lines) |
| `+ram=` | SRAM image, one hex word per line from address 0 |
| `+disk=` | sim990 disk image; it is written in place, so pass a copy |
| `+maxcycles=N` | stop after N clocks (default 2,000,000) |
| `+stoppc=XXXX` | stop when an instruction at this address starts |
| `+stopstr=TEXT` | stop when the console output ends with TEXT |
| `+progress=N` | a status line every N clocks, and the last 16 instruction addresses at the end |
| `+trace=FILE` | one line per instruction: PC, WP, ST, opcode, R0–R15 |
| `+dump=FILE +dumplo=XXXX +dumpwords=N` | memory dump at the end |
| `+conout=FILE`, `+conin=FILE` | console output and input |
| `+conin_at=N`, `+txclks=N`, `+rxgap=N` | console timing. A character is offered at least `rxgap` clocks after the last, and only when the 9902 has taken the last one (decision 54) |
| `+script=FILE` | console dialogue: wait for output, send input, stop (the format is in `tb/tb_core.v`; `m4_rtl.py` writes it) |
| `+scrstall=N` | stop when one script wait lasts more than N clocks |
| `+nmi_at=N` | pulse the NMI pin at clock N |

The run stops at `IDLE` with mask 0, at `+stoppc`, at `+stopstr`, at the script's end or stall, or at `+maxcycles`. It then prints a summary line: instructions, clocks, why it stopped, PC, WP, ST, panel lights and the error register. Further lines report the console and disk counts, and any SRAM timing violations; a run with violations counts as failed.

Builds: `build/tb_core.vvp` (SRAM_WAIT 1, clock tick every 2,000 clocks), `build/tb_core_w3.vvp` (SRAM_WAIT 3), `build/tb_core_v6.vvp` (clock tick every 100,000 clocks), and the same three under Verilator in `build/vl/` (`tb_core`, `tb_core_w3`, `tb_core_v6`), which run directly: `build/vl/tb_core +rom=FILE.hex ...`.

## Writing a disk image to an SD card (`tools/sdimg.py`)

The board reads its disk from a raw SD card: a header block, then one 990 sector per 512-byte block (decisions 52 and 53; layout in `docs/rtl1-core-spec.md` §11.2). A block volume (sector length 512, decision 80) fills each card block with one of its blocks. A 99115A boot image goes into a disk image with `tools/bootimg.py disk` (`docs/disk-programming.md` §8).

```
tools/sdimg.py write ~/ti990/v6/v6unix.dsk /dev/sdX     # asks you to type sdX; verifies after
tools/sdimg.py info /dev/sdX                            # show the volume header
tools/sdimg.py read /dev/sdX v6-from-card.dsk           # back to a sim990 image
tools/sdimg.py verify ~/ti990/v6/v6unix.dsk /dev/sdX
```

- Writing the device usually needs root (`sudo`).
- The tool refuses a device with a mounted file system. Unmount any automounted partitions first.
- The card's partition table is overwritten.
- `--base N` puts the volume at card block N. It must match the board's `base` for `sdspi`; the default is 0.
- A file in place of the device makes a card image, for simulation or for copying with another tool.

## Adding a test

- **Comparing with sim990:** put `t_name.asm` in `sw/core/` and `COPY regs.inc`. Use `AORG >FC00` with a LOAD vector `AORG >FFFC` / `DATA >0100,START`. End with `LIMI 0` / `IDLE`, add a `* DUMP` line, and `make core` picks it up.
- **RTL only:** put it in `sw/rtl/` with `COPY ../core/regs.inc` and `* EXPECT` lines; `make rtl-tests` picks it up.
- **Unit test:** put `tb_name.v` in `tb/unit/` and add it to `UNITS` in the Makefile.
- **Check the check:** a new test should fail when the RTL is broken. For the existing tests, faults were planted one at a time in a copy of the RTL and each was caught (spec §17).
