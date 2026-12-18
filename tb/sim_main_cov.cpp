// Verilator C++ coverage harness wrapping rv32i_core + clint (via rv32i_cov_top)
// Compatible with Verilator 4.x and 5.x.
//
// Plusargs:
//   +IMEM_HEX=<path>      (required) 64KB word-per-line hex starting at 0x8000_0000
//   +DMEM_HEX=<path>      (optional) 64KB word-per-line hex starting at 0x8001_0000
//   +TOHOST_ADDR=<hex>    (default 0x8001FFF0)
//   +MAX_CYCLES=<int>     (default 200000)
//   +COV_OUT=<path>       (default coverage.dat)

#include "Vrv32i_cov_top.h"
#include "verilated.h"
#if VM_COVERAGE
#include "verilated_cov.h"
#endif

#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

namespace {

constexpr uint32_t kImemBase  = 0x80000000u;
constexpr uint32_t kImemWords = 16384u; // 64 KB
constexpr uint32_t kDmemBase  = 0x80010000u;
constexpr uint32_t kDmemWords = 16384u; // 64 KB
constexpr uint32_t kNopInst   = 0x00000013u;

bool load_hex(const std::string& path, std::vector<uint32_t>& mem) {
    std::ifstream ifs(path);
    if (!ifs.is_open()) {
        std::cerr << "[ERROR] Cannot open hex file: " << path << "\n";
        return false;
    }
    std::string line;
    size_t idx = 0;
    while (std::getline(ifs, line)) {
        // Strip comments/whitespace
        size_t pos = line.find("//");
        if (pos != std::string::npos) line = line.substr(0, pos);
        std::istringstream iss(line);
        std::string tok;
        while (iss >> tok) {
            if (tok[0] == '@') {
                idx = static_cast<size_t>(std::stoul(tok.substr(1), nullptr, 16));
                continue;
            }
            if (idx < mem.size()) {
                mem[idx] = static_cast<uint32_t>(std::stoul(tok, nullptr, 16));
            }
            ++idx;
        }
    }
    return true;
}

bool get_plusarg(int argc, char** argv, const std::string& key, std::string& val) {
    std::string prefix = "+" + key + "=";
    for (int i = 1; i < argc; ++i) {
        std::string arg(argv[i]);
        if (arg.rfind(prefix, 0) == 0) {
            val = arg.substr(prefix.size());
            return true;
        }
    }
    return false;
}

} // namespace

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);

    std::string imem_path;
    std::string dmem_path;
    std::string tohost_str = "0x8001FFF0";
    std::string max_cyc_str = "200000";
    std::string cov_out = "coverage.dat";

    if (!get_plusarg(argc, argv, "IMEM_HEX", imem_path)) {
        std::cerr << "[ERROR] +IMEM_HEX=<path> is required\n";
        return 2;
    }
    bool has_dmem = get_plusarg(argc, argv, "DMEM_HEX", dmem_path);
    get_plusarg(argc, argv, "TOHOST_ADDR", tohost_str);
    get_plusarg(argc, argv, "MAX_CYCLES", max_cyc_str);
    get_plusarg(argc, argv, "COV_OUT", cov_out);

    uint32_t tohost_addr = static_cast<uint32_t>(std::stoul(tohost_str, nullptr, 16));
    uint64_t max_cycles = std::stoull(max_cyc_str);

    std::vector<uint32_t> imem(kImemWords, 0u);
    std::vector<uint32_t> dmem(kDmemWords, 0u);

    if (!load_hex(imem_path, imem)) return 2;
    if (has_dmem && !load_hex(dmem_path, dmem)) return 2;

    Vrv32i_cov_top* top = new Vrv32i_cov_top;

    // Initial signals & reset
    top->clk         = 0;
    top->rst_n       = 0;
    top->imem_inst_i = kNopInst;
    top->s0_dat_i    = 0;
    top->s0_ack_i    = 0;
    top->s1_dat_i    = 0;
    top->s1_ack_i    = 0;
    top->eval();

    for (int r = 0; r < 4; ++r) {
        top->clk = 0;
        top->eval();
        uint32_t imem_addr = top->imem_addr_o;
        uint32_t next_inst = kNopInst;
        if (imem_addr >= kImemBase && imem_addr < kImemBase + (kImemWords * 4u)) {
            next_inst = imem[(imem_addr - kImemBase) >> 2];
        }
        top->clk = 1;
        top->eval();
        top->imem_inst_i = next_inst;
        top->eval();
    }

    top->clk   = 0;
    top->rst_n = 1;
    top->eval();

    bool tohost_seen = false;
    uint32_t tohost_val = 0;
    int tohost_wait_cnt = 0;
    uint64_t cycles = 0;
    uint64_t retired = 0;
    bool passed = false;

    while (cycles < max_cycles) {
        top->clk = 0;
        top->eval();

        // Sample synchronous memory & Wishbone slave inputs before posedge clk
        uint32_t imem_addr = top->imem_addr_o;
        uint32_t next_imem_inst = kNopInst;
        if (imem_addr >= kImemBase && imem_addr < kImemBase + (kImemWords * 4u)) {
            next_imem_inst = imem[(imem_addr - kImemBase) >> 2];
        }

        // Slave 0 (I-MEM read-only over Wishbone for .rodata)
        uint8_t  next_s0_ack = 0;
        uint32_t next_s0_dat = top->s0_dat_i;
        if (!top->s0_ack_i && top->s0_cyc_o && top->s0_stb_o) {
            uint32_t adr = top->s0_adr_o;
            uint32_t idx = (adr - kImemBase) >> 2;
            next_s0_dat = (!top->s0_we_o && idx < kImemWords) ? imem[idx] : 0u;
            next_s0_ack = 1;
        }

        // Slave 1 (D-MEM RW over Wishbone + tohost detection)
        uint8_t  next_s1_ack = 0;
        uint32_t next_s1_dat = top->s1_dat_i;
        bool     write_tohost_this_edge = false;
        uint32_t write_tohost_val = 0;
        if (!top->s1_ack_i && top->s1_cyc_o && top->s1_stb_o) {
            uint32_t adr = top->s1_adr_o;
            uint32_t idx = (adr - kDmemBase) >> 2;
            if (idx < kDmemWords) {
                if (top->s1_we_o) {
                    uint32_t cur = dmem[idx];
                    uint32_t wdat = top->s1_dat_o;
                    uint8_t  sel = top->s1_sel_o;
                    if (sel & 0x1u) cur = (cur & 0xFFFFFF00u) | (wdat & 0x000000FFu);
                    if (sel & 0x2u) cur = (cur & 0xFFFF00FFu) | (wdat & 0x0000FF00u);
                    if (sel & 0x4u) cur = (cur & 0xFF00FFFFu) | (wdat & 0x00FF0000u);
                    if (sel & 0x8u) cur = (cur & 0x00FFFFFFu) | (wdat & 0xFF000000u);
                    dmem[idx] = cur;
                    if (((adr & ~0x3u) == (tohost_addr & ~0x3u)) && (cur != 0u)) {
                        write_tohost_this_edge = true;
                        write_tohost_val = cur;
                    }
                } else {
                    next_s1_dat = dmem[idx];
                }
            }
            next_s1_ack = 1;
        }

        bool retire_now = (top->retire_valid_o != 0);

        // Rising clock edge: RTL FFs sample current inputs
        top->clk = 1;
        top->eval();

        // Update 1-cycle synchronous SRAM & Wishbone slave FF outputs
        top->imem_inst_i = next_imem_inst;
        top->s0_ack_i    = next_s0_ack;
        top->s0_dat_i    = next_s0_dat;
        top->s1_ack_i    = next_s1_ack;
        top->s1_dat_i    = next_s1_dat;
        top->eval();

        ++cycles;
        if (retire_now) {
            ++retired;
        }

        if (tohost_seen) {
            ++tohost_wait_cnt;
            if (retire_now || tohost_wait_cnt >= 8) {
                passed = (tohost_val == 1u);
                break;
            }
        }
        if (write_tohost_this_edge) {
            tohost_seen = true;
            tohost_val = write_tohost_val;
        }
    }

    top->final();

#if VM_COVERAGE
    VerilatedCov::write(cov_out.c_str());
#endif

    delete top;

    if (!tohost_seen) {
        std::cerr << "[FAIL] TIMEOUT after " << cycles << " cycles\n";
        return 1;
    }
    if (!passed) {
        std::cerr << "[FAIL] tohost=0x" << std::hex << tohost_val << std::dec
                  << " cycles=" << cycles << " retired=" << retired << "\n";
        return 1;
    }

    std::cout << "[PASS] tohost=0x00000001 cycles=" << cycles
              << " retired=" << retired << " cov=" << cov_out << "\n";
    return 0;
}
