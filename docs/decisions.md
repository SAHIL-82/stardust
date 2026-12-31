# Design decisions

Each entry says what we chose, why, and what it costs.

## The pipeline

### Three stages
Fetch gets the instruction. Decode+Execute does the work. Memory+Writeback receives load data and
writes the register.

Fewer stages mean fewer instructions in flight, so fewer ways for them to get in each other's way.
The cost is clock speed: stage 2 does a lot in one cycle. In simulation that does not matter.

### The SRAM output is the pipeline register
A real SRAM block takes an address in one cycle and gives the data in the next. We use that delay
instead of fighting it. The instruction coming out of the SRAM is already "in stage 2", and load
data coming out is already "in stage 3". No extra registers are needed.

When stage 2 has to wait, we switch off the fetch port. The SRAM then holds its last output, so the
waiting instruction stays in place.

### Everything final happens in stage 2
Traps, stores, CSR writes and jumps all happen in stage 2. An instruction that reaches stage 3
always finishes. So we never have to undo anything, and a trap always points at the exact
instruction that caused it.

This works because we can tell that a load or store address is bad before the access starts.

### One forwarding path
An instruction often needs the result of the one just before it. That result is in stage 3 and not
yet in the register file, so we pass it straight back to stage 2.

Only one instruction can be ahead of stage 2, so one path is enough. Load data is ready in stage 3
as well, so a load followed by an instruction that uses it costs nothing extra.

The cost is a long path: SRAM output, load alignment, forwarding, then the ALU, all in one cycle.

### A taken branch costs one cycle
The branch is decided in stage 2. By then stage 1 has already started to fetch the next instruction
in line, so we throw that one away.

We could avoid the lost cycle by sending the branch target straight to the SRAM address. That would
put the ALU and the SRAM lookup in the same cycle, which is slow in real hardware.

### The ALU also compares for branches
`beq` and `bne` subtract and look for zero. The other branches use the "set less than" operations.
This saves a second comparator. The ALU is busy comparing, so a small separate adder works out the
branch target.

### ALU operation codes come from the instruction bits
Each code is instruction bit 30 followed by `funct3`. The decoder mostly just passes the bits along.

The list of codes is a package at the top of `alu.sv`, because the fixed folder layout has no file
for shared definitions. That is why `alu.sv` is always compiled first.

## Multiply and divide

### Multiply takes one cycle
We extend both inputs to 33 bits, with a copy of the sign bit or with zero. Then one signed
multiplier covers all four multiply instructions. In a real chip this would be the slowest path.

### Divide takes 34 cycles
Division works like long division on paper, one bit of the answer per cycle: 1 cycle to load the
numbers, 32 for the bits, 1 to hand over the result. The pipeline waits meanwhile.

We divide positive numbers and fix the sign at the end. Dividing by zero needs almost no special
code, because the loop itself produces the answer that RISC-V asks for.

## Memory

### One SRAM with two ports
Fetch and data each have their own port, so a load never blocks a fetch. Both ports see the same
memory, which is what makes `fence.i` simple: a store is visible to the very next fetch.

### `fence.i` throws away one instruction
A program that changes its own code runs `fence.i` before jumping to the new code. The only stale
thing we can have is the one instruction already fetched. So we drop it and fetch again, which costs
one cycle, like a taken branch.

Plain `fence` does nothing. There is one core and memory is always in order.

### Misaligned loads and stores
Memory is 32 bits wide. If the bytes sit in two different words, we make two accesses, which takes
one extra cycle. If they fit in one word (for example a halfword at offset 1), one access is enough,
and there is no extra cycle.

### Check both halves before touching memory
A misaligned store could have a good first half and a bad second half. We check both addresses
first, so a store either writes everything or nothing. `mtval` holds the address of the bad part.

### The SoC decides which addresses exist
The core asks "is this address valid?" and `soc.sv` answers. The core does not know the memory map,
so adding the UART meant changing only `soc.sv`.

### The UART is always ready
A real UART needs time to send each byte. Ours sends at once, because it exists only to print from a
simulation. The status register therefore always says "ready". Programs still check it, so they
would also work with a slower UART.

It takes up 8 bytes, `0x10000000` to `0x10000007`. Only the transmit and status bytes do anything.
The rest read as zero, and anything past the end causes an access fault. The addresses are those of
the common 16550 UART, which Spike has too.

## Traps and CSRs

### Only the listed CSRs exist
Any other CSR number raises an illegal instruction. The tests' start-up code tries several optional
CSRs and has a handler ready for exactly this.

This includes `misa`, which the RISC-V privileged spec says should at least be readable. We follow
our own table. Software that reads `misa` will trap.

