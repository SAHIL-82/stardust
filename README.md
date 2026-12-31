# stardust

**A small RISC-V processor core, written from scratch in SystemVerilog.**

stardust is a 3-stage, in-order RV32IM + Zicsr + Zifencei core. It is simulated with
[Verilator](https://www.veripool.org/verilator/), together with 1 MiB of memory and a UART for printing.

- Pipeline: Fetch / Decode+Execute / Memory+Writeback
- One forwarding path and no load-use stall; a taken branch costs 1 cycle
- Multiply in 1 cycle, divide one bit at a time
- Misaligned loads and stores handled in hardware

[docs/how-it-works.md](docs/how-it-works.md) explains all of this in plain English.

## Run it

You need `verilator` and `riscv64-elf-gcc`.

    git clone --recursive https://github.com/SAHIL-82/stardust.git
    cd stardust
    make test

The last line should be `51 of 51 tests passed`.

| Command | What it does | Also needs |
|---|---|---|
| `make test` | runs the 51 riscv-tests | |
| `make test-alu` | tests the ALU alone | |
| `make cosim` | runs three C programs on the core and on Spike, and compares every instruction | `spike`, `python3` |
| `make run-arenac` | runs a neural network on the core and on the Mac, and compares the outputs | macOS, [ArenaC](https://github.com/SAHIL-82/arenac) built in `~/arenac` |
| `make lint` | runs Verilator's lint with all warnings on | |

## Results

All cycle counts are simulated clock cycles, with programs built by GCC 16.2.0. Another compiler version can give
other counts.

### Official tests

From `make test`, using [riscv-tests](https://github.com/riscv-software-src/riscv-tests):

| Tests | Passed |
|---|---:|
| rv32ui (base integer instructions) | 43 of 43 |
| rv32um (multiply and divide) | 8 of 8 |
| **Total** | **51 of 51** |

### Comparison with Spike

[Spike](https://github.com/riscv-software-src/riscv-isa-sim) is the reference RISC-V simulator. `make cosim` compares
each instruction's address, the register it wrote and what it stored. All of them match. The numbers are in
[results/cycles.csv](results/cycles.csv):

| Program | Instructions, all matching Spike | Cycles | Cycles per instruction (CPI) |
|---|---:|---:|---:|
| `hello` (prints a line over the UART) | 209 | 235 | 1.124 |
| `sort` (insertion sort, 64 numbers) | 7,412 | 8,716 | 1.176 |
| `matmul` (8x8 integer matrices) | 7,057 | 8,029 | 1.138 |

### A neural network from ArenaC

[ArenaC](https://github.com/SAHIL-82/arenac) is a compiler that turns small neural networks into plain C.
`make run-arenac` builds the C for its float32 test network `cond_classifier` twice, for stardust and for the Mac, and
runs both on the same 4 inputs. **All 32,768 output bytes are identical to the Mac build.**

| Input switches | Simulated cycles, software floating point |
|---|---:|
| `heavy=0 fine=0` | 26,481,048 |
| `heavy=1 fine=0` | 35,870,633 |
| `heavy=0 fine=1` | 26,430,511 |
| `heavy=1 fine=1` | 78,648,824 |
| Whole program, with start-up and printing | 168,650,682 |

The core has no floating-point unit, so a library does every float operation with integer instructions. These counts
show that the model runs correctly. They do not show how fast it would be on a core with an FPU.

## Limits

- **Simulation only.** There is no FPGA synthesis and no timing analysis, so there is no clock speed to report.
- **Machine mode only.** No user or supervisor mode, and no memory protection.
- **No interrupts.** The interrupt CSRs exist, but nothing can raise an interrupt.
- **No hardware FPU.** Floating point works only through a software library, and slowly.
- **Reading `misa` traps** as an illegal instruction, although the RISC-V privileged spec says it should be readable.
  So does any other CSR that is not listed in [rtl/csr.sv](rtl/csr.sv).
- **Machine-mode tests are not run.** The 51 tests cover rv32ui and rv32um, not rv32mi.
- **The UART only sends**, and it is always ready.

## Read more

- [docs/how-it-works.md](docs/how-it-works.md): a short study guide, with practice questions
- [docs/decisions.md](docs/decisions.md): why the core is built this way
- [PROGRESS.md](PROGRESS.md): what works and what is next

Built with AI assistance (Claude Code).

## Licence

[MIT](LICENSE). `tests/riscv-tests` is a submodule with its own licence.
