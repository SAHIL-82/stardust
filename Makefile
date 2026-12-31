# stardust: build and test commands. See CLAUDE.md for the short list.

CROSS     ?= riscv64-elf-
VERILATOR ?= verilator
JOBS      ?= 4
# Any test that runs longer than this many clock cycles is reported as a timeout.
MAX_CYCLES ?= 100000

BUILD := build
RT    := tests/riscv-tests
# alu.sv comes first because it holds alu_pkg, which the other files import.
RTL   := $(addprefix rtl/,alu.sv decode.sv regfile.sv muldiv.sv csr.sv core.sv sram.sv uart.sv soc.sv)

VFLAGS := -Wall -O3 --x-assign unique --x-initial unique -CFLAGS "-O2 -std=c++17"

# The names of the 43 rv32ui and 8 rv32um tests come from riscv-tests itself.
-include $(RT)/isa/rv32ui/Makefrag
-include $(RT)/isa/rv32um/Makefrag
TESTS := $(rv32ui_p_tests) $(rv32um_p_tests)
ELFS  := $(addprefix $(BUILD)/tests/,$(TESTS))

TEST_CFLAGS := -march=rv32g -mabi=ilp32 -static -mcmodel=medany -nostdlib -nostartfiles \
               -I$(RT)/env/p -I$(RT)/isa/macros/scalar -T$(RT)/env/p/link.ld

# The C programs. Spike traps on a misaligned access and our core does not, so
# the compiler is told never to make one.
PROGRAMS  := $(addprefix $(BUILD)/sw/,hello sort matmul)
SW_FLAGS  := -mabi=ilp32 -mstrict-align -mcmodel=medany \
             -O2 -Wall -Wextra -ffreestanding -static -nostdlib -Tsw/link.ld
SW_CFLAGS := -march=rv32im_zicsr_zifencei $(SW_FLAGS)

# The ArenaC model. Its folder is only read; everything generated goes to $(AC).
# The model needs far more cycles than the tests, hence its own limit.
ARENAC            ?= $(HOME)/arenac
ARENAC_MODEL      := cond_classifier
ARENAC_PLANNER    := fused_minimalloc
ARENAC_MAX_CYCLES ?= 1000000000
ARENAC_BIN        := $(ARENAC)/build/release/compiler/arenac
ARENAC_AC         := $(ARENAC)/benchmarks/models/$(ARENAC_MODEL).ac
ARENAC_PY         := $(ARENAC)/.venv/bin/python
AC                := $(BUILD)/arenac
# For both builds, as in ArenaC's own run-mcu. No fused multiply-add: the Mac has
# that instruction and stardust does not, and it rounds differently.
ARENAC_CFLAGS     := -std=c99 -O2 -ffp-contract=off -Wall -Wextra

.PHONY: test test-alu cosim run-arenac tests sw sim lint clean check-submodule
.DEFAULT_GOAL := test

# Build quietly, run everything, print failures and one summary line.
test:
	@$(MAKE) -s -j$(JOBS) sim tests
	@$(BUILD)/soc/tb --max-cycles $(MAX_CYCLES) $(ELFS)

test-alu: $(BUILD)/alu/alu_test
	@$<

# Run the C programs on the core and on Spike, and compare every instruction.
# Spike is compared even if a program fails, because that shows where it went
# wrong. The results file changes only when everything passed and matched.
cosim:
	@$(MAKE) -s -j$(JOBS) sim sw
	@$(BUILD)/soc/tb --max-cycles $(MAX_CYCLES) --trace --csv $(BUILD)/cycles.csv $(PROGRAMS); \
	  passed=$$?; python3 sim/compare_spike.py $(PROGRAMS) && exit $$passed
	@mkdir -p results && cp $(BUILD)/cycles.csv results/cycles.csv