### Two extra trap causes
The design table lists `ecall`, illegal instruction and access fault. Two more situations can happen
in any RV32I program, and the core has to do something, so we follow the RISC-V spec:

- `ebreak` traps with `mcause` = 3 (breakpoint).
- A jump to an address that is not a multiple of 4 traps with `mcause` = 0. `jalr` can produce one.

### Smaller choices
- `mstatus.MPP` always reads as machine mode, because there is no other mode.
- `mtvec` supports only one handler address (direct mode). Vectored mode matters only for interrupts.
- `mip` always reads as zero, because nothing can raise an interrupt yet.
- `wfi` does nothing, which the spec allows.
- `minstret` counts finished instructions. One that traps, such as `ecall`, does not count.

## Testing

### How a test ends
The testbench looks at the `tohost` word in memory after every cycle. It finds the address in each
ELF file's symbol table, because it is not the same in every test (`0x80001000` in 50 of them,
`0x80002000` in the other).

### One program runs all the tests
`tb` takes a list of ELF files and builds a fresh chip for each one. No test can affect another, and
no extra script is needed to add up the results.

### The test list comes from riscv-tests
The Makefile reads the names from riscv-tests' own lists, so we cannot forget one by accident.

### Registers start with random values
In real hardware, registers hold garbage at power-on. The testbench copies that, so a missing reset
shows up as a failing test. The random seed is fixed, so every run is the same.

### Comparing with Spike
Spike is the reference RISC-V simulator. `make cosim` runs each C program on the core and on Spike,
and compares every instruction: its address, the register it wrote, and what it stored. A wrong
result shows up at the instruction that caused it, not thousands of instructions later.

- The testbench writes its trace in Spike's own format, so one small parser reads both.
- The trace comes from a few extra registers in `core.sv`, lined up with stage 3. Nothing in the core
  reads them.
- Values read from `mcycle` and `minstret` are not compared, because Spike has no pipeline to time.
  A program that stores or prints such a value will still show a difference.
- UART accesses are compared, because Spike has a UART at the same address.
- Spike traps on misaligned loads and stores, and our core does not. So the C programs are compiled
  with `-mstrict-align`, and riscv-tests covers misaligned accesses instead.

### Cycle counts cover the whole program
`results/cycles.csv` counts from the end of reset to the write to `tohost`, so start-up code and each
program's check of its own answer are included. The testbench does the counting. If the programs read
`mcycle` themselves, they would no longer match Spike.

### C programs report through `tohost`
When `main` returns, `crt0.S` writes `(value << 1) | 1` to `tohost`, as riscv-tests does. An
unexpected trap ends the program with exit code 100 + `mcause`, so it does not run on until the cycle
limit.

### The ALU has its own test
`make test-alu` checks the ALU alone, with hand-picked cases and random ones. If it passes and
`make test` fails, the bug is somewhere else. It is in `sim/alu_test.cpp`, the one source file we
added to the fixed layout.

## Running an ArenaC model

### Software floating point
`make run-arenac` runs ArenaC's `cond_classifier`, a float32 model. The core has no FPU, so the model is
compiled for plain `rv32im` and every float operation becomes a call into GCC's own library, libgcc.
That is slow, and the cycle counts say so in their label. They are not a sign of how fast the core
would be with an FPU or with an integer model.

`crt0.S` is compiled on its own, because it sets a CSR and plain `rv32im` does not allow that.

### The linker chooses where the arena starts
ArenaC plans how big the arena is, its alignment, and where each buffer sits inside it. It does not
plan an absolute address. So any 16-byte aligned place in the SRAM keeps the plan intact, and the
arena goes into `.bss` like any other array, with no change to `link.ld`. The comparison script
checks its size, its alignment and that it is inside the SRAM, and prints its address.

### The Mac is the reference
The same generated C, the same runner and the same inputs are built for the Mac and for stardust. The
inputs, the comparison and the tolerance are ArenaC's own code, so both projects mean the same thing
by "matches". The four inputs take every path through the model.

Fused multiply-add is switched off on both sides. The Mac has it and stardust does not, and it rounds
differently.

### Counting the model's cycles
The runner reads `mcycle` before and after the model, so copying inputs and printing are left out. The
"whole program" line includes them. Reading `mcycle` means this program cannot match Spike
instruction by instruction, so it is not part of `make cosim`.

### ArenaC stays outside this repository
The C is generated from `~/arenac` at build time and goes to `build/arenac/`. Nothing is written to
the ArenaC folder. Set `ARENAC=<folder>` if it is somewhere else.
