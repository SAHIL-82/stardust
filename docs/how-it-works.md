# How stardust works

A short study guide: what each part does, why it is there, and where to find it in the code. The reasons behind each
choice are in [decisions.md](decisions.md).

## 1. The pipeline

Code: `rtl/core.sv`

Every instruction goes through three stages, one clock cycle each:

| Stage | What happens |
|---|---|
| 1. Fetch | the program counter (PC) goes to the memory's fetch port |
| 2. Decode + Execute | read registers, compute, decide branches, start loads and stores, handle CSRs and traps |
| 3. Memory + Writeback | load data arrives, and the result is written to the register file |

Three instructions are in progress at once, so in the best case one finishes every cycle:

```
cycle            1    2    3    4    5
instruction A    F    DX   MW
instruction B         F    DX   MW
instruction C              F    DX   MW
```

Two ideas explain most of the design:

- **The memory output is the pipeline register.** The SRAM takes an address in one cycle and gives the data in the
  next. So a fetched instruction appears exactly when stage 2 needs it, and load data exactly when stage 3 needs it.
- **Stage 2 is the commit point.** Stores, jumps, CSR writes and traps all happen there. An instruction that reaches
  stage 3 always finishes, so nothing ever has to be undone.

## 2. Forwarding, and why loads never stall

Code: `rs1_val` and `rs2_val` in `rtl/core.sv`

An instruction often needs the result of the one just before it. That result is in stage 3 and not yet in the register
file. So stage 2 checks: is stage 3 about to write the register I want? If so, it takes the value directly.

```
cycle              1    2    3    4
lw   a1, 0(s0)     F    DX   MW
addi a2, a1, 1          F    DX   MW
                             ^ a1 goes from stage 3 to stage 2 within this cycle
```

The classic 5-stage pipeline has to wait here, because load data arrives one stage after the next instruction needs
it. In stardust the data arrives in stage 3 while the next instruction is in stage 2, so it is just in time.

One path is enough, because only one instruction can be ahead of stage 2. Anything older is already in the register
file. The price is a long path in one cycle: SRAM output, load alignment, forwarding, ALU. On a real chip that would
limit the clock speed.

## 3. Taken branches cost one cycle

Code: `redirect` in `rtl/core.sv`

The branch is decided in stage 2. By then, stage 1 is already fetching the next instruction in line. If the branch is
taken, that instruction is thrown away. The empty slot is called a *bubble*.

```
cycle            1    2    3    4    5
beq (taken)      F    DX   MW
next in line          F    --                  thrown away
branch target              F    DX   MW
```

A branch that is not taken costs nothing extra. Jumps, traps and `mret` cost one cycle, like a taken branch.

This explains the CPI in [cycles.csv](../results/cycles.csv) completely. The three C programs never divide and make no
misaligned accesses, so:

    cycles = instructions + jumps and taken branches + 1 (the first fetch)
    sort:  8,716 = 7,412 + 1,303 + 1

## 4. Misaligned loads and stores

Code: `crosses`, `beat2` and `first_word` in `rtl/core.sv`

Memory is 32 bits wide. If the bytes of a load or store sit in two different words, the core makes two accesses:

1. Ask for the low word. The pipeline waits one cycle.
2. Ask for the high word, and save the low word that has just arrived.
3. In stage 3, join both words and shift the wanted bytes into place.

This costs 1 extra cycle. An access that fits in one word, such as a halfword at offset 1, costs nothing extra.

Both addresses are checked before the first access. So a store with a bad second half traps without writing anything.

## 5. Multiply and divide

Code: `rtl/muldiv.sv`

Multiply takes one cycle. Divide and remainder work like long division on paper, one bit per cycle: 1 cycle to load
the numbers, 32 for the bits and 1 to hand over the result. That is 34 cycles, so 33 more than a normal instruction.

Meanwhile the pipeline *stalls*: the PC stops, and the fetch port is switched off so that the SRAM keeps showing the
same instruction.

The divider works on positive numbers and fixes the sign at the end. RISC-V has no trap for dividing by zero. The
quotient is all ones and the remainder is the first number.

## 6. `fence.i`

Code: `is_fence_i` in `rtl/core.sv`

A program that changes its own instructions must run `fence.i` before it runs the new ones. Otherwise the core may
already have fetched the old version. On stardust, `fence.i` throws away the instruction that is being fetched and
fetches it again, which costs 1 cycle.

Nothing else is needed, because code and data share one SRAM and there are no caches. A store is visible to the very
next fetch. Without a `fence.i`, only the instruction directly after the store can be stale, because it is fetched in
the same cycle as the store.

## 7. CSRs and traps

Code: `rtl/csr.sv`, and "Traps" in `rtl/core.sv`

CSRs are special registers that control the core. A CSR instruction reads the old value and writes the new one in
stage 2, so the next instruction already sees the change.

When an instruction cannot continue, it *traps*. In that cycle:

