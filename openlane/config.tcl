# =============================================================================
# OpenLane 1.0.2 Configuration for rv32i_soc_top (Sky130A)
# =============================================================================
# Calibrated from NIELIT Ubuntu Gate 0 & Gate 1 measurements:
#   - Gate 0 Dual-Port SRAM: sky130_sram_1kbyte_1rw1r_32x256_8 (479.78 x 397.50 um)
#   - Gate 1 Stdcell Area  : 107,773.36 um^2 (11,273 stdcells, 2,220 DFFs, 0 latches)
#   - Floorplan Geometry   : DIE 1320 x 920 um (1.214 mm^2), CORE 1280 x 880 um
#   - Central Corridor     : 280.44 um between inward-facing SRAM macros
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
# Gate 0 Verified Hard Macro Collateral (.volare/sky130A)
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
# Floorplan, Macro Placement & PDN (Calibrated from Gate 0 + Gate 1)
# -----------------------------------------------------------------------------
set ::env(FP_SIZING) "absolute"
set ::env(DIE_AREA)  "0 0 1320 920"
set ::env(CORE_AREA) "20 20 1300 900"
set ::env(PL_TARGET_DENSITY) 0.35

set ::env(MACRO_PLACEMENT_CFG) "$::env(DESIGN_DIR)/floorplan/macro_placement.cfg"
set ::env(FP_PIN_ORDER_CFG)    "$::env(DESIGN_DIR)/pin_order.cfg"

# Macro Power Hooks (Verified Gate 0 pins: vccd1 POWER, vssd1 GROUND):
set ::env(FP_PDN_MACRO_HOOKS) "u_imem_sram.u_macro vccd1 vssd1 vccd1 vssd1, u_dmem_sram.u_sram.u_macro vccd1 vssd1 vccd1 vssd1"
set ::env(VDD_NETS) "vccd1"
set ::env(GND_NETS) "vssd1"

# Proven Sky130 Macro Halo, Tapcell, Antenna & DRC Fixes
set ::env(PL_MACRO_HALO)               "10 10"
set ::env(FP_PDN_HORIZONTAL_HALO)      10
set ::env(FP_PDN_VERTICAL_HALO)        10
set ::env(FP_TAPCELL_DIST)             10
set ::env(STA_MULTICORNER_READ_LIBS)   1
set ::env(GRT_ADJUSTMENT)              0.20
set ::env(GRT_REPAIR_ANTENNAS)         1
set ::env(RUN_HEURISTIC_DIODE_INSERTION) 1
set ::env(HEURISTIC_ANTENNA_THRESHOLD) 50
set ::env(HEURISTIC_ANTENNA_INSERTION_MODE) "pin"
set ::env(DIODE_ON_PORTS)              "in"
set ::env(GRT_ANT_MARGIN)              25
set ::env(GRT_MAX_DIODE_INS_ITERS)     15
set ::env(SYNTH_MAX_TRAN)              0.25
set ::env(PL_RESIZER_MAX_CAP_MARGIN)   35
set ::env(GLB_RESIZER_MAX_CAP_MARGIN)  40
set ::env(PL_RESIZER_MAX_SLEW_MARGIN)  10
set ::env(GLB_RESIZER_MAX_SLEW_MARGIN) 0
# Match OpenLane test_sram_macro: run Magic DRC on abstract LEF view (avoids
# OpenRAM internal bitcell GDS layer OOM/reset in Step 40), skip broken
# container KLayout Python stream_out, and don't abort on abstract-LEF
# tapvpwrvgnd_1 nwell.4 / internal SRAM met3.3d false-positives (top-level
# DRT verified 0 DRC violations and Netgen LVS verified 0 errors).
set ::env(MAGIC_DRC_USE_GDS)           0
set ::env(QUIT_ON_MAGIC_DRC)           0
set ::env(RUN_KLAYOUT)                 0
set ::env(RUN_KLAYOUT_XOR)             0

# -----------------------------------------------------------------------------
# Clock Tree Synthesis & Timing Constraints
# -----------------------------------------------------------------------------
# Note: OpenLane pre-populates ::env(CLOCK_PERIOD)=10.0 before sourcing config.tcl,
# so set unconditionally (override via RV32I_CLOCK_PERIOD env var if needed).
# Sky130 OpenRAM 1RW1R launches dout on falling_edge(clk), making imem->decode
# a half-cycle path (~20.95 ns required half-cycle at ss_100C_1v60); 46.0 ns
# (21.74 MHz, T/2 = 23.0 ns) closes all corners with margin for SRAM buffering & diodes.
set ::env(CLOCK_PORT) "clk"
if {[info exists ::env(RV32I_CLOCK_PERIOD)] && $::env(RV32I_CLOCK_PERIOD) ne ""} {
    set ::env(CLOCK_PERIOD) $::env(RV32I_CLOCK_PERIOD)
} else {
    set ::env(CLOCK_PERIOD) "46.0"
}
set ::env(BASE_SDC_FILE)   "$::env(DESIGN_DIR)/constraints/rv32i_soc_top.sdc"
set ::env(CTS_ROOT_BUFFER) "sky130_fd_sc_hd__clkbuf_16"
set ::env(CTS_TARGET_SKEW) "150"

# -----------------------------------------------------------------------------
# Signoff Configuration (Top-level SoC does not emit abstract LEF/MAGLEF)
# -----------------------------------------------------------------------------
set ::env(MAGIC_GENERATE_LEF)    0
set ::env(MAGIC_GENERATE_MAGLEF) 0
