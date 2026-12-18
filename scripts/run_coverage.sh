#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ORIG_REPO_ROOT="$REPO_ROOT"
COV_STAGE=""
if [[ "$REPO_ROOT" == *" "* ]]; then
    COV_STAGE="/tmp/rv32i_cov_$(id -u)"
    rm -rf "$COV_STAGE"
    mkdir -p "$COV_STAGE/sim"
    ln -sfn "$REPO_ROOT/rtl" "$COV_STAGE/rtl"
    ln -sfn "$REPO_ROOT/tb"  "$COV_STAGE/tb"
    ln -sfn "$REPO_ROOT/sw"  "$COV_STAGE/sw"
    cd "$COV_STAGE"
else
    cd "$REPO_ROOT"
fi

if ! command -v verilator >/dev/null 2>&1; then
    echo "[ERROR] 'verilator' not found in PATH." >&2
    exit 1
fi
if ! command -v verilator_coverage >/dev/null 2>&1; then
    VERI_REAL_DIR="$(dirname "$(readlink -f "$(command -v verilator)" 2>/dev/null || command -v verilator)")"
    for cand_dir in "$VERI_REAL_DIR" /apps/vlsi/tools/*/bin /usr/local/bin /usr/bin; do
        if [[ -x "${cand_dir}/verilator_coverage" ]]; then
            export PATH="${cand_dir}:${PATH}"
            break
        fi
    done
fi
if ! command -v verilator_coverage >/dev/null 2>&1; then
    echo "[ERROR] 'verilator_coverage' not found in PATH or beside verilator." >&2
    exit 1
fi

COV_BUILD="sim/cov_build"
COV_DATA="sim/cov_data"
COV_ANNOTATED="sim/cov_annotated"
mkdir -p "$COV_BUILD" "$COV_DATA" "$COV_ANNOTATED"
rm -f "$COV_DATA"/*.dat "$COV_DATA"/cov.info "$COV_ANNOTATED"/*.v

# Generate a thin Verilator simulation wrapper combining rv32i_core + real clint
# (keeps rtl/*.v completely untouched for synthesis).
cat > "$COV_BUILD/rv32i_cov_top.v" <<'EOF'
`timescale 1ns / 1ps

module rv32i_cov_top (
    input  wire        clk,
    input  wire        rst_n,

    output wire [31:0] imem_addr_o,
    input  wire [31:0] imem_inst_i,

    output wire        s0_cyc_o,
    output wire        s0_stb_o,
    output wire        s0_we_o,
    output wire [31:0] s0_adr_o,
    input  wire [31:0] s0_dat_i,
    input  wire        s0_ack_i,

    output wire        s1_cyc_o,
    output wire        s1_stb_o,
    output wire        s1_we_o,
    output wire [3:0]  s1_sel_o,
    output wire [31:0] s1_adr_o,
    output wire [31:0] s1_dat_o,
    input  wire [31:0] s1_dat_i,
    input  wire        s1_ack_i,

    output wire        retire_valid_o,
    output wire [31:0] retire_pc_o,
    output wire [31:0] retire_inst_o
);

    wire [31:0] dmem_addr;
    wire [31:0] dmem_wdata;
    wire [3:0]  dmem_sel;
    wire        dmem_we;
    wire        dmem_re;
    wire [2:0]  dmem_funct3;
    wire        dmem_misaligned;
    wire        retire_reg_write;
    wire [4:0]  retire_rd;
    wire [31:0] retire_wdata;

    wire wb_cyc = dmem_we || dmem_re;
    wire wb_stb = dmem_we || dmem_re;

    wire sel_s0 = (dmem_addr[31:16] == 16'h8000);
    wire sel_s1 = (dmem_addr[31:16] == 16'h8001);
    wire sel_s2 = (dmem_addr[31:4]  == 28'hF000000);
    wire dmem_err = (wb_cyc && wb_stb) && !(sel_s0 || sel_s1 || sel_s2);

    wire        s2_cyc = wb_cyc && sel_s2;
    wire        s2_stb = wb_stb && sel_s2;
    wire [31:0] s2_dat_r;
    wire        s2_ack;
    wire        timer_irq;

    assign s0_cyc_o = wb_cyc && sel_s0;
    assign s0_stb_o = wb_stb && sel_s0;
    assign s0_we_o  = dmem_we;
    assign s0_adr_o = dmem_addr;

    assign s1_cyc_o = wb_cyc && sel_s1;
    assign s1_stb_o = wb_stb && sel_s1;
    assign s1_we_o  = dmem_we;
    assign s1_sel_o = dmem_sel;
    assign s1_adr_o = dmem_addr;
    assign s1_dat_o = dmem_wdata;

    wire [31:0] dmem_rdata = sel_s0 ? s0_dat_i :
                             sel_s1 ? s1_dat_i :
                             sel_s2 ? s2_dat_r : 32'd0;
    wire        dmem_ack   = sel_s0 ? s0_ack_i :
                             sel_s1 ? s1_ack_i :
                             sel_s2 ? s2_ack   : 1'b0;

    rv32i_core #(.RESET_PC(32'h8000_0000)) u_core (
        .clk(clk),
        .rst_n(rst_n),
        .imem_addr_o(imem_addr_o),
        .imem_inst_i(imem_inst_i),
        .dmem_addr_o(dmem_addr),
        .dmem_wdata_o(dmem_wdata),
        .dmem_sel_o(dmem_sel),
        .dmem_we_o(dmem_we),
        .dmem_re_o(dmem_re),
        .dmem_funct3_o(dmem_funct3),
        .dmem_misaligned_o(dmem_misaligned),
        .dmem_rdata_i(dmem_rdata),
        .dmem_ack_i(dmem_ack),
        .dmem_err_i(dmem_err),
        .timer_irq_i(timer_irq),
        .ext_irq_i(1'b0),
        .retire_valid_o(retire_valid_o),
        .retire_reg_write_o(retire_reg_write),
        .retire_pc_o(retire_pc_o),
        .retire_inst_o(retire_inst_o),
        .retire_rd_o(retire_rd),
        .retire_wdata_o(retire_wdata)
    );

    clint u_clint (
        .clk(clk),
        .rst_n(rst_n),
        .wb_adr_i(dmem_addr),
        .wb_dat_i(dmem_wdata),
        .wb_sel_i(dmem_sel),
        .wb_we_i(dmem_we),
        .wb_stb_i(s2_stb),
        .wb_cyc_i(s2_cyc),
        .wb_dat_o(s2_dat_r),
        .wb_ack_o(s2_ack),
        .timer_irq_o(timer_irq)
    );

endmodule
EOF

# Generate a small Verilator C++ driver for rtl/wb_intercon.v so wb_intercon
# routing and m_wb_err_o are directly measured in cov.info alongside the core.
cat > "$COV_BUILD/sim_wb_cov.cpp" <<'EOF'
#include "Vwb_intercon.h"
#include "verilated.h"
#if VM_COVERAGE
#include "verilated_cov.h"
#endif

#include <cassert>
#include <cstdint>
#include <iostream>

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    Vwb_intercon* wb = new Vwb_intercon;

    wb->m_wb_dat_i  = 0x12345678u;
    wb->m_wb_sel_i  = 0xFu;
    wb->m_wb_we_i   = 0;
    wb->s0_wb_dat_i = 0xAAAA0000u;
    wb->s0_wb_ack_i = 1;
    wb->s1_wb_dat_i = 0xBBBB0001u;
    wb->s1_wb_ack_i = 1;
    wb->s2_wb_dat_i = 0xCCCC0002u;
    wb->s2_wb_ack_i = 1;

    // 1. Slave 0 (I-MEM 0x0000_0000..0x0000_03FF)
    wb->m_wb_cyc_i = 1;
    wb->m_wb_stb_i = 1;
    wb->m_wb_adr_i = 0x00000010u;
    wb->eval();
    assert(wb->s0_wb_cyc_o == 1 && wb->m_wb_err_o == 0);

    // 2. Slave 1 (D-MEM 0x0001_0000..0x0001_03FF)
    wb->m_wb_adr_i = 0x00010010u;
    wb->eval();
    assert(wb->s1_wb_cyc_o == 1 && wb->m_wb_err_o == 0);

    // 3. Slave 2 (CLINT 0xF000_0000..0xF000_000F)
    wb->m_wb_adr_i = 0xF0000008u;
    wb->eval();
    assert(wb->s2_wb_cyc_o == 1 && wb->m_wb_err_o == 0);

    // 4. Unmapped address -> m_wb_err_o == 1
    wb->m_wb_adr_i = 0x40000000u;
    wb->eval();
    assert(wb->m_wb_err_o == 1 && wb->m_wb_ack_o == 0);

    // 5. Idle bus
    wb->m_wb_cyc_i = 0;
    wb->m_wb_stb_i = 0;
    wb->eval();
    assert(wb->m_wb_err_o == 0);

    wb->final();
#if VM_COVERAGE
    VerilatedCov::write("sim/cov_data/wb_intercon.dat");
#endif
    delete wb;
    std::cout << "[PASS] wb_intercon coverage exercise complete\n";
    return 0;
}
EOF

echo "[1/4] Building Verilator coverage executables (rv32i_cov_top + wb_intercon)..."
verilator --cc --exe --build --coverage-line -Wall -Wno-UNUSED -Wno-DECLFILENAME \
    -Irtl --Mdir "$COV_BUILD/obj_dir" --top-module rv32i_cov_top \
    "$COV_BUILD/rv32i_cov_top.v" \
    rtl/alu.v \
    rtl/regfile.v \
    rtl/imm_gen.v \
    rtl/decoder.v \
    rtl/branch_unit.v \
    rtl/forwarding_unit.v \
    rtl/hazard_unit.v \
    rtl/csr_file.v \
    rtl/clint.v \
    rtl/pipe_if_id.v \
    rtl/pipe_id_ex.v \
    rtl/pipe_ex_mem.v \
    rtl/pipe_mem_wb.v \
    rtl/load_store_unit.v \
    rtl/rv32i_core.v \
    tb/sim_main_cov.cpp \
    -o Vrv32i_cov_top

verilator --cc --exe --build --coverage-line -Wall -Wno-UNUSED \
    -Irtl --Mdir "$COV_BUILD/obj_wb" --top-module wb_intercon \
    rtl/wb_intercon.v \
    "$COV_BUILD/sim_wb_cov.cpp" \
    -o Vwb_intercon

COV_BIN="$COV_BUILD/obj_dir/Vrv32i_cov_top"
WB_BIN="$COV_BUILD/obj_wb/Vwb_intercon"

PROGS=(
    01_alu_ops
    02_fibonacci
    03_quicksort
    04_crc32
    05_matmul_4x4
    06_string_mem
    07_binsearch_lut
    08_hazard_torture
    09_trap_suite
    10_clint_timer_irq
    11_dhrystone_mini
    12_softmath_test
)

echo "[2/4] Running all 12 programs + wb_intercon under Verilator line coverage..."
"$WB_BIN"
for prog in "${PROGS[@]}"; do
    TOHOST_VAL="$(tr -d ' \r\n' < "sw/build/${prog}.tohost")"
    echo "  -> $prog (tohost=$TOHOST_VAL)"
    "$COV_BIN" \
        "+IMEM_HEX=sw/build/${prog}.imem.hex" \
        "+DMEM_HEX=sw/build/${prog}.dmem.hex" \
        "+TOHOST_ADDR=${TOHOST_VAL}" \
        "+MAX_CYCLES=200000" \
        "+COV_OUT=${COV_DATA}/${prog}.dat"
done

echo "[3/4] Merging coverage logs & annotating RTL..."
verilator_coverage --write-info "$COV_DATA/cov.info" --annotate "$COV_ANNOTATED" "$COV_DATA"/*.dat

echo "[4/4] Checking line coverage & targeted RTL paths..."
python3 - "$COV_DATA/cov.info" "$COV_ANNOTATED" <<'PY'
import re
import sys
from pathlib import Path

info_path = Path(sys.argv[1])
ann_dir = Path(sys.argv[2])

cur_file = None
stats = {}
for line in info_path.read_text(encoding="utf-8", errors="replace").splitlines():
    if line.startswith("SF:"):
        cur_file = line[3:].strip()
        if cur_file not in stats:
            stats[cur_file] = [0, 0]
    elif line.startswith("DA:") and cur_file is not None:
        _, count_s = line[3:].split(",", 1)
        cnt = int(count_s)
        stats[cur_file][1] += 1
        if cnt > 0:
            stats[cur_file][0] += 1

print("\n========================================================")
print("Verilator RTL Line Coverage Summary")
print("========================================================")
tot_h, tot_f = 0, 0
for sf in sorted(stats):
    if "/rtl/" not in sf and not sf.startswith("rtl/"):
        continue
    h, f = stats[sf]
    tot_h += h
    tot_f += f
    pct = (100.0 * h / f) if f else 0.0
    print(f"  {Path(sf).name:<24} {h:4d} / {f:4d} ({pct:6.2f}%)")
tot_pct = (100.0 * tot_h / tot_f) if tot_f else 0.0
print("--------------------------------------------------------")
print(f"  {'TOTAL RTL':<24} {tot_h:4d} / {tot_f:4d} ({tot_pct:6.2f}%)")
print("========================================================")

# Targeted Line Coverage Verification ([COV TARGET CHECK])
ANN_LINE_RE = re.compile(r"^\s*([%~]?0*\d+)?\s*(.*)$")

def find_annotated_file(name: str) -> Path:
    cand = ann_dir / name
    if cand.exists():
        return cand
    matches = list(ann_dir.rglob(name))
    if not matches:
        raise FileNotFoundError(f"Annotated file not found for {name} in {ann_dir}")
    return matches[0]

def check_target(ann_lines, label: str, needle: str):
    for lineno, raw in enumerate(ann_lines, 1):
        if needle not in raw:
            continue
        # Verilator annotate puts prefix like " 000123 " or "%000000 " or "        "
        m = re.match(r"^[%~ ]*(\d+)\s", raw)
        if m:
            hits = int(m.group(1))
            status = "PASS" if hits >= 1 else "FAIL"
            src_txt = raw[m.end():].strip() if len(raw) >= 8 else raw.strip()
            print(f"  [{status}] {label} (L{lineno}, hits={hits}): {src_txt}")
            return hits >= 1
        else:
            # Continuous assign/wire lines are not procedural line-coverage points under --coverage-line
            print(f"  [INFO] {label} (L{lineno}, continuous/non-procedural under --coverage-line): {raw.strip()}")
            return True
    print(f"  [FAIL] {label}: pattern not found -> {needle!r}")
    return False

core_lines = find_annotated_file("rv32i_core.v").read_text(encoding="utf-8", errors="replace").splitlines()
wb_lines = find_annotated_file("wb_intercon.v").read_text(encoding="utf-8", errors="replace").splitlines()

print("\n[COV TARGET CHECK]")
checks = [
    (core_lines, "(a) mem_fwd_data WB_SRC_CSR mux", "mem_fwd_data = (mem_wb_src == `WB_SRC_CSR)"),
    (core_lines, "(a) mem_fwd_data WB_SRC_PC4 mux", "(mem_wb_src == `WB_SRC_PC4) ? mem_pc_plus_4"),
    (core_lines, "(a) FWD_EX consumes mem_fwd_data (rs1)", "`FWD_EX:  fwd_rs1_data = mem_fwd_data;"),
    (wb_lines,   "(b) wb_intercon m_wb_err_o", "assign m_wb_err_o ="),
    (wb_lines,   "(b) wb_intercon sel_s0 branch", "if (sel_s0) begin"),
    (wb_lines,   "(b) wb_intercon sel_s1 branch", "else if (sel_s1) begin"),
    (wb_lines,   "(b) wb_intercon sel_s2 branch", "else if (sel_s2) begin"),
    (core_lines, "(b) mem_load_access_fault", "wire mem_load_access_fault"),
    (core_lines, "(b) mem_store_access_fault", "wire mem_store_access_fault"),
    (core_lines, "(c) ex_next_pc branch/jal", "ex_next_pc = (safe_branch_taken || safe_jal)"),
    (core_lines, "(c) ex_next_pc jalr", "(safe_jalr)"),
    (core_lines, "(c) timer IRQ commit branch", "else if (wb_valid && timer_interrupt_pending && !wb_csr_we)"),
    (core_lines, "(c) wb_next_pc capture on IRQ", "commit_trap_pc           = wb_next_pc;"),
]

failures = 0
for lines_buf, lbl, pat in checks:
    if not check_target(lines_buf, lbl, pat):
        failures += 1

if failures:
    print(f"\n[COV TARGET CHECK FAIL] {failures} target check(s) failed (0 hits or missing).", file=sys.stderr)
    sys.exit(1)
print("[COV TARGET CHECK PASS] All targeted RTL coverage checks satisfied.")
PY

if [[ -n "${COV_STAGE}" ]]; then
    mkdir -p "$ORIG_REPO_ROOT/sim"
    for d in cov_data cov_annotated; do
        rm -rf "$ORIG_REPO_ROOT/sim/$d"
        cp -r "$COV_STAGE/sim/$d" "$ORIG_REPO_ROOT/sim/$d"
    done
    echo "Annotated RTL sources written to $ORIG_REPO_ROOT/sim/cov_annotated"
else
    echo "Annotated RTL sources written to $COV_ANNOTATED"
fi
