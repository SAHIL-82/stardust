// Unit test for rtl/alu.sv. Run it with "make test-alu".
//
// Two parts for each op:
//   1. Hand-written cases that show what the op must do, corner cases included.
//   2. 100,000 random inputs checked against a small C++ model.

#include <cstdint>
#include <cstdio>
#include <random>

#include "Valu.h"
#include "verilated.h"

// Same numbers as alu_op_e in rtl/alu.sv.
enum Op { ADD = 0, SLL = 1, SLT = 2, SLTU = 3, XOR = 4, SRL = 5, OR = 6, AND = 7, SUB = 8, SRA = 13 };

struct Case { Op op; uint32_t a, b, want; };

static const Case cases[] = {
    {ADD,  2,          3,          5},
    {ADD,  0xffffffff, 1,          0},            // wraps around, no carry out
    {ADD,  0x7fffffff, 1,          0x80000000},   // signed overflow is ignored

    {SUB,  5,          3,          2},
    {SUB,  0,          1,          0xffffffff},
    {SUB,  0x1234,     0x1234,     0},            // beq needs exactly zero here

    {SLL,  1,          31,         0x80000000},
    {SLL,  0xffffffff, 4,          0xfffffff0},
    {SLL,  0x12345678, 32,         0x12345678},   // only b[4:0] counts: 32 is 0
    {SLL,  1,          0xffffffe1, 2},            // only b[4:0] counts: this is 1

    {SLT,  0xffffffff, 0,          1},            // signed: -1 < 0
    {SLT,  0,          0xffffffff, 0},
    {SLT,  0x80000000, 0x7fffffff, 1},            // the subtraction overflows here
    {SLT,  0x7fffffff, 0x80000000, 0},
    {SLT,  7,          7,          0},

    {SLTU, 0xffffffff, 0,          0},            // unsigned: the largest number
    {SLTU, 0,          0xffffffff, 1},
    {SLTU, 0x80000000, 0x7fffffff, 0},
    {SLTU, 7,          7,          0},

    {XOR,  0xff00ff00, 0x0ff00ff0, 0xf0f0f0f0},
    {OR,   0xff00ff00, 0x0ff00ff0, 0xfff0fff0},
    {AND,  0xff00ff00, 0x0ff00ff0, 0x0f000f00},

    {SRL,  0x80000000, 31,         1},            // fills with zeros
    {SRL,  0x80000000, 4,          0x08000000},
    {SRL,  0x80000000, 32,         0x80000000},   // only b[4:0] counts

    {SRA,  0x80000000, 31,         0xffffffff},   // fills with the sign bit
    {SRA,  0x80000000, 4,          0xf8000000},
    {SRA,  0x7fffffff, 4,          0x07ffffff},
    {SRA,  0x80000000, 0,          0x80000000},
    {SRA,  0x80000000, 32,         0x80000000},   // only b[4:0] counts
};

static uint32_t model(Op op, uint32_t a, uint32_t b) {
    const uint32_t sh = b & 31;
    switch (op) {
        case ADD:  return a + b;
        case SUB:  return a - b;
        case SLL:  return a << sh;
        case SLT:  return int32_t(a) < int32_t(b);
        case SLTU: return a < b;
        case XOR:  return a ^ b;
        case SRL:  return a >> sh;
        case SRA:  return uint32_t(int32_t(a) >> sh);
        case OR:   return a | b;
        case AND:  return a & b;
    }
    return 0;
}

int main() {
    static const struct { Op op; const char* name; } ops[] = {
        {ADD, "ADD"}, {SUB, "SUB"}, {SLL, "SLL"}, {SLT, "SLT"}, {SLTU, "SLTU"},
        {XOR, "XOR"}, {SRL, "SRL"}, {SRA, "SRA"}, {OR, "OR"},   {AND, "AND"},
    };

    Valu alu;
    std::mt19937 rng(1);
    int good_ops = 0;

    for (const auto& [op, name] : ops) {
        int errors = 0;
        // Shows the first three mistakes of each op, which is enough to debug.
        auto check = [&](uint32_t a, uint32_t b, uint32_t want) {
            alu.op = op; alu.a = a; alu.b = b;
            alu.eval();
            if (alu.result != want && errors++ < 3)
                printf("FAIL %-4s a=%08x b=%08x: got %08x, want %08x\n",
                       name, a, b, uint32_t(alu.result), want);
        };

        for (const auto& c : cases)
            if (c.op == op) check(c.a, c.b, c.want);
        for (int i = 0; i < 100000; i++) {
            const uint32_t a = rng();
            const uint32_t b = i % 8 == 0 ? a : uint32_t(rng());   // equal inputs are rare, so force some
            check(a, b, model(op, a, b));
        }
        if (errors == 0) good_ops++;
    }

    printf("%d of 10 ALU ops correct\n", good_ops);
    return good_ops == 10 ? 0 : 1;
}
