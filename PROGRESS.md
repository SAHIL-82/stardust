# Progress

## Done
- [x] riscv-tests submodule, all 51 tests build
- [x] Core, CSRs, multiply/divide, SRAM, SoC wrapper
- [x] Testbench: loads the ELF, finds `tohost`, has a cycle limit
- [x] ALU unit test (`make test-alu`)

## Now
- [ ] `rtl/alu.sv`: Sahil writes the logic. Until then `make test` shows 0 of 51.
- [ ] `make test` shows 51 of 51

## Later
- [ ] UART (B2): `rtl/uart.sv`, wired up in `soc.sv`. Until then its addresses cause an access fault.
- [ ] `sw/`: crt0.S, link.ld, uart.c, small C programs
- [ ] `sim/compare_spike.py` (Spike is not installed yet)
- [ ] Interrupts
