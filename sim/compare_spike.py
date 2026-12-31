#!/usr/bin/env python3
"""Compare the core with Spike, one instruction at a time.

    compare_spike.py program.elf [more.elf ...]

Run "tb --trace" on the same files first: it writes program.elf.trace, one line
per retired instruction. This script runs each ELF on Spike and compares the PC,
the instruction, the register written, and the address and data of a store. It
stops at the first difference and shows the 5 instructions before it.

Two things are not compared:
  - Spike's own boot code, which runs before the program at 0x80000000.
  - The value read from mcycle or minstret. Spike has no pipeline, so its cycle
    count is different. A program that goes on to use such a value (prints it,
    say) will still show a difference there.

UART accesses are compared like any other: Spike has a UART at 0x10000000 too.
"""

import re
import subprocess
import sys
from collections import deque

RESET_PC = 0x80000000
CONTEXT = 5

# The same machine as ours: RV32IM, machine mode only, 1 MiB of memory.
SPIKE = ["spike", "--isa=rv32im_zicsr_zifencei", "--priv=m",
         "-m0x80000000:0x100000", "--log-commits"]

# Spike:  core   0: 3 0x80000014 (0x00a10023) mem 0x800ffff0 0x0a
# Core:   0x80000014 (0x00a10023) mem 0x800ffff0 0x0a
# Spike also shows CSR writes and the address of a load. We do not use those.
LINE = re.compile(r"(?:core +\d+: \d )?(0x\w+) \((0x\w+)\)(.*)")
REG = re.compile(r" x(\d+) +(0x\w+)")
STORE = re.compile(r" mem (0x\w+) (0x\w+)")

COUNTERS = {0xB00, 0xB02, 0xB80, 0xB82}   # mcycle, minstret, mcycleh, minstreth


def parse(line):
    """Return (pc, instruction, register write, store), or None for other text."""
    m = LINE.match(line)
    if not m:
        return None
    pc, instr = int(m[1], 16), int(m[2], 16)
    reg, store = REG.search(m[3]), STORE.search(m[3])
    reg = reg and (int(reg[1]), int(reg[2], 16))
    store = store and (int(store[1], 16), int(store[2], 16))

    is_csr = instr & 0x7F == 0x73 and instr >> 12 & 7 != 0
    if reg and is_csr and instr >> 20 in COUNTERS:
        reg = (reg[0], "not compared")
    return pc, instr, reg, store


def spike_lines(process):
    """Yield Spike's log from the first instruction of the program onwards."""
    started, message = False, ""
    for line in process.stderr:
        entry = parse(line)
        if entry is None:
            message = line.strip() or message   # not part of the log: an error, perhaps
            continue
        started = started or entry[0] == RESET_PC
        if started:
            yield line.rstrip(), entry
    yield f"(Spike stopped here) {message}", None


def compare(elf):
    """Print the result for one program. Return True if everything matched."""
    name = elf.rsplit("/", 1)[-1]
    with open(elf + ".trace") as trace:
        core = [line.rstrip() for line in trace]
    if not core:
        print(f"{name}: FAIL, the core's trace is empty")
        return False

    # Spike's log is read while it runs, so a program that never ends is no
    # problem: Spike is stopped as soon as there is an answer.
    process = subprocess.Popen(SPIKE + [elf], stdin=subprocess.DEVNULL,
                               stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
    try:
        spike = spike_lines(process)
        before = deque(maxlen=CONTEXT)
        for number, ours in enumerate(core, 1):
            theirs, entry = next(spike)
            if entry is None or parse(ours) != entry:
                print(f"{name}: FAIL, first difference at instruction {number}")
                for line in before:
                    print(f"           {line}")
                print(f"    core   {ours}")
                print(f"    spike  {re.sub(r'^core +[0-9]+: [0-9] ', '', theirs)}")
                return False
            before.append(ours)
    finally:
        process.kill()
        process.communicate()
    print(f"{name}: all {len(core)} instructions match Spike")
    return True


def main():
    if len(sys.argv) < 2:
        sys.exit("usage: compare_spike.py program.elf ...")
    # Stop at the first program that differs.
    sys.exit(0 if all(compare(elf) for elf in sys.argv[1:]) else 1)


if __name__ == "__main__":
    main()
