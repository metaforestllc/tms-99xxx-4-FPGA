# sim/Makefile - RTL simulation and lint (docs/rtl1-core-spec.md §12).
#
#   make unit     build and run every unit test; fails if any does not PASS
#   make lint     Verilator --lint-only -Wall on every RTL module
#   make check    lint + unit
#   make tb_alu   one unit test (also tb_muldiv, tb_fpu, tb_mapper, tb_sram16, tb_con_uart, tb_sdspi, tb_sdbus, tb_disk, tb_spiflash)
#   make core     sw/core tests on sim990 and the RTL, compared (core-waits: slow SRAM)
#   make m2       privtest on the RTL, checked against the spec (M2)
#   make m3       boot10a loads uboot from the V6 disk image on the RTL (M3)
#   python3 v6_to_date.py  boot V6 on the RTL until "Year:"; log in build/v6run/run.log
#   make m4       V6 login and smoke test on the RTL (M4, Verilator); log in build/m4/run.log
#   make top      the board's system (tms99k_top) on pin-level models: M3 over the SD bus (Icarus)
#   make top-date the same, V6 to "Year:" (Verilator)
#   make top-bios the same, through the BIOS (hard reset, BIOS, boot10a, V6)
#   make top-bios12 the same with the x12 step, a BIOS preset set to the 990/12 and V6 990/12
#   make top-bios10 the same with preset 1 set to the 990/10 and V6 990/10
#   make bios-tests  the BIOS's scenarios on tb_core (Verilator): defaults, setup and save, saved
#   make sdimg    the SD host tool (tools/sdimg.py), alone and through sdspi
#   make bootimg  the boot-image tool (tools/bootimg.py)
#   make rtl-tests  sw/rtl tests, RTL only, checked against their EXPECT lines
#   make rtl-nofpu  sw/rtl/nofpu tests on tb_core built without the FPU (FPU = 0)
#   make vl       Verilator builds of tb_core (build/vl/: tb_core, tb_core_w3, tb_core_v6)
#   make vl-tests core, core-waits, m2, m3 and rtl-tests on the Verilator builds
#   make clean

RTL   := ../rtl
TBU   := ../tb/unit
BUILD := build

IVERILOG := iverilog -g2005 -Wall -I$(RTL)
VVP      := vvp -n
VERILATOR := verilator --lint-only -Wall -I$(RTL)

# Unit test -> RTL files it needs.
UNITS        := tb_alu tb_muldiv tb_fpu tb_fpu99 tb_mapper tb_sram16 tb_con_uart tb_sdspi tb_sdbus tb_disk tb_memsys tb_spiflash
tb_alu_SRC    := $(RTL)/alu.v $(RTL)/jcond.v
tb_muldiv_SRC := $(RTL)/muldiv.v
tb_fpu_SRC    := $(RTL)/fpu.v
tb_fpu99_SRC  := $(RTL)/fpu.v
tb_mapper_SRC := $(RTL)/mapper.v
tb_sram16_SRC := $(RTL)/sram16.v ../tb/models/sram8.v
tb_con_uart_SRC := $(RTL)/con_uart.v
tb_sdspi_SRC := $(RTL)/sdspi.v ../tb/models/sdcard.v
tb_sdbus_SRC := $(RTL)/sdbus.v ../tb/models/sdcard4.v
tb_disk_SRC  := $(RTL)/disk.v $(RTL)/sdspi.v ../tb/models/sdcard.v
tb_memsys_SRC := $(RTL)/memsys.v $(RTL)/sram16.v ../tb/models/sram8.v
tb_spiflash_SRC := $(RTL)/spiflash.v ../tb/models/spiflash_mx.v

# RTL modules linted on their own (top = file name), and the core with its submodules.
LINT_MODULES := alu jcond muldiv fpu mapper sram16 crusys intctl rtclock tms9902 eia irqroute con_uart disk sdspi sdbus spiflash
MEM_RTL      := $(RTL)/memsys.v $(RTL)/sram16.v
CORE_RTL     := $(RTL)/core.v $(RTL)/alu.v $(RTL)/jcond.v $(RTL)/muldiv.v $(RTL)/fpu.v
TOP_RTL      := $(RTL)/tms99k_top.v $(CORE_RTL) $(RTL)/mapper.v $(MEM_RTL) $(RTL)/crusys.v \
                $(RTL)/intctl.v $(RTL)/rtclock.v $(RTL)/tms9902.v $(RTL)/eia.v $(RTL)/console.v \
                $(RTL)/irqroute.v $(RTL)/spiflash.v $(RTL)/con_uart.v \
                $(RTL)/disk.v $(RTL)/sdspi.v $(RTL)/sdbus.v

