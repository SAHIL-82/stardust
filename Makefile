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
SW_CFLAGS := -march=rv32im_zicsr_zifencei -mabi=ilp32 -mstrict-align -mcmodel=medany \
             -O2 -Wall -Wextra -ffreestanding -static -nostdlib -Tsw/link.ld

.PHONY: test test-alu cosim tests sw sim lint clean check-submodule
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
