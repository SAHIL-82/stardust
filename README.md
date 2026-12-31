# stardust

A small RISC-V processor core written from scratch in SystemVerilog.

- RV32IM + Zicsr + Zifencei, machine mode
- 3 pipeline stages, in order: Fetch / Decode+Execute / Memory+Writeback
- Misaligned loads and stores handled in hardware
- Tested in Verilator with the official [riscv-tests](https://github.com/riscv-software-src/riscv-tests)

## Run the tests

You need `verilator` and `riscv64-elf-gcc`.

    git clone --recursive <this repo>
    cd stardust
    make test

`make test` builds and runs 43 rv32ui and 8 rv32um tests. It prints any failures and one summary line.

## Read more

- [docs/decisions.md](docs/decisions.md): why the core is built this way, in simple words
- [PROGRESS.md](PROGRESS.md): what works and what is next

## Licence

MIT. `tests/riscv-tests` is a submodule with its own licence.
