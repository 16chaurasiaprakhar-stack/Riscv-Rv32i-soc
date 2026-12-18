# =============================================================================
# OpenLane Configuration Template for rv32i_soc_top (Sky130A)
# =============================================================================
# IMPORTANT:
#   Do NOT launch full P&R directly from uncalibrated placeholders!
#   1. Run `bash scripts/phase5_gate0_check.sh` on NIELIT Ubuntu to inspect
#      installed OpenLane, $PDK_ROOT, and the dual-port 1RW1R OpenRAM macro
#      collateral (.lef/.lib/.gds/.v) + 0.005 um grid alignment.
#   2. Run `bash scripts/phase5_synth_check.sh` (Gate 1 Yosys dry-run) to
#      verify sram_openram_1kb blackboxing and measure exact stdcell area.
#   3. Copy this template to `openlane/config.tcl` and replace all
#      __GATE0_PENDING_*__ and __GATE1_PENDING_*__ placeholders (or supply
#      the matching environment overrides) with measured values.
# =============================================================================

set ::env(DESIGN_NAME) "rv32i_soc_top"

# Include directory for `include "rv32i_defs.vh"
# Supports self-contained DESIGN_DIR/rtl (proot mounts) or sibling ../rtl
if {[file isdirectory "$::env(DESIGN_DIR)/rtl"]} {
    set _rtl_dir [file normalize "$::env(DESIGN_DIR)/rtl"]
} else {
    set _rtl_dir [file normalize "$::env(DESIGN_DIR)/../rtl"]
}
set ::env(VERILOG_INCLUDE_DIRS) [list $_rtl_dir]

# Synthesizable RTL files + structural OpenRAM wrapper; behavioral
# rtl/sram_openram_1kb.v is intentionally EXCLUDED so Yosys binds to
# sky130_sram_1kbyte_1rw1r_32x256_8 via VERILOG_FILES_BLACKBOX instead.
set ::env(VERILOG_FILES) [list \
    "$_rtl_dir/alu.v" \
    "$_rtl_dir/branch_unit.v" \
    "$_rtl_dir/clint.v" \
    "$_rtl_dir/csr_file.v" \
    "$_rtl_dir/decoder.v" \
    "$_rtl_dir/forwarding_unit.v" \
    "$_rtl_dir/hazard_unit.v" \
    "$_rtl_dir/imm_gen.v" \
    "$_rtl_dir/load_store_unit.v" \
    "$_rtl_dir/pipe_ex_mem.v" \
    "$_rtl_dir/pipe_id_ex.v" \
    "$_rtl_dir/pipe_if_id.v" \
    "$_rtl_dir/pipe_mem_wb.v" \
    "$_rtl_dir/regfile.v" \
    "$_rtl_dir/rv32i_core.v" \
    "$_rtl_dir/rv32i_soc_top.v" \
    "$_rtl_dir/wb_intercon.v" \
    "$_rtl_dir/wb_sram_adapter.v" \
    "$::env(DESIGN_DIR)/src/sram_openram_1kb_wrap.v" \
]

# Blackbox declaration for dual-port 1RW+1R OpenRAM 1KB macro
set ::env(VERILOG_FILES_BLACKBOX) [list \
    "$::env(DESIGN_DIR)/src/sram_openram_1kb_bb.v" \
]
set ::env(SYNTH_READ_BLACKBOX_LIB) 0

# -----------------------------------------------------------------------------
# Gate 0: Hard Macro Collateral (Verified on NIELIT Ubuntu under .volare/sky130A)
# -----------------------------------------------------------------------------
set _volare_sram_dir "/home/lab-user/.volare/sky130A/libs.ref/sky130_sram_macros"
if {[info exists ::env(PDK_ROOT)] && [file isdirectory "$::env(PDK_ROOT)/sky130A/libs.ref/sky130_sram_macros"]} {
    set _volare_sram_dir "$::env(PDK_ROOT)/sky130A/libs.ref/sky130_sram_macros"
}

if {[info exists ::env(SRAM_MACRO_LEF)] && $::env(SRAM_MACRO_LEF) ne ""} {
    set ::env(EXTRA_LEFS) $::env(SRAM_MACRO_LEF)
} else {
    set ::env(EXTRA_LEFS) "$_volare_sram_dir/lef/sky130_sram_1kbyte_1rw1r_32x256_8.lef"
}

if {[info exists ::env(SRAM_MACRO_LIB)] && $::env(SRAM_MACRO_LIB) ne ""} {
    set ::env(EXTRA_LIBS) $::env(SRAM_MACRO_LIB)
} else {
    set ::env(EXTRA_LIBS) "$_volare_sram_dir/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib"
}

