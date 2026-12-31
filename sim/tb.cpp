// Verilator testbench for stardust.
//
//   tb [--max-cycles N] [--trace] [--csv FILE] test.elf [more.elf ...]
//
// Each ELF gets a fresh, reset SoC. A test ends when the program writes a
// nonzero word to its "tohost" symbol: 1 means pass, anything else means test
// number (value >> 1) failed. For a C program that number is its exit code.
// Prints failures, one summary line, and whatever the program sends to the UART.
//
//   --trace     write test.elf.trace: one line per retired instruction, in the
//               same format as Spike's --log-commits
//   --csv FILE  write the cycles, instructions and CPI of each program that passed

#include <cinttypes>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iterator>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

#include "Vsoc.h"
#include "Vsoc___024root.h"
#include "verilated.h"

static constexpr uint32_t MEM_BASE = 0x80000000u;

// ---------------------------------------------------------------- ELF loader
// macOS has no <elf.h>, so the few ELF32 structures we need are written here.
// The host and the target are both little-endian, so plain copies are correct.

struct ElfHeader {
    uint8_t  ident[16];
    uint16_t type, machine;
    uint32_t version, entry, phoff, shoff, flags;
    uint16_t ehsize, phentsize, phnum, shentsize, shnum, shstrndx;
};
struct ProgramHeader {
    uint32_t type, offset, vaddr, paddr, filesz, memsz, flags, align;
};
struct SectionHeader {
    uint32_t name, type, flags, addr, offset, size, link, info, addralign, entsize;
};
struct Symbol {
    uint32_t name, value, size;
    uint8_t  info, other;
    uint16_t shndx;
};

static constexpr uint32_t PT_LOAD = 1, SHT_SYMTAB = 2;
static constexpr uint16_t EM_RISCV = 243;

class Elf {
public:
    explicit Elf(const std::string& path) {
        std::ifstream f(path, std::ios::binary);
        if (!f) throw std::runtime_error("cannot open file");
        bytes_.assign(std::istreambuf_iterator<char>(f), {});
        header_ = read<ElfHeader>(0);
        const uint8_t magic[6] = {0x7f, 'E', 'L', 'F', 1 /* 32-bit */, 1 /* little-endian */};
        if (memcmp(header_.ident, magic, sizeof magic) != 0 || header_.machine != EM_RISCV)
            throw std::runtime_error("not a 32-bit RISC-V ELF file");
    }

    // Copy every loadable segment into memory (an array of 32-bit words).
    void load(uint8_t* mem, size_t mem_size) const {
        for (int i = 0; i < header_.phnum; i++) {
            auto ph = read<ProgramHeader>(header_.phoff + size_t(i) * header_.phentsize);
            if (ph.type != PT_LOAD || ph.memsz == 0) continue;
            const uint64_t start = uint64_t(ph.paddr) - MEM_BASE;
            if (ph.paddr < MEM_BASE || start + ph.memsz > mem_size)
                throw std::runtime_error("segment does not fit in memory");
            check(ph.offset, ph.filesz);
            memcpy(mem + start, &bytes_[ph.offset], ph.filesz);
        }
    }

    uint32_t symbol(const char* wanted) const {
        for (int i = 0; i < header_.shnum; i++) {
            auto sh = section(i);
            if (sh.type != SHT_SYMTAB) continue;
            const auto names = section(sh.link);
            for (uint32_t off = 0; off + sizeof(Symbol) <= sh.size; off += sizeof(Symbol)) {
                auto sym = read<Symbol>(size_t(sh.offset) + off);
                const size_t at = size_t(names.offset) + sym.name;
                const size_t len = strlen(wanted) + 1;   // include the final zero
                if (at + len <= bytes_.size() && memcmp(&bytes_[at], wanted, len) == 0)
                    return sym.value;
            }
        }
        throw std::runtime_error(std::string("no symbol named ") + wanted);
    }

private:
    void check(size_t off, size_t len) const {
        if (off + len > bytes_.size()) throw std::runtime_error("ELF file is cut short");
    }
    template <class T> T read(size_t off) const {
        check(off, sizeof(T));
        T t;
        memcpy(&t, &bytes_[off], sizeof t);
        return t;
    }
    SectionHeader section(uint32_t i) const {
        return read<SectionHeader>(header_.shoff + size_t(i) * header_.shentsize);
    }

    std::vector<uint8_t> bytes_;
    ElfHeader header_;
};

// ---------------------------------------------------------------- simulation

using File = std::unique_ptr<FILE, int (*)(FILE*)>;

static File create(const std::string& path) {
    File f(fopen(path.c_str(), "w"), fclose);
    if (!f) throw std::runtime_error("cannot write " + path);
    return f;
}