# Core tests against sim990 (asm990 sources).
CORE_TESTS   := $(sort $(wildcard ../sw/core/t_*.asm))
RTL_TESTS    := $(sort $(wildcard ../sw/rtl/t_*.asm))

.PHONY: all check unit lint core core-waits m2 m3 m4 top top-date top-bios top-bios12 top-bios10 bios-tests sdimg bootimg rtl-tests rtl-nofpu vl vl-tests clean $(UNITS)

all: check

check: lint unit

unit: $(UNITS)

$(BUILD):
	mkdir -p $@

$(BUILD)/%.vvp: $(TBU)/%.v $(wildcard $(RTL)/*.v $(RTL)/*.vh ../tb/models/*.v) | $(BUILD)
	$(IVERILOG) -s $* -o $@ $< $($*_SRC)

$(UNITS): %: $(BUILD)/%.vvp
	@$(VVP) $< > $(BUILD)/$*.log 2>&1; grep -qx PASS $(BUILD)/$*.log \
	  && echo "$*: PASS ($$(grep -m1 'checks' $(BUILD)/$*.log))" \
	  || { cat $(BUILD)/$*.log; echo "$*: FAIL"; exit 1; }

# fpu vectors from sim990's own floating point (fpvec.c, spec §6.8).
SIM990_SRC ?= $(HOME)/ti990/src/sim990
$(BUILD)/fpvec: fpvec.c $(SIM990_SRC)/ibmfloat.c | $(BUILD)
	cc -O2 -DUNIX -DLINUX -DANSICRT -I$(SIM990_SRC) -o $@ fpvec.c $(SIM990_SRC)/ibmfloat.c
$(BUILD)/fpu_vec.txt: $(BUILD)/fpvec
	$< 4000 > $@
$(BUILD)/tb_fpu.vvp: $(BUILD)/fpu_vec.txt

# fpu99 vectors from the model of the 99110A ROM (decision 88).
$(BUILD)/fpu99_vec.txt: fp99vec.py fp99model.py | $(BUILD)
	python3 fp99vec.py 3000 > $@
$(BUILD)/tb_fpu99.vvp: $(BUILD)/fpu99_vec.txt

lint:
	@for m in $(LINT_MODULES); do \
	  $(VERILATOR) --top-module $$m $(RTL)/$$m.v || exit 1; \
	  echo "lint $$m: clean"; \
	done
	@$(VERILATOR) --top-module core $(CORE_RTL) && echo "lint core: clean"
	@$(VERILATOR) -GISA12=1 --top-module core $(CORE_RTL) && echo "lint core (ISA12=1): clean"
	@$(VERILATOR) -GISA12=1 -GFPU=0 --top-module core $(CORE_RTL) && echo "lint core (ISA12=1, FPU=0): clean"
	@$(VERILATOR) --top-module memsys $(MEM_RTL) && echo "lint memsys: clean"
	@$(VERILATOR) --top-module tms99k_top $(TOP_RTL) && echo "lint tms99k_top: clean"

# Core testbench with the simple test memory and the mapper.
TB_CORE_SRC := ../tb/tb_core.v ../tb/models/sram8.v $(CORE_RTL) $(RTL)/mapper.v $(MEM_RTL) $(RTL)/crusys.v $(RTL)/intctl.v $(RTL)/rtclock.v $(RTL)/tms9902.v $(RTL)/eia.v $(RTL)/console.v $(RTL)/irqroute.v $(RTL)/spiflash.v $(RTL)/disk.v ../tb/models/blkimg.v ../tb/models/spiflash_mx.v

$(BUILD)/tb_core.vvp: $(TB_CORE_SRC) $(wildcard $(RTL)/*.vh) | $(BUILD)
	$(IVERILOG) -s tb_core -o $@ $(TB_CORE_SRC)

# The same with a slower SRAM: 3 clocks per byte cycle.
$(BUILD)/tb_core_w3.vvp: $(TB_CORE_SRC) $(wildcard $(RTL)/*.vh) | $(BUILD)
	$(IVERILOG) -s tb_core -Ptb_core.SRAM_WAIT=3 -o $@ $(TB_CORE_SRC)

# Main memory in block RAM, 128 KB (memsys MEM_KB, spec §9.2).
$(BUILD)/tb_core_b128.vvp: $(TB_CORE_SRC) $(wildcard $(RTL)/*.vh) | $(BUILD)
	$(IVERILOG) -s tb_core -Ptb_core.MEM_KB=128 -o $@ $(TB_CORE_SRC)

# Without the FPU (FPU = 0, the T20 image option).
$(BUILD)/tb_core_nf.vvp: $(TB_CORE_SRC) $(wildcard $(RTL)/*.vh) | $(BUILD)
	$(IVERILOG) -s tb_core -Ptb_core.FPU=0 -o $@ $(TB_CORE_SRC)

# For V6 runs: the real-time clock at 120 Hz of a 12 MHz board clock.
$(BUILD)/tb_core_v6.vvp: $(TB_CORE_SRC) $(wildcard $(RTL)/*.vh) | $(BUILD)
	$(IVERILOG) -s tb_core -Ptb_core.RTC_DIV=100000 -o $@ $(TB_CORE_SRC)

# Run every core test on sim990 and the RTL and compare (needs asm990, sim990).
core: $(BUILD)/tb_core.vvp
	python3 core_diff.py $(CORE_TESTS)

# The same with random memory wait states.
core-waits: $(BUILD)/tb_core_w3.vvp
	python3 core_diff.py --waits $(CORE_TESTS)

m2: $(BUILD)/tb_core.vvp
	python3 privtest_rtl.py

m3: $(BUILD)/tb_core.vvp
	python3 m3_rtl.py

m4:
	python3 m4_rtl.py

# The SD host tool on card files, then a card it wrote read and written
# through sdspi (tb_sdimg) and read back by the tool.
$(BUILD)/tb_sdimg.vvp: $(TBU)/tb_sdimg.v $(RTL)/sdspi.v ../tb/models/sdcard.v | $(BUILD)
	$(IVERILOG) -s tb_sdimg -o $@ $^

sdimg: $(BUILD)/tb_sdimg.vvp
	python3 sdimg_test.py

bootimg:
	python3 bootimg_test.py

rtl-tests: $(BUILD)/tb_core.vvp $(BUILD)/tb_core_w3.vvp
	python3 rtl_expect.py $(RTL_TESTS)
	python3 rtl_expect.py --waits $(RTL_TESTS)

rtl-nofpu: $(BUILD)/tb_core_nf.vvp
	python3 rtl_expect.py --vvp $(BUILD)/tb_core_nf.vvp $(sort $(wildcard ../sw/rtl/nofpu/t_*.asm))

# Verilator builds of the same testbench: about 16 times faster than Icarus,
# for long runs (V6). Two-state, and the SRAM model is untimed
# (sram8_fast.v), so X propagation and SRAM timing are checked only in the
# Icarus builds. Each build has its own object directory.
VL_SRC   := $(filter-out ../tb/models/sram8.v,$(TB_CORE_SRC)) ../tb/models/sram8_fast.v
VL_BUILD := verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style -j 0 \
            --top-module tb_core -I$(RTL)
VL_BINS  := $(BUILD)/vl/tb_core $(BUILD)/vl/tb_core_w3 $(BUILD)/vl/tb_core_v6

vl: $(VL_BINS)

$(BUILD)/vl/tb_core: $(VL_SRC) $(wildcard $(RTL)/*.vh)
	mkdir -p $(BUILD)/vl/obj_core
	$(VL_BUILD) -Mdir $(BUILD)/vl/obj_core -o tb_core $(VL_SRC) >$(BUILD)/vl_core.log 2>&1 || (tail -20 $(BUILD)/vl_core.log; exit 1)
	cp $(BUILD)/vl/obj_core/tb_core $@

$(BUILD)/vl/tb_core_w3: $(VL_SRC) $(wildcard $(RTL)/*.vh)
	mkdir -p $(BUILD)/vl/obj_w3
	$(VL_BUILD) -GSRAM_WAIT=3 -Mdir $(BUILD)/vl/obj_w3 -o tb_core_w3 $(VL_SRC) >$(BUILD)/vl_w3.log 2>&1 || (tail -20 $(BUILD)/vl_w3.log; exit 1)
	cp $(BUILD)/vl/obj_w3/tb_core_w3 $@

$(BUILD)/vl/tb_core_v6: $(VL_SRC) $(wildcard $(RTL)/*.vh)
	mkdir -p $(BUILD)/vl/obj_v6
	$(VL_BUILD) -GRTC_DIV=100000 -Mdir $(BUILD)/vl/obj_v6 -o tb_core_v6 $(VL_SRC) >$(BUILD)/vl_v6.log 2>&1 || (tail -20 $(BUILD)/vl_v6.log; exit 1)
	cp $(BUILD)/vl/obj_v6/tb_core_v6 $@

# The V6 build with 128 KB of block RAM as main memory (spec §9.2).
$(BUILD)/vl/tb_core_v6b128: $(VL_SRC) $(wildcard $(RTL)/*.vh)
	mkdir -p $(BUILD)/vl/obj_v6b128
	$(VL_BUILD) -GRTC_DIV=100000 -GMEM_KB=128 -Mdir $(BUILD)/vl/obj_v6b128 -o tb_core_v6b128 $(VL_SRC) >$(BUILD)/vl_v6b128.log 2>&1 || (tail -20 $(BUILD)/vl_v6b128.log; exit 1)
	cp $(BUILD)/vl/obj_v6b128/tb_core_v6b128 $@

# The V6 build with the board's SRAM timing (3 clocks per byte cycle at 100 MHz).
$(BUILD)/vl/tb_core_v6w3: $(VL_SRC) $(wildcard $(RTL)/*.vh)
	mkdir -p $(BUILD)/vl/obj_v6w3
	$(VL_BUILD) -GRTC_DIV=100000 -GSRAM_WAIT=3 -Mdir $(BUILD)/vl/obj_v6w3 -o tb_core_v6w3 $(VL_SRC) >$(BUILD)/vl_v6w3.log 2>&1 || (tail -20 $(BUILD)/vl_v6w3.log; exit 1)
	cp $(BUILD)/vl/obj_v6w3/tb_core_v6w3 $@

vl-tests: $(VL_BINS)
	python3 core_diff.py --vvp $(BUILD)/vl/tb_core $(CORE_TESTS)
	python3 core_diff.py --vvp $(BUILD)/vl/tb_core_w3 $(CORE_TESTS)
	python3 privtest_rtl.py --vvp $(BUILD)/vl/tb_core
	python3 m3_rtl.py --vvp $(BUILD)/vl/tb_core
	python3 rtl_expect.py --vvp $(BUILD)/vl/tb_core $(RTL_TESTS)
	python3 rtl_expect.py --vvp $(BUILD)/vl/tb_core_w3 $(RTL_TESTS)

# The board's system top on pin-level models (tb/tb_top.v): SRAM, SD card
# (SPI) and UART bit by bit. The Icarus build holds the first 8192 card
# blocks, enough for M3; the Verilator build the whole V6 card.
TB_TOP_SRC := ../tb/tb_top.v ../tb/models/sdcard.v ../tb/models/sdcard4.v ../tb/models/spiflash_mx.v $(TOP_RTL)

$(BUILD)/top/tb_top_m3.vvp: $(TB_TOP_SRC) ../tb/models/sram8.v $(wildcard $(RTL)/*.vh)
	mkdir -p $(BUILD)/top
	$(IVERILOG) -s tb_top -Ptb_top.NBLK=8192 -o $@ $(TB_TOP_SRC) ../tb/models/sram8.v

$(BUILD)/vl/tb_top: $(TB_TOP_SRC) ../tb/models/sram8_fast.v $(wildcard $(RTL)/*.vh)
	mkdir -p $(BUILD)/vl/obj_top
	$(VL_BUILD:tb_core=tb_top) -Mdir $(BUILD)/vl/obj_top -o tb_top $(TB_TOP_SRC) ../tb/models/sram8_fast.v >$(BUILD)/vl_top.log 2>&1 || (tail -20 $(BUILD)/vl_top.log; exit 1)
	cp $(BUILD)/vl/obj_top/tb_top $@

top: $(BUILD)/top/tb_top_m3.vvp
	python3 top_rtl.py

top-date: $(BUILD)/vl/tb_top
	python3 top_rtl.py --date

# The BIOS (spec §10.8): its overlay image, its scenarios on tb_core
# (bios_rtl.py), and V6 to "Year:" through the BIOS on the system top, with a
# faster line clock so the BIOS's 3 s boot delay is 36M clocks.
$(BUILD)/bios/bios.hex: ../bios/bios.asm ../bios/mkbios.py
	mkdir -p $(BUILD)/bios
	asm990 -m 10A -I ../bios -l $(BUILD)/bios/bios.lst -o $(BUILD)/bios/bios.obj ../bios/bios.asm >/dev/null
	python3 ../bios/mkbios.py $(BUILD)/bios/bios.obj $@

bios-tests: $(BUILD)/vl/tb_core
	python3 bios_rtl.py --vl

$(BUILD)/vl/tb_top_bios: $(TB_TOP_SRC) ../tb/models/sram8_fast.v $(wildcard $(RTL)/*.vh) $(BUILD)/bios/bios.hex
	mkdir -p $(BUILD)/vl/obj_top_bios
	$(VL_BUILD:tb_core=tb_top) -GBIOS_EN=1 -GBIOS='"$(abspath $(BUILD)/bios/bios.hex)"' -GRTC_DIV=100000 \
	  -Mdir $(BUILD)/vl/obj_top_bios -o tb_top $(TB_TOP_SRC) ../tb/models/sram8_fast.v >$(BUILD)/vl_top_bios.log 2>&1 || (tail -20 $(BUILD)/vl_top_bios.log; exit 1)
	cp $(BUILD)/vl/obj_top_bios/tb_top $@

top-bios: $(BUILD)/vl/tb_top_bios
	python3 top_rtl.py --date --bin $(BUILD)/vl/tb_top_bios

# The board's x12 step on the system top: ISA12, personality codes 0, 1,
# 2 and 4. The console types CR, 1 CR, 1 CR, CR, CR, B CR, CR into the BIOS (preset 1 becomes the
# 990/12 from the SD card, then boot) and V6 990/12 runs to "Year:";
# top-bios10 types CR, 1 CR, 2 CR, CR, CR, B CR, CR and runs V6 990/10 the same way.
$(BUILD)/vl/tb_top_x12: $(TB_TOP_SRC) ../tb/models/sram8_fast.v $(wildcard $(RTL)/*.vh) $(BUILD)/bios/bios.hex
	mkdir -p $(BUILD)/vl/obj_top_x12
	$(VL_BUILD:tb_core=tb_top) -GBIOS_EN=1 -GBIOS='"$(abspath $(BUILD)/bios/bios.hex)"' -GRTC_DIV=100000 \
	  -GISA12=1 -GPERS_OK=23 \
	  -Mdir $(BUILD)/vl/obj_top_x12 -o tb_top $(TB_TOP_SRC) ../tb/models/sram8_fast.v >$(BUILD)/vl_top_x12.log 2>&1 || (tail -20 $(BUILD)/vl_top_x12.log; exit 1)
	cp $(BUILD)/vl/obj_top_x12/tb_top $@

top-bios12: $(BUILD)/vl/tb_top_x12
	python3 top_rtl.py --date --bin $(BUILD)/vl/tb_top_x12 --keys '\r1\r1\r\r\rB\r\r' $(HOME)/ti990/v6/v6unix12.dsk

top-bios10: $(BUILD)/vl/tb_top_x12
	python3 top_rtl.py --date --bin $(BUILD)/vl/tb_top_x12 --keys '\r1\r2\r\r\rB\r\r' $(HOME)/ti990/v6/v6unix10.dsk

clean:
	rm -rf $(BUILD)
