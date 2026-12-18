#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

RTL_DIR="../rtl"
TB_DIR="../tb"
SIM_DIR="."

echo "========================================================"
echo "[1/7] Compiling and Running ALU Unit Test..."
echo "========================================================"
iverilog -Wall -I "$RTL_DIR" -o "$SIM_DIR/tb_alu.vvp" \
    "$RTL_DIR/alu.v" \
    "$TB_DIR/tb_alu.v"
vvp "$SIM_DIR/tb_alu.vvp"

echo ""
echo "========================================================"
echo "[2/7] Compiling and Running Regfile Unit Test..."
echo "========================================================"
iverilog -Wall -I "$RTL_DIR" -o "$SIM_DIR/tb_regfile.vvp" \
    "$RTL_DIR/regfile.v" \
    "$TB_DIR/tb_regfile.v"
vvp "$SIM_DIR/tb_regfile.vvp"

echo ""
echo "========================================================"
echo "[3/7] Compiling and Running Phase 1 Datapath Test..."
echo "========================================================"
iverilog -Wall -I "$RTL_DIR" -o "$SIM_DIR/tb_datapath.vvp" \
    "$RTL_DIR/alu.v" \
    "$RTL_DIR/regfile.v" \
    "$RTL_DIR/imm_gen.v" \
    "$RTL_DIR/decoder.v" \
    "$RTL_DIR/branch_unit.v" \
    "$RTL_DIR/forwarding_unit.v" \
    "$RTL_DIR/hazard_unit.v" \
    "$RTL_DIR/csr_file.v" \
    "$RTL_DIR/pipe_if_id.v" \
    "$RTL_DIR/pipe_id_ex.v" \
    "$RTL_DIR/pipe_ex_mem.v" \
    "$RTL_DIR/pipe_mem_wb.v" \
    "$RTL_DIR/load_store_unit.v" \
    "$RTL_DIR/rv32i_core.v" \
    "$TB_DIR/tb_datapath.v"
vvp "$SIM_DIR/tb_datapath.vvp"

echo ""
echo "========================================================"
echo "[4/7] Compiling and Running Phase 2 Memory and LSU Test..."
echo "========================================================"
iverilog -Wall -I "$RTL_DIR" -o "$SIM_DIR/tb_memory.vvp" \
    "$RTL_DIR/alu.v" \
    "$RTL_DIR/regfile.v" \
    "$RTL_DIR/imm_gen.v" \
    "$RTL_DIR/decoder.v" \
    "$RTL_DIR/branch_unit.v" \
    "$RTL_DIR/forwarding_unit.v" \
    "$RTL_DIR/hazard_unit.v" \
    "$RTL_DIR/csr_file.v" \
    "$RTL_DIR/clint.v" \
    "$RTL_DIR/pipe_if_id.v" \
    "$RTL_DIR/pipe_id_ex.v" \
    "$RTL_DIR/pipe_ex_mem.v" \
    "$RTL_DIR/pipe_mem_wb.v" \
    "$RTL_DIR/load_store_unit.v" \
    "$RTL_DIR/rv32i_core.v" \
    "$RTL_DIR/sram_openram_1kb.v" \
    "$RTL_DIR/wb_sram_adapter.v" \
    "$RTL_DIR/wb_intercon.v" \
    "$RTL_DIR/rv32i_soc_top.v" \
    "$TB_DIR/tb_memory.v"
vvp "$SIM_DIR/tb_memory.vvp"

echo ""
echo "========================================================"
echo "[5/7] Compiling and Running Phase 3 Trap and CSR Test..."
echo "========================================================"
iverilog -Wall -I "$RTL_DIR" -o "$SIM_DIR/tb_traps.vvp" \
    "$RTL_DIR/alu.v" \
    "$RTL_DIR/regfile.v" \
    "$RTL_DIR/imm_gen.v" \
    "$RTL_DIR/decoder.v" \
    "$RTL_DIR/branch_unit.v" \
    "$RTL_DIR/forwarding_unit.v" \
    "$RTL_DIR/hazard_unit.v" \
    "$RTL_DIR/csr_file.v" \
    "$RTL_DIR/clint.v" \
    "$RTL_DIR/pipe_if_id.v" \
    "$RTL_DIR/pipe_id_ex.v" \
    "$RTL_DIR/pipe_ex_mem.v" \
    "$RTL_DIR/pipe_mem_wb.v" \
    "$RTL_DIR/load_store_unit.v" \
    "$RTL_DIR/rv32i_core.v" \
    "$RTL_DIR/sram_openram_1kb.v" \
    "$RTL_DIR/wb_sram_adapter.v" \
    "$RTL_DIR/wb_intercon.v" \
    "$RTL_DIR/rv32i_soc_top.v" \
    "$TB_DIR/tb_traps.v"
vvp "$SIM_DIR/tb_traps.vvp"

echo ""
echo "========================================================"
echo "[6/7] Compiling and Running Adversarial Hazard Torture Test..."
echo "========================================================"
iverilog -Wall -I "$RTL_DIR" -o "$SIM_DIR/tb_hazards.vvp" \
    "$RTL_DIR/alu.v" \
    "$RTL_DIR/regfile.v" \
    "$RTL_DIR/imm_gen.v" \
    "$RTL_DIR/decoder.v" \
    "$RTL_DIR/branch_unit.v" \
    "$RTL_DIR/forwarding_unit.v" \
    "$RTL_DIR/hazard_unit.v" \
    "$RTL_DIR/csr_file.v" \
    "$RTL_DIR/clint.v" \
    "$RTL_DIR/pipe_if_id.v" \
    "$RTL_DIR/pipe_id_ex.v" \
    "$RTL_DIR/pipe_ex_mem.v" \
    "$RTL_DIR/pipe_mem_wb.v" \
    "$RTL_DIR/load_store_unit.v" \
    "$RTL_DIR/rv32i_core.v" \
    "$RTL_DIR/sram_openram_1kb.v" \
    "$RTL_DIR/wb_sram_adapter.v" \
    "$RTL_DIR/wb_intercon.v" \
    "$RTL_DIR/rv32i_soc_top.v" \
    "$TB_DIR/tb_hazards.v"
vvp "$SIM_DIR/tb_hazards.vvp"

echo ""
echo "========================================================"
echo "[7/7] Compiling and Running Randomized Hazard Fuzzer..."
echo "========================================================"
iverilog -Wall -I "$RTL_DIR" -o "$SIM_DIR/tb_fuzzer.vvp" \
    "$RTL_DIR/alu.v" \
    "$RTL_DIR/regfile.v" \
    "$RTL_DIR/imm_gen.v" \
    "$RTL_DIR/decoder.v" \
    "$RTL_DIR/branch_unit.v" \
    "$RTL_DIR/forwarding_unit.v" \
    "$RTL_DIR/hazard_unit.v" \
    "$RTL_DIR/csr_file.v" \
    "$RTL_DIR/pipe_if_id.v" \
    "$RTL_DIR/pipe_id_ex.v" \
    "$RTL_DIR/pipe_ex_mem.v" \
    "$RTL_DIR/pipe_mem_wb.v" \
    "$RTL_DIR/load_store_unit.v" \
    "$RTL_DIR/wb_intercon.v" \
    "$RTL_DIR/rv32i_core.v" \
    "$TB_DIR/tb_fuzzer.v"
vvp "$SIM_DIR/tb_fuzzer.vvp"

echo ""
echo "========================================================"
echo "ALL TESTS (UNIT, PHASES 1-3, HAZARDS, AND FUZZER) PASSED!"
echo "========================================================"