// One line for the instruction in stage 3, for example
//   0x80000010 (0x00a00513) x10 0x0000000a
//   0x80000014 (0x00a10023) mem 0x800ffff0 0x0a
static void write_trace(FILE* f, const Vsoc___024root& s) {
    const uint32_t instr = s.soc__DOT__u_core__DOT__trace_instr;
    fprintf(f, "0x%08x (0x%08x)", s.soc__DOT__u_core__DOT__trace_pc, instr);
    if (s.soc__DOT__u_core__DOT__wb_we)
        fprintf(f, " x%-2d 0x%08x", s.soc__DOT__u_core__DOT__wb_rd,
                s.soc__DOT__u_core__DOT__wb_data);
    if (s.soc__DOT__u_core__DOT__trace_store) {
        const int bytes = 1 << (instr >> 12 & 3);   // sb, sh, sw
        const uint32_t mask = 0xffffffffu >> (32 - 8 * bytes);
        fprintf(f, " mem 0x%08x 0x%0*x", s.soc__DOT__u_core__DOT__trace_addr, 2 * bytes,
                s.soc__DOT__u_core__DOT__trace_data & mask);
    }
    fputc('\n', f);
}

struct Result {
    std::string problem;         // empty on a pass, else what went wrong
    uint64_t cycles = 0;         // from the end of reset to the write to tohost
    uint64_t instructions = 0;   // retired in that time
};

// Runs one program. "trace" may be null.
static Result run(const std::string& path, uint64_t max_cycles, FILE* trace) {
    const Elf elf(path);

    VerilatedContext ctx;
    ctx.randReset(2);     // start flip-flops at random values, to catch missing resets
    ctx.randSeed(1);      // ... but the same ones each time
    Vsoc soc(&ctx);

    auto tick = [&] {
        soc.clk = 0; soc.eval();
        soc.clk = 1; soc.eval();
    };

    soc.rst = 1;
    tick();
    tick();

    auto& mem = soc.rootp->soc__DOT__u_sram__DOT__mem;
    memset(&mem[0], 0, sizeof mem);
    elf.load(reinterpret_cast<uint8_t*>(&mem[0]), sizeof mem);

    const uint32_t tohost = elf.symbol("tohost");
    const uint32_t index = (tohost - MEM_BASE) / 4;
    if (tohost < MEM_BASE || index >= sizeof mem / 4 || tohost % 4 != 0)
        throw std::runtime_error("tohost is outside memory");

    soc.rst = 0;
    Result result;
    while (result.cycles < max_cycles) {
        tick();
        result.cycles++;
        if (soc.rootp->soc__DOT__u_core__DOT__trace_valid) {
            result.instructions++;
            if (trace) write_trace(trace, *soc.rootp);
        }
        if (soc.uart_tx_valid) putchar(soc.uart_tx_data);

        const uint32_t value = mem[index];
        if (value == 0) continue;
        if (value != 1) result.problem = "test " + std::to_string(value >> 1) + " failed";
        return result;
    }
    result.problem = "no result after " + std::to_string(max_cycles) + " cycles";
    return result;
}

int main(int argc, char** argv) {
    uint64_t max_cycles = 100000;
    bool want_trace = false;
    std::string csv_path;
    std::vector<std::string> files;
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--max-cycles") == 0 && i + 1 < argc)
            max_cycles = strtoull(argv[++i], nullptr, 0);
        else if (strcmp(argv[i], "--csv") == 0 && i + 1 < argc)
            csv_path = argv[++i];
        else if (strcmp(argv[i], "--trace") == 0)
            want_trace = true;
        else
            files.push_back(argv[i]);
    }
    if (files.empty()) {
        fprintf(stderr, "usage: tb [--max-cycles N] [--trace] [--csv FILE] test.elf ...\n");
        return 2;
    }

    std::string csv = "program,cycles,instructions,cpi\n";
    size_t passed = 0;
    for (const auto& path : files) {
        const std::string name = path.substr(path.rfind('/') + 1);
        Result result;
        try {
            File trace(nullptr, fclose);
            if (want_trace) trace = create(path + ".trace");
            result = run(path, max_cycles, trace.get());
        } catch (const std::exception& e) {
            result.problem = e.what();
        }
        if (!result.problem.empty()) {
            printf("FAIL %s: %s\n", name.c_str(), result.problem.c_str());
            continue;
        }
        passed++;
        char row[128];
        snprintf(row, sizeof row, ",%" PRIu64 ",%" PRIu64 ",%.3f\n", result.cycles,
                 result.instructions, double(result.cycles) / double(result.instructions));
        csv += name + row;
    }
    printf("%zu of %zu tests passed\n", passed, files.size());

    if (!csv_path.empty()) {
        try {
            fputs(csv.c_str(), create(csv_path).get());
        } catch (const std::exception& e) {
            fprintf(stderr, "%s\n", e.what());
            return 2;
        }
    }
    return passed == files.size() ? 0 : 1;
}
