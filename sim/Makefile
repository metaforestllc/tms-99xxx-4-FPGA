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

# RTL modules linted on their own (top = file name).
LINT_MODULES := alu jcond muldiv mapper

.PHONY: all check unit lint clean $(UNITS)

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

clean:
	rm -rf $(BUILD)
