# Cmod A7-35T board build

The RTL 1 system (`rtl/tms99k_top.v`) on the Digilent Cmod A7-35T (decision 50): the 990/10A core with 512 KB of the board's SRAM, the console on the USB-UART, and the disk on an SD card on Pmod JA. The Cmod A7 is a test platform, not the target. The build uses Vivado 2022.2 on the development machine (decision 55).

| File | What |
|---|---|
| `cmoda7_top.v` | Board wrapper: MMCM for the core clock, reset, LOAD button, SRAM data pins, lights. The only file with Xilinx primitives |
| `cmoda7.xdc` | Pins (from Digilent's `Cmod-A7-Master.xdc`, rev. B), the clock, I/O timing |
| `build.tcl`, `build.sh` | Non-project Vivado build; output in `build/<MHz>mhz/` |
| `program.tcl` | Loads a bitstream over JTAG (lost at power-off) |
| `ila.tcl`, `ila_run.tcl` | Debug build with a Vivado ILA on the SD controller and the disk block port, and the script that loads it, arms it and saves the capture |
| `perf_run.tcl`, `perf_report.py` | Instruction timing: captures with the `perf` and `perfbram` builds, and the report by instruction |

## Build and load

```
board/cmoda7/build.sh                 # 100 MHz core, through the bitstream (about 5 minutes)
board/cmoda7/build.sh 75              # another core clock (MHz; 600 / MHz must be a valid MMCM divider)
board/cmoda7/build.sh 100 synth       # synthesis and its timing estimate only
board/cmoda7/build.sh program         # load build/100mhz/cmoda7.bit into the board over USB
```

`build.sh` sources `~/settings64.sh` (or `$VIVADO_SETTINGS`) if `vivado` isn't on the PATH. The build stops before the bitstream if timing isn't met. The reports are `timing.rpt`, `util.rpt`, `util_hier.rpt`, `datasheet.rpt` (pad delays), `drc.rpt` and `io.rpt`.

## Preparing the SD card

```
sudo tools/sdimg.py write ~/ti990/v6/v6unix.dsk /dev/sdX
```

See `sim/README.md`, "Writing a disk image to an SD card". The volume starts at card block 0; `SD_BASE` in `cmoda7_top.v` must match `--base`.

## Board connections

- **SD card on Pmod JA** (top row), PmodMicroSD pinout: JA1 CS, JA2 MOSI, JA3 MISO (internal pull-up), JA4 SCLK, 3.3 V and ground on JA6/JA5. Claude's choice; with another adapter, change the four `PACKAGE_PIN`s in `cmoda7.xdc`.
- **Console:** the Cmod A7's USB serial port (the second interface of its FTDI chip, usually `/dev/ttyUSB1` on Linux), 115,200 baud, 8N1, no flow control (decision 54). For example `picocom -b 115200 /dev/ttyUSB1`.
- **btn0:** reset of the whole system (the SD card is started again). **btn1:** LOAD, the 990 front-panel NMI: the boot ROM runs again.

## Lights

| Light | Meaning |
|---|---|
| LED 1 (`led[0]`) | heartbeat, about 0.75 Hz at 100 MHz: the clock runs and reset is over |
| LED 2 (`led[1]`) | SD card: on = volume header read; slow blink = card started but no valid header; fast blink = card start-up failed; off = starting |
| RGB red | disk write in progress |
| RGB yellow | disk read in progress |
| RGB green | the core is in IDLE (V6's idle loop) |
| RGB blue | console input dropped (FIFO full or framing error) |

Each RGB event is stretched to about 50 ms. Red, yellow and green show one at a time: a write wins over a read, and a read over IDLE (the user's request, 2026-12-14, because blue and green were hard to tell apart when flashing).

## Debugging the disk with the ILA

```
board/cmoda7/build.sh 100 ila         # build/100mhz_ila/: cmoda7.bit and the probes file cmoda7.ltx
```

`ila.tcl` adds an ILA (8192 samples) after synthesis. The probes are `sdspi`'s state, received byte, byte strobe, retry count, byte count and error; the block port (`b_req`, `b_we`, `b_done`, `b_err`, the handshakes, `b_lba`); `disk.v`'s state and memory request; the four SD pins; and the wrapper's `dbg_rd_long` (a disk read in progress for over 100 ms). The ILA build keeps state machines as written, so the state numbers are the RTL's.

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

Clock: 12 MHz into the MMCM, VCO 600 MHz, divided by 600 / `CORE_MHZ`. The other timing parameters follow `CORE_MHZ` (`cmoda7_top.v` header): `SRAM_WAIT` = ceil(`CORE_MHZ` × 22 / 1000), the real-time clock at 120 Hz, the UART at 115,200 baud, the 9902 timer at 64 µs per unit, the SD clock at 400 kHz during start-up and then at most 10 MHz.

The SRAM, UART, SD and button pins are not timed by Vivado (false paths in `cmoda7.xdc`): their protocols are many clocks long by design. The SRAM address and strobe registers are placed in the I/O blocks, so their pad timing is fixed. Check the SRAM budget from `datasheet.rpt` after a build:

- read: the address reaches the pins by *t*co (clock to pad, slowest `MemAdr`/`RamOEn`); the SRAM's access time (10 ns assumed; not yet confirmed for the board's part) brings data back; the input register needs it *t*su before the sampling edge, `SRAM_WAIT` clocks later. Required: *t*co + 10 ns + *t*su < `SRAM_WAIT` × period.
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
