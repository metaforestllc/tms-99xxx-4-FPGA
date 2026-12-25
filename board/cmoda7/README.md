# Cmod A7-35T board build

The RTL 1 system (`rtl/tms99k_top.v`) on the Digilent Cmod A7-35T (decision 50): the 990/10A core with 512 KB of the board's SRAM, the console on the USB-UART, and the disk on an SD card on Pmod JA in 4-bit SD bus mode (decision 59). The Cmod A7 is a test platform, not the target. The build uses Vivado 2022.2 on the development machine (decision 55).

| File | What |
|---|---|
| `cmoda7_top.v` | Board wrapper: MMCM for the core clock, reset, LOAD button, SRAM data pins, lights. The only file with Xilinx primitives |
| `cmoda7.xdc` | Pins (from Digilent's `Cmod-A7-Master.xdc`, rev. B), the clock, I/O timing |
| `build.tcl`, `build.sh` | Non-project Vivado build; output in `build/<MHz>mhz/` |
| `program.tcl` | Loads a bitstream over JTAG (lost at power-off) |
| `flash.tcl` | Writes a bitstream to the quad-SPI configuration flash, which the FPGA loads at power-on |
| `ila.tcl`, `ila_run.tcl` | Debug build with a Vivado ILA on the SD controller and the disk block port, and the script that loads it, arms it and saves the capture |
| `perf_run.tcl`, `perf_report.py` | Instruction timing: captures with the `perf` and `perfbram` builds, and the report by instruction |

## Build and load

```
board/cmoda7/build.sh                 # 100 MHz core, through the bitstream (about 5 minutes)
board/cmoda7/build.sh 120             # 120 MHz core (meets timing since 2026-12-15; the SD clock is then 20 MHz)
board/cmoda7/build.sh 75              # another core clock (MHz; 600 / MHz must be a valid MMCM divider)
board/cmoda7/build.sh 100 synth       # synthesis and its timing estimate only
board/cmoda7/build.sh 100 bram        # 192 KB of block RAM as main memory instead of the SRAM, build/100mhz_bram/
board/cmoda7/build.sh program         # load build/100mhz/cmoda7.bit into the board over USB
board/cmoda7/build.sh program 100 bram   # the same for another build step's bitstream
board/cmoda7/build.sh flash           # write build/100mhz/cmoda7.bit to the configuration flash
board/cmoda7/build.sh flash 120       # the 120 MHz build: what the flash holds (decision 62)
board/cmoda7/build.sh flashimg hello.bin   # a 99115A boot image (tools/bootimg.py flash) to >3C0000
```

### Starting from the flash

`build.sh flash [MHZ] [STEP] [PART]` writes that build's bitstream to the board's quad-SPI flash, verifies it, and has the FPGA load it from the flash at once, as it will at every power-on. No JTAG is needed after that. By decision 60 the flash holds the normal build (`build.sh` with no step: SRAM, workspace cache, 4-bit SD). Loading another bitstream over JTAG (`program`) doesn't change the flash; the flash bitstream comes back at the next power-on or after pressing the PROG button.

After a power-on the boot ROM prints the memory size and the date prompt straight away. If the terminal was opened later, press Enter to see the prompt again.

`PART` is Vivado's name for the flash chip. The default, `mx25l3273f-spi-x1_x2_x4` (Macronix MX25L3273F, 4 MB), is what Vivado read from this board's chip ID. Vivado checks the ID before it erases anything and stops if it doesn't match the part named, so a wrong name writes nothing; its error message names the part it found. The script lists candidates when the name is unknown. The bitstream is written for quad-SPI loading at 33 MHz (`cmoda7.xdc`), which takes well under a second.

`build.sh` sources `~/settings64.sh` (or `$VIVADO_SETTINGS`) if `vivado` isn't on the PATH. If timing misses after routing, the build runs one post-route `phys_opt_design -directive AggressiveExplore` pass (Claude's choice, 2026-12-16; it took the 120 MHz build from −0.019 ns to +0.155 ns); builds that meet timing skip it. The build stops before the bitstream if timing still isn't met. The reports are `timing.rpt`, `util.rpt`, `util_hier.rpt`, `datasheet.rpt` (pad delays), `drc.rpt` and `io.rpt`.