# Run an ArenaC model on the core and on the Mac, from the same generated C, and
# compare the outputs. -march=rv32im has no FPU, so libgcc does the float math.
run-arenac:
	@test -x $(ARENAC_BIN) -a -x $(ARENAC_PY) || \
	  { echo "ArenaC is not built in $(ARENAC). Run there: make venv release"; exit 1; }
	@$(MAKE) -s -j$(JOBS) sim $(AC)/$(ARENAC_MODEL) $(AC)/mac
	@$(BUILD)/soc/tb --max-cycles $(ARENAC_MAX_CYCLES) --csv $(AC)/cycles.csv \
	  $(AC)/$(ARENAC_MODEL) > $(AC)/core.txt || { tail -n 2 $(AC)/core.txt; exit 1; }
	@$(AC)/mac > $(AC)/mac.txt
	@$(ARENAC_PY) sim/compare_arenac.py $(ARENAC) $(AC) compare

sim: $(BUILD)/soc/tb
tests: check-submodule $(ELFS)
sw: $(PROGRAMS)

check-submodule:
	@test -n "$(TESTS)" -a -f $(RT)/env/p/link.ld || \
	  { echo "riscv-tests is missing. Run: git submodule update --init --recursive"; exit 1; }

$(BUILD)/tests/rv32ui-p-%: $(RT)/isa/rv32ui/%.S
	@mkdir -p $(@D)
	@$(CROSS)gcc $(TEST_CFLAGS) $< -o $@

$(BUILD)/tests/rv32um-p-%: $(RT)/isa/rv32um/%.S
	@mkdir -p $(@D)
	@$(CROSS)gcc $(TEST_CFLAGS) $< -o $@

$(BUILD)/sw/%: sw/%.c sw/crt0.S sw/uart.c sw/uart.h sw/link.ld
	@mkdir -p $(@D)
	@$(CROSS)gcc $(SW_CFLAGS) sw/crt0.S $< sw/uart.c -o $@

# This writes trace.json too: ArenaC's plan, and the shapes of inputs and outputs.
$(AC)/model.c: $(ARENAC_AC) $(ARENAC_BIN)
	@mkdir -p $(@D)
	@$(ARENAC_BIN) $< --planner=$(ARENAC_PLANNER) --weights-dir=$(<D) \
	  --emit-json=$(@D)/trace.json --emit-c=$@

$(AC)/inputs.h: $(AC)/model.c sim/compare_arenac.py
	@$(ARENAC_PY) sim/compare_arenac.py $(ARENAC) $(@D) inputs

# crt0.S sets a CSR, which plain rv32im does not allow, so it is built on its own.
$(AC)/crt0.o: sw/crt0.S
	@mkdir -p $(@D)
	@$(CROSS)gcc $(SW_CFLAGS) -c $< -o $@

$(AC)/$(ARENAC_MODEL): $(AC)/crt0.o sw/arenac_run.c $(AC)/model.c sw/uart.c $(AC)/inputs.h sw/uart.h sw/link.ld
	@$(CROSS)gcc -march=rv32im $(SW_FLAGS) $(ARENAC_CFLAGS) -I$(AC) \
	  $(filter %.o %.c,$^) -lgcc -o $@
	@$(CROSS)nm -S $@ > $(AC)/symbols.txt

$(AC)/mac: sw/arenac_run.c $(AC)/model.c $(AC)/inputs.h
	@clang $(ARENAC_CFLAGS) -I$(AC) $(filter %.c,$^) -o $@

# Verilator is chatty, so its output goes to a log that is shown only on error.
$(BUILD)/soc/tb: $(RTL) sim/tb.cpp
	@mkdir -p $(@D)
	@$(VERILATOR) --cc --exe --build -j $(JOBS) $(VFLAGS) --top-module soc \
	  --Mdir $(@D) -o tb $(RTL) $(abspath sim/tb.cpp) > $(@D)/build.log 2>&1 \
	  || { cat $(@D)/build.log; exit 1; }
	@touch $@

$(BUILD)/alu/alu_test: rtl/alu.sv sim/alu_test.cpp
	@mkdir -p $(@D)
	@$(VERILATOR) --cc --exe --build -j $(JOBS) $(VFLAGS) --top-module alu \
	  --Mdir $(@D) -o alu_test rtl/alu.sv $(abspath sim/alu_test.cpp) > $(@D)/build.log 2>&1 \
	  || { cat $(@D)/build.log; exit 1; }
	@touch $@

lint:
	@$(VERILATOR) --lint-only --quiet -Wall --top-module soc $(RTL) && echo "lint: clean"

clean:
	@rm -rf $(BUILD)
