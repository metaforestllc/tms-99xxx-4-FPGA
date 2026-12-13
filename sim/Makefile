# sim/Makefile - RTL simulation and lint (docs/rtl1-core-spec.md §12).
#
#   make unit     build and run every unit test; fails if any does not PASS
#   make lint     Verilator --lint-only -Wall on every RTL module
#   make check    lint + unit
#   make tb_alu   one unit test (also tb_muldiv, tb_mapper, tb_sram16, tb_con_uart, tb_sdspi)
#   make core     sw/core tests on sim990 and the RTL, compared (core-waits: slow SRAM)
#   make m2       privtest on the RTL, checked against the spec (M2)
#   make m3       boot10a loads uboot from the V6 disk image on the RTL (M3)
#   python3 v6_to_date.py  boot V6 on the RTL until "Year:"; log in build/v6run/run.log
#   make rtl-tests  sw/rtl tests, RTL only, checked against their EXPECT lines
#   make clean

RTL   := ../rtl
TBU   := ../tb/unit
BUILD := build

IVERILOG := iverilog -g2005 -Wall -I$(RTL)
VVP      := vvp -n
VERILATOR := verilator --lint-only -Wall -I$(RTL)

# Unit test -> RTL files it needs.
UNITS        := tb_alu tb_muldiv tb_mapper tb_sram16 tb_con_uart tb_sdspi
tb_alu_SRC    := $(RTL)/alu.v $(RTL)/jcond.v
tb_muldiv_SRC := $(RTL)/muldiv.v
tb_mapper_SRC := $(RTL)/mapper.v
tb_sram16_SRC := $(RTL)/sram16.v ../tb/models/sram8.v
tb_con_uart_SRC := $(RTL)/con_uart.v
tb_sdspi_SRC := $(RTL)/sdspi.v ../tb/models/sdcard.v

# RTL modules linted on their own (top = file name), and the core with its submodules.
LINT_MODULES := alu jcond muldiv mapper sram16 crusys intctl rtclock tms9902 con_uart disk sdspi
MEM_RTL      := $(RTL)/memsys.v $(RTL)/sram16.v
CORE_RTL     := $(RTL)/core.v $(RTL)/alu.v $(RTL)/jcond.v $(RTL)/muldiv.v

# Core tests against sim990 (asm990 sources).
CORE_TESTS   := $(sort $(wildcard ../sw/core/t_*.asm))
RTL_TESTS    := $(sort $(wildcard ../sw/rtl/t_*.asm))

.PHONY: all check unit lint core core-waits m2 m3 rtl-tests clean $(UNITS)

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

lint:
	@for m in $(LINT_MODULES); do \
	  $(VERILATOR) --top-module $$m $(RTL)/$$m.v || exit 1; \
	  echo "lint $$m: clean"; \
	done
	@$(VERILATOR) --top-module core $(CORE_RTL) && echo "lint core: clean"
	@$(VERILATOR) --top-module memsys $(MEM_RTL) && echo "lint memsys: clean"

# Core testbench with the simple test memory and the mapper.
TB_CORE_SRC := ../tb/tb_core.v ../tb/models/sram8.v $(CORE_RTL) $(RTL)/mapper.v $(MEM_RTL) $(RTL)/crusys.v $(RTL)/intctl.v $(RTL)/rtclock.v $(RTL)/tms9902.v $(RTL)/disk.v ../tb/models/blkimg.v

$(BUILD)/tb_core.vvp: $(TB_CORE_SRC) $(wildcard $(RTL)/*.vh) | $(BUILD)
	$(IVERILOG) -s tb_core -o $@ $(TB_CORE_SRC)

# The same with a slower SRAM: 3 clocks per byte cycle.
$(BUILD)/tb_core_w3.vvp: $(TB_CORE_SRC) $(wildcard $(RTL)/*.vh) | $(BUILD)
	$(IVERILOG) -s tb_core -Ptb_core.SRAM_WAIT=3 -o $@ $(TB_CORE_SRC)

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

rtl-tests: $(BUILD)/tb_core.vvp $(BUILD)/tb_core_w3.vvp
	python3 rtl_expect.py $(RTL_TESTS)
	python3 rtl_expect.py --waits $(RTL_TESTS)

clean:
	rm -rf $(BUILD)
