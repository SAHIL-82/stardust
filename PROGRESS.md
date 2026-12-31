# Progress

- [x] Core, CSRs, multiply/divide, SRAM; ALU logic written by Sahil
- [x] `make test` shows 51 of 51, `make test-alu` passes
- [x] UART (B2), start-up code, and three C programs: `hello`, `sort`, `matmul`
- [x] `make cosim`: all three programs match Spike on every instruction
- [x] Cycle counts and CPI in `results/cycles.csv`
- [x] `make run-arenac`: ArenaC's float32 `cond_classifier` matches the Mac build byte for byte
      (26 to 79 million simulated cycles per input, software floating point)
- [ ] Interrupts
