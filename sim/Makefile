# sim/Makefile - RTL simulation and lint (docs/rtl1-core-spec.md §12).
#
#   make unit     build and run every unit test; fails if any does not PASS
#   make lint     Verilator --lint-only -Wall on every RTL module
#   make check    lint + unit
#   make tb_alu   one unit test (also tb_muldiv, tb_mapper)
#   make clean

RTL   := ../rtl
TBU   := ../tb/unit
BUILD := build

IVERILOG := iverilog -g2005 -Wall -I$(RTL)
VVP      := vvp -n
VERILATOR := verilator --lint-only -Wall -I$(RTL)

# Unit test -> RTL files it needs.
UNITS        := tb_alu tb_muldiv tb_mapper
tb_alu_SRC    := $(RTL)/alu.v $(RTL)/jcond.v
tb_muldiv_SRC := $(RTL)/muldiv.v
tb_mapper_SRC := $(RTL)/mapper.v

# RTL modules linted on their own (top = file name), and the core with its submodules.
LINT_MODULES := alu jcond muldiv mapper
CORE_RTL     := $(RTL)/core.v $(RTL)/alu.v $(RTL)/jcond.v $(RTL)/muldiv.v

# Core tests against sim990 (asm990 sources).
CORE_TESTS   := $(sort $(wildcard ../sw/core/t_*.asm))

.PHONY: all check unit lint core core-waits clean $(UNITS)

all: check

check: lint unit

unit: $(UNITS)

$(BUILD):
	mkdir -p $@

$(BUILD)/%.vvp: $(TBU)/%.v $(wildcard $(RTL)/*.v $(RTL)/*.vh) | $(BUILD)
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

# Core testbench with the simple test memory and the mapper.
$(BUILD)/tb_core.vvp: ../tb/tb_core.v $(CORE_RTL) $(RTL)/mapper.v $(wildcard $(RTL)/*.vh) | $(BUILD)
	$(IVERILOG) -s tb_core -o $@ ../tb/tb_core.v $(CORE_RTL) $(RTL)/mapper.v

# Run every core test on sim990 and the RTL and compare (needs asm990, sim990).
core: $(BUILD)/tb_core.vvp
	python3 core_diff.py $(CORE_TESTS)

# The same with random memory wait states.
core-waits: $(BUILD)/tb_core.vvp
	python3 core_diff.py --waits $(CORE_TESTS)

clean:
	rm -rf $(BUILD)