## Preparing the SD card

```
sudo tools/sdimg.py write ~/ti990/v6/v6unix.dsk /dev/sdX
```

See `sim/README.md`, "Writing a disk image to an SD card". The volume starts at card block 0; `SD_BASE` in `cmoda7_top.v` must match `--base`.

## Board connections

- **SD card on Pmod JA**, Digilent PmodMicroSD (the user's adapter) in the 12-pin socket: JA1 DAT3, JA2 CMD, JA3 DAT0, JA4 CLK, JA7 DAT1, JA8 DAT2, 3.3 V and ground on JA6/JA5 and JA12/JA11. CMD and DAT0–DAT3 have the FPGA's internal pull-ups. JA9 (card detect) and JA10 aren't used. In SPI mode (`SD_MODE` = 0 in `cmoda7_top.v`) the same pins are CS, MOSI, MISO and SCLK. The SD clock is 25 MHz in 4-bit mode (`SD_BUS` = ceil(`CORE_MHZ` / 50) system clocks per half period) and 10 MHz in SPI mode.
- **A card that has run in SPI mode stays in SPI mode until it loses power.** Loading a 4-bit bitstream over JTAG after an SPI one (`SD_MODE` = 0, or any build before 2026-12-14) leaves the card deselected: `sdbus` gets no answer to CMD8 and CMD55 and gives up (LED 2 blinks fast). Take the card out and put it back, then press btn0. A power-on start (from the flash, or after unplugging USB) has no such problem.
- **Console:** the Cmod A7's USB serial port (the second interface of its FTDI chip, usually `/dev/ttyUSB1` on Linux), 115,200 baud, 8N1, no flow control (decision 54). For example `picocom -b 115200 /dev/ttyUSB1`.
- **btn0:** reset of the whole system (the SD card is started again). **btn1:** LOAD, the 990 front-panel NMI: the boot ROM runs again.

## Lights

| Light | Meaning |
|---|---|
| LED 1 (`led[0]`) | heartbeat, about 0.75 Hz at 100 MHz: the clock runs and reset is over |
| LED 2 (`led[1]`) | SD card: on = volume header read on the 4-bit bus; on with a short dark gap every 1.3 s = volume header read on the 1-bit bus (the 4-bit start failed, or SPI mode); slow blink = card started but no valid header; fast blink = card start-up failed; off = starting |
| RGB red | disk write in progress |
| RGB yellow | disk read in progress |
| RGB green | the core is in IDLE (V6's idle loop) |
| RGB blue | console input dropped (FIFO full or framing error) |

Each RGB event is stretched to about 50 ms. Red, yellow and green show one at a time: a write wins over a read, and a read over IDLE (the user's request, 2026-12-14, because blue and green were hard to tell apart when flashing).

## Debugging the disk with the ILA

```
board/cmoda7/build.sh 100 ila         # build/100mhz_ila/: cmoda7.bit and the probes file cmoda7.ltx
```

`ila.tcl` adds an ILA (8192 samples) after synthesis. With `sdbus` (the default), the SD probes are its command and data states, error, timeout count, nibble count, command index, bit count, data error, response check, bus width, and CMD and DAT as driven and as read. With `sdspi` they are its state, received byte, byte strobe, retry count, byte count and error. Then, for both: the block port (`b_req`, `b_we`, `b_done`, `b_err`, the handshakes, `b_lba`); `disk.v`'s state and memory request; the SD pins; and the wrapper's `dbg_rd_long` (a disk read in progress for over 100 ms). The ILA build keeps state machines as written, so the state numbers are the RTL's.

```
cd board/cmoda7
vivado -mode batch -source ila_run.tcl -tclargs build/100mhz_ila/cmoda7.bit build/100mhz_ila/cmoda7.ltx OUT.csv [MINUTES] [now]
```

It triggers on `dbg_rd_long` or `b_err`. Other modes: `snap` and `seq` (see the script's header). By default it loads the bitstream first and keeps a sample only when an SPI byte completes or a block-port signal changes, so the window covers the last dozen or so transfers. With `now` it does not load, and keeps every clock: use it on a board that is already stuck. The capture is written as CSV.

## Measuring instruction times (the perf build)

```
board/cmoda7/build.sh 100 perf        # build/100mhz_perf/: the wrapper with PERF = 1 and an ILA on its records
cd board/cmoda7
vivado -mode batch -source perf_run.tcl -tclargs build/100mhz_perf/cmoda7.bit build/100mhz_perf/cmoda7.ltx PREFIX COUNT GAP_S [load]
python3 perf_report.py PREFIX_*.csv [--top N]
```

`build.sh 100 perfbram` is the same build with 128 KB of block RAM as main memory in place of the SRAM (`MEM_KB` = 128, spec §9.2), in `build/100mhz_perfbram/`. V6 boots with `Mem..128KB`; it is for speed measurements only (spec §17.17).

With `PERF` = 1 the wrapper keeps one record per instruction, taken at each decode (`dbg_start` from the system top): the instruction's address and opcode, the clocks until the next instruction's decode (its execution, the next fetch, and any interrupt context switch in between), the core's memory accesses in that time, the workspace reads the cache answered, and whether the CPU idled. The ILA stores one sample per record, so a capture is 8192 consecutive instructions. `perf_run.tcl` takes COUNT captures GAP_S seconds apart (with `load` it loads the bitstream first); `perf_report.py` groups them by mnemonic and addressing mode. The clock count stops at 65,535, so records that idled are counted apart and their waiting is a lower bound.

## Start-up order

The core and its devices stay in reset until `sdspi` has started the card and read the volume header, or has given up. Otherwise the boot ROM's first disk command (restore, then a wait for the unit's attention bit) would meet a unit that isn't there yet and wait for ever. This is Claude's proposal (`rtl/tms99k_top.v`). Without a card, the core starts after `sdspi` gives up (about 1 s). The boot ROM's restore then gets "unit not there", and the ROM waits in its attention loop (>FCD8) for ever, as it would on a 990 with no drive; LED 2 blinks fast.

## Timing and the SRAM

Clock: 12 MHz into the MMCM, VCO 600 MHz, divided by 600 / `CORE_MHZ`. The other timing parameters follow `CORE_MHZ` (`cmoda7_top.v` header): `SRAM_WAIT` = ceil(`CORE_MHZ` × 22 / 1000), the real-time clock at 120 Hz, the UART at 115,200 baud, the 9902 timer at 64 µs per unit, the SD clock at 400 kHz during start-up and then at most 25 MHz on the SD bus (10 MHz in SPI mode).

The SRAM, UART, SD and button pins are not timed by Vivado (false paths in `cmoda7.xdc`): their protocols are many clocks long by design. The SRAM address and strobe registers are placed in the I/O blocks, so their pad timing is fixed. Check the SRAM budget from `datasheet.rpt` after a build:

- read: the address reaches the pins by *t*co (clock to pad, slowest `MemAdr`/`RamOEn`); the SRAM's access time (10 ns: the board's part is an ISSI IS61WV5128BLL-10BLI) brings data back; the input register needs it *t*su before the sampling edge, `SRAM_WAIT` clocks later. Required: *t*co + 10 ns + *t*su < `SRAM_WAIT` × period.
- write: `RamWEn` is low for `SRAM_WAIT` clocks with address and data held one clock either side.

### Results, 2026-12-14 (100 MHz)

| | |
|---|---|
| Worst setup slack | +0.506 ns (critical path: MPY through the DSP block in `muldiv` to the flags) |
| Worst hold slack | +0.036 ns |
| LUTs | 4,111 of 20,800 (core 2,306) |
| Registers | 2,439 of 41,600 |
| Block RAM | one RAMB18 (the console FIFO); the boot ROM is 93 LUTs of logic |
| DSP | 4 (MPY 1, disk geometry 3) |
| SRAM read budget | *t*co 11.1 ns + 10 ns + *t*su 3.4 ns = 24.5 ns, against 30 ns (`SRAM_WAIT` = 3): about 5.5 ns margin |
| Netlist simulation | PASS: `netlist_sim.sh` runs the routed netlist in xsim with the V6 card; "Mem." on the UART pin at 116.5 ms of board time, 142 card reads, no violations (about 2.5 hours) |

First run on the board (2026-12-14): the 100 MHz bitstream, loaded over JTAG, booted V6 from the SD card (written with `tools/sdimg.py`) to the date prompt: `Mem........512KB`, `Initialize Date/Time`, `Year:` on `/dev/ttyUSB1` at 115,200 baud. Not yet done on the board: answering the prompts and running V6 further.

x12 with the FPU again (decision 88, 2026-12-18): `build.sh 80 x12` (15,176 LUTs, slack +0.667 ns), loaded over JTAG, booted V6 990/12 (`v6unix12.dsk`) from the BIOS with entry 1 set to the 990/12 for that boot only (not saved): date prompts, login as root, `date`, `ls -l /`, `ps`, `sync`. The flash still holds x12nf (decision 76).

Decision 88 on the board (2026-12-18; with `fpu99.v`, now merged into `fpu.v` under decision 90): the same x12 bitstream, over JTAG, booted `sw/board/fp99brd.asm` from the SD card (`~/ti990/board/fp99brd.dsk`) with entry 1 set to 99115A, MID 1, mapper 2 for that boot only: 1,200 cases natively and through the 99110A ROM in Macrostore, `cases 04B0  differ 0000`, OK.

Decision 90 build, in the flash (2026-12-18): `build.sh 80 x12` of commit d9683ed (15,006 LUTs, worst setup slack +0.143 ns, hold +0.030 ns). Over JTAG, `fp99brd` gave `cases 04B0  differ 0000`, OK. The user asked for the flash to be updated: `build.sh flash 80 x12` wrote and verified it, replacing the x12nf build of decision 76.

x12 at 100 MHz (2026-12-18; spec §17.48): `build.sh 100 x12`, 15,098 LUTs, worst setup slack +0.018 ns, hold +0.042 ns. Over JTAG, `fp99brd` gave `cases 04B0  differ 0000`, OK. V6 990/12 (`v6unix12.dsk`) booted from the BIOS with entry 1 set to the 990/12 for that boot only: date prompts, login root, `date` (the clock running), `ls -l /`, `ps`, `sync`. Written to the flash at the user's request (decision 92), replacing the 80 MHz build.

x12 at 96 MHz (2026-12-18, the user's request): `build.sh 96 x12` (600 / 96 = 6.25, a valid MMCM divider; the real-time clock divides exactly, the UART is within 0.04 %), 15,053 LUTs, worst setup slack +0.353 ns, hold +0.046 ns. Over JTAG it booted V6 990/12: date prompts, login root, `date` (the clock running), `ls -l /`, `ps`, `sync`, with clean console output. Vivado's optimisation directives at 100 MHz gave at most +0.046 ns (synthesis retiming +0.035 ns), so the margin there has to come from the RTL. With BIOS 0.2 (decision 93), commit c25d4d7, it was checked the same way and written to the flash (decision 94). BIOS 0.3 (decision 95), commit 10b9957, replaced it in the flash after the same checks (decision 96). BIOS 0.5 (decision 98), commit 6ec3883, replaced that on 2026-12-24 (slack +0.190 ns, hold +0.047 ns) after the same checks (decision 99).
