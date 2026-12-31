# stardust

A 3-stage in-order RV32IM RISC-V core in SystemVerilog, simulated with Verilator on an 8 GB M3 Mac.

## Fixed design decisions (do not change without asking)

| Item | Decision |
|---|---|
| ISA | RV32IM + Zicsr + Zifencei, machine mode only, little-endian |
| Pipeline | 3 stages, in order: Fetch / Decode+Execute / Memory+Writeback |
| Forwarding | One path, stage 3 result to stage 2 operands (load data included, so no load-use stall) |
| Branches | Resolved in stage 2; a taken branch costs 1 bubble |
| MUL / DIV | MUL in 1 cycle; DIV/REM iterative, about 32 cycles, stalls the pipeline |
| Misaligned load/store | Must work in hardware: split into two accesses, 1 extra cycle |
| Memory | One SRAM shared by code and data, two ports (fetch, data), size is a parameter, default 1 MiB |
| `fence.i` | Flushes the fetched instruction. Needs the shared SRAM above |
| Reset PC | `0x80000000` |
| UART (B2) | Transmit register at `0x10000000`; status at `0x10000005` always reads `0x60` (ready) |
| Traps | `ecall`, `mret`, illegal instruction, access fault. `mcause` = 11 for `ecall`, 2 for illegal |
| CSRs | `mstatus mie mip mtvec mepc mcause mtval mscratch mhartid mcycle(h) minstret(h)` |
| Any other CSR | Raises illegal instruction. The tests' start-up code expects and handles this |
| Interrupts | None this week |

## Folder layout

    rtl/    core.sv decode.sv alu.sv muldiv.sv regfile.sv csr.sv sram.sv uart.sv soc.sv
    sim/    tb.cpp (Verilator), alu_test.cpp (ALU unit test), compare_spike.py
    sw/     crt0.S link.ld uart.c and small C test programs
    tests/  riscv-tests as a git submodule
    docs/   decisions.md (why things are the way they are)
    results/ cycles.csv (written by `make cosim`)
    build/  all generated files, ignored by git

## Commands

    git submodule update --init --recursive   # once, after cloning
    make test        # build and run all 51 tests; prints failures and one summary line
    make test-alu    # ALU unit test only
    make cosim       # run the C programs on the core and on Spike, compare every instruction
    make lint        # Verilator lint with all warnings on
    make clean
    build/soc/tb build/tests/rv32ui-p-add     # run one test

Toolchain: `verilator`, `spike` (for `make cosim`), and `riscv64-elf-gcc` with `-march=rv32g -mabi=ilp32`.

## Rules

- Never edit a test, or anything under `tests/riscv-tests`, to make it pass. Fix the core.
- Do not copy code from an existing core.
- `alu.sv` logic is written by Sahil. Do not fill it in or rewrite it; report bugs instead.
- Stage 2 is the commit point. Traps, stores, CSR writes and jumps all happen there, and
  stage 3 can never fault or stall. Keep it that way.
- `make lint` must be clean. Waive a warning only on the exact line, with the reason.
- `make test` must show 51 of 51 before a feature commit is pushed.
- Every new design choice gets a short entry, in simple words, in `docs/decisions.md`.
- Use Conventional Commits (`feat(rtl): ...`, `test(sim): ...`, `docs: ...`).
- The Mac has 8 GB of memory: keep build jobs at 4 or fewer, and waveform dumps off by default.