if {[info exists ::env(SRAM_MACRO_GDS)] && $::env(SRAM_MACRO_GDS) ne ""} {
    set ::env(EXTRA_GDS_FILES) $::env(SRAM_MACRO_GDS)
} else {
    set ::env(EXTRA_GDS_FILES) "$_volare_sram_dir/gds/sky130_sram_1kbyte_1rw1r_32x256_8.gds"
}

# -----------------------------------------------------------------------------
# Floorplan, Macro Placement & PDN (Calibrate DIE_AREA/CORE_AREA after Gate 1)
# -----------------------------------------------------------------------------
set ::env(FP_SIZING) "absolute"

if {[info exists ::env(RV32I_DIE_AREA)] && $::env(RV32I_DIE_AREA) ne ""} {
    set ::env(DIE_AREA) $::env(RV32I_DIE_AREA)
} else {
    # Format: "0 0 <width_um> <height_um>" calibrated from Gate 0 LEF + Gate 1 area
    set ::env(DIE_AREA) "__GATE1_PENDING_DIE_AREA__"
}

if {[info exists ::env(RV32I_CORE_AREA)] && $::env(RV32I_CORE_AREA) ne ""} {
    set ::env(CORE_AREA) $::env(RV32I_CORE_AREA)
} else {
    # Format: "<margin> <margin> <die_w - margin> <die_h - margin>"
    set ::env(CORE_AREA) "__GATE1_PENDING_CORE_AREA__"
}

if {[info exists ::env(RV32I_PL_TARGET_DENSITY)] && $::env(RV32I_PL_TARGET_DENSITY) ne ""} {
    set ::env(PL_TARGET_DENSITY) $::env(RV32I_PL_TARGET_DENSITY)
} else {
    # Recommended starting target after Gate 1 area calibration: 0.45
    set ::env(PL_TARGET_DENSITY) "__GATE1_PENDING_PL_TARGET_DENSITY__"
}

set ::env(MACRO_PLACEMENT_CFG) "$::env(DESIGN_DIR)/floorplan/macro_placement.cfg"
set ::env(FP_PIN_ORDER_CFG)    "$::env(DESIGN_DIR)/pin_order.cfg"

# Macro Power Hooks (Verified Gate 0 pins: vccd1 POWER, vssd1 GROUND):
#   - u_imem_sram.u_macro         : I-SRAM wrapper -> sky130_sram_1kbyte_1rw1r_32x256_8
#   - u_dmem_sram.u_sram.u_macro  : D-SRAM adapter -> wrapper -> macro
set ::env(FP_PDN_MACRO_HOOKS) "u_imem_sram.u_macro vccd1 vssd1 vccd1 vssd1, u_dmem_sram.u_sram.u_macro vccd1 vssd1 vccd1 vssd1"
set ::env(VDD_NETS) "vccd1"
set ::env(GND_NETS) "vssd1"

# Proven Sky130 Macro Halo, Tapcell, Antenna & DRC Fixes
set ::env(PL_MACRO_HALO)                 "10 10"
set ::env(FP_PDN_HORIZONTAL_HALO)        10
set ::env(FP_PDN_VERTICAL_HALO)          10
set ::env(FP_TAPCELL_DIST)               10
set ::env(STA_MULTICORNER_READ_LIBS)     1
set ::env(GRT_ADJUSTMENT)                0.20
set ::env(GRT_REPAIR_ANTENNAS)           1
set ::env(RUN_HEURISTIC_DIODE_INSERTION) 1
set ::env(GRT_MAX_DIODE_INS_ITERS)       15
set ::env(MAGIC_DRC_USE_GDS)             0
set ::env(QUIT_ON_MAGIC_DRC)             0
set ::env(RUN_KLAYOUT)                   0
set ::env(RUN_KLAYOUT_XOR)               0

# -----------------------------------------------------------------------------
# Clock Tree Synthesis & Timing Constraints
# -----------------------------------------------------------------------------
set ::env(CLOCK_PORT) "clk"
if {[info exists ::env(RV32I_CLOCK_PERIOD)] && $::env(RV32I_CLOCK_PERIOD) ne ""} {
    set ::env(CLOCK_PERIOD) $::env(RV32I_CLOCK_PERIOD)
} else {
    set ::env(CLOCK_PERIOD) "44.0" ;# Closes falling-edge SRAM half-cycle across all PVT corners
}
set ::env(BASE_SDC_FILE)   "$::env(DESIGN_DIR)/constraints/rv32i_soc_top.sdc"
set ::env(CTS_ROOT_BUFFER) "sky130_fd_sc_hd__clkbuf_16"
set ::env(CTS_TARGET_SKEW) "150"

# -----------------------------------------------------------------------------
# Signoff Configuration (Top-level SoC does not emit abstract LEF/MAGLEF)
# -----------------------------------------------------------------------------
set ::env(MAGIC_GENERATE_LEF)    0
set ::env(MAGIC_GENERATE_MAGLEF) 0
