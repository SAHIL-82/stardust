// Runs a model compiled by ArenaC on every test input and prints the results.
//
// The same file is built for stardust and for the Mac, so both run the same model
// on the same inputs. For each input it prints the output bytes in hex. On
// stardust it also prints how many cycles the model took. The last line is DONE.

#include <stddef.h>
#include <stdint.h>

#include "inputs.h"   // CASES, CASE_BYTES and INPUTS, from sim/compare_arenac.py

// The interface of the C that ArenaC generates. An index past the end gives 0.
void *arenac_input(int index);
size_t arenac_input_size(int index);
const void *arenac_output(int index);
size_t arenac_output_size(int index);
void arenac_invoke(void);

#ifdef __riscv
#include "uart.h"
#define print uart_puts

// Reading a CSR is not part of plain rv32im, so it is switched on for this one
// instruction. 32 bits are enough: the testbench stops long before 2^32 cycles.
static uint32_t cycle_count(void)
{
    uint32_t n;
    __asm__ volatile(".option push\n\t"
                     ".option arch, +zicsr\n\t"
                     "csrr %0, mcycle\n\t"
                     ".option pop" : "=r"(n));
    return n;
}

static void print_cycles(uint32_t n)
{
    char text[11];
    char *p = text + sizeof text;

    *--p = 0;
    do
        *--p = (char)('0' + n % 10);
    while (n /= 10);
    print("cycles ");
    print(p);
    print("\n");
}
#else
#include <stdio.h>
static void print(const char *s) { fputs(s, stdout); }
static uint32_t cycle_count(void) { return 0; }
static void print_cycles(uint32_t n) { (void)n; }
#endif

// 32 bytes per line.
static void print_hex(const uint8_t *data, size_t size)
{
    static const char digits[] = "0123456789abcdef";
    char line[66];
    size_t n = 0;

    for (size_t i = 0; i < size; i++) {
        line[n++] = digits[data[i] >> 4];
        line[n++] = digits[data[i] & 15];
        if (n == 64 || i + 1 == size) {
            line[n++] = '\n';
            line[n] = 0;
            print(line);
            n = 0;
        }
    }
}

int main(void)
{
    for (int c = 0; c < CASES; c++) {
        // The arena also holds intermediate results, so every run needs its
        // inputs written again.
        size_t used = 0;
        for (int i = 0; arenac_input(i); i++) {
            uint8_t *to = arenac_input(i);
            const size_t size = arenac_input_size(i);
            if (size > CASE_BYTES - used)
                return 1;
            for (size_t k = 0; k < size; k++)
                to[k] = INPUTS[c][used++];
        }
        if (used != CASE_BYTES)
            return 1;

        const uint32_t start = cycle_count();
        arenac_invoke();
        const uint32_t cycles = cycle_count() - start;

        for (int i = 0; arenac_output(i); i++)
            print_hex(arenac_output(i), arenac_output_size(i));
        print_cycles(cycles);
    }
    print("DONE\n");
    return 0;
}