- `mepc` gets the address of the instruction, `mcause` the reason and `mtval` a detail, such as the bad address
- `mstatus` remembers whether interrupts were on, and switches them off
- the PC jumps to the handler, whose address is in `mtvec`

`mret` goes back to the address in `mepc`. After an `ecall`, the handler must first add 4 to `mepc`, or the same
`ecall` runs again.

| `mcause` | Reason |
|---:|---|
| 0 | jump to an address that is not a multiple of 4 |
| 1, 5, 7 | access fault on a fetch, load or store |
| 2 | illegal instruction, or a CSR that does not exist here (`misa`, for example) |
| 3 | `ebreak` |
| 11 | `ecall` |

There are no interrupts yet, so every trap comes from the instruction in stage 2.

## 8. The memory map and the UART

Code: `rtl/soc.sv`, `rtl/uart.sv`, `sw/uart.c`

| Address | What is there |
|---|---|
| `0x10000000` | UART transmit: writing a byte sends it |
| `0x10000005` | UART status: always reads `0x60`, "ready" |
| `0x80000000`, 1 MiB | SRAM for code and data; the core starts here after reset |
| anything outside the UART's 8 bytes and the SRAM | access fault |

This is *memory-mapped I/O*: a program prints with ordinary store instructions. `soc.sv` looks at the address and
picks the UART or the SRAM. The testbench then prints each byte that the UART sends.

## 9. Checking against Spike

Code: `sim/tb.cpp`, `sim/compare_spike.py`

riscv-tests check small pieces, one instruction type at a time. To check whole programs, `make cosim` runs `hello`,
`sort` and `matmul` on the core and on Spike, the reference simulator:

1. The testbench writes one line per finished instruction: its address, the register it wrote and what it stored.
2. Spike writes the same kind of log.
3. The script compares them line by line and stops at the first difference.

So a bug shows up at the instruction that caused it, not much later as a wrong answer.

Two things are left out. Values read from the cycle and instruction counters are not compared, because Spike does not
model the pipeline. Misaligned accesses do not appear, because Spike traps on them; riscv-tests covers those.

## 10. Running a neural network from ArenaC

Code: `run-arenac` in the `Makefile`, `sw/arenac_run.c`, `sim/compare_arenac.py`

[ArenaC](https://github.com/SAHIL-82/arenac) turns a small neural network into plain C that keeps all its intermediate
results in one fixed block of memory, the *arena*. `cond_classifier` is one of its test networks. Its weights are
generated, not trained, so this tests the computation and not the quality of the answers.

1. ArenaC compiles `cond_classifier.ac` to `model.c` and plans an arena of 32,769 bytes.
2. A script writes 4 test inputs. Two switches, `heavy` and `fine`, choose the path through the network.
3. The same C is built twice: with GCC for stardust and with Clang for the Mac.
4. Both run the same 4 inputs and print their outputs.
5. A script compares the outputs. All 32,768 bytes are the same.

The core has no floating-point unit, so every float operation is a call to a library function made of integer
instructions. That is why one input takes 26 to 79 million **simulated cycles, software floating point**.

The outputs can match exactly because both sides follow the same rounding rules (IEEE 754). Fused multiply-add, which
rounds once instead of twice, is switched off on both sides, because the Mac has it and stardust does not.

## Questions to practise

**Why is there no load-use stall, and what does that cost?** Load data comes out of the SRAM in stage 3 while the next
instruction is in stage 2, and it is forwarded in the same cycle. The cost is a long path that would limit the clock
speed of a real chip.

**Why is one forwarding path enough?** Only one instruction is ahead of stage 2. Older results are already in the
register file.

**Why does `sort` need 1.176 cycles per instruction and not 1?** Jumps and taken branches. There are 1,303 of them in
7,412 instructions, and each costs one cycle.

**How would you remove the branch bubble?** Send the target straight to the SRAM address in the same cycle, which makes
the slowest path longer, or predict the branch in stage 1, which needs more hardware.

**What happens if a misaligned store runs past the end of memory?** It traps with `mcause` = 7 and writes nothing,
because both halves are checked first.

**Does stardust really need the flush in `fence.i`?** Not with this timing. The store before it has already reached the
SRAM when the instruction after `fence.i` is fetched. The flush keeps the rule simple: whatever follows `fence.i` is
fetched after it. It would matter if stores took longer to reach memory, for example with a store buffer.

**Why do two inputs that take the same path need different numbers of cycles?** With `heavy=0`, the `fine` switch is
never used, yet the counts are 26,481,048 and 26,430,511. The input numbers differ, and the software float functions
take different steps for different values.

**What do the tests not prove?** The machine-mode tests (rv32mi) are not run, so traps get little testing. Spike is
compared on three programs only. And simulation says nothing about clock speed or chip area.

**What would you do next?** Interrupts, the rv32mi tests, and FPGA synthesis to find the real clock speed.
