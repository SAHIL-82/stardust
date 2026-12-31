# Start-up code for the C programs. The core starts here after reset.
#
# When main returns, its value goes to "tohost" as (value << 1) | 1. The
# testbench and Spike both watch that word. So 1 means "returned 0", a pass.

        .section .text.init, "ax"
        .globl _start
_start:
        # Registers hold garbage after reset. Set all of them, so that every run
        # is the same and the core and Spike start out equal.
        .irp n, 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
        li      x\n, 0
        .endr

        la      t0, trap
        csrw    mtvec, t0
        la      sp, __stack_top

        la      t0, __bss_start
        la      t1, __bss_end
1:      bgeu    t0, t1, 2f
        sw      zero, 0(t0)
        addi    t0, t0, 4
        j       1b

2:      call    main

exit:   # exit code in a0
        slli    a0, a0, 1
        ori     a0, a0, 1
        la      t0, tohost
        sw      a0, 0(t0)
1:      j       1b

        # No program here should ever trap. If one does, stop with exit code
        # 100 + mcause, instead of running on until the cycle limit.
        .align  2
trap:   csrr    a0, mcause
        addi    a0, a0, 100
        j       exit

        # Spike reads both as 64-bit values. It needs fromhost to exist, but
        # nothing here uses it.
        .section .tohost, "aw"
        .align  3
        .globl  tohost, fromhost
tohost:   .dword 0
fromhost: .dword 0
