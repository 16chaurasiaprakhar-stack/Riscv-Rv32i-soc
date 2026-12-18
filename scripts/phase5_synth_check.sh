#!/usr/bin/env bash
# =============================================================================
# Phase 5 Gate 1: Yosys Synthesis Dry-Run & Area Calibration (Space-Free Staging)
#
# Stages rtl/*.v (EXCLUDING behavioral sram_openram_1kb.v) and
# openlane/src/sram_openram_1kb_bb.v into /tmp/rv32i_p5_<uid>/synth_check,
# runs Yosys synthesis, verifies:
#   1. sram_openram_1kb was blackboxed (exactly 2 macro instances, DFFs < 10,000)
#   2. Zero inferred latches
#   3. Prints exact cell/area stats to calibrate DIE_AREA & CORE_AREA before P&R
#
# Usage:
#   bash scripts/phase5_synth_check.sh [--lib /path/to/sky130_fd_sc_hd__tt_025C_1v80.lib]
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
STD_LIB_ARG=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --lib)
            if [[ $# -lt 2 ]]; then
                echo "[ERROR] --lib requires a liberty file path" >&2
                exit 2
            fi
            STD_LIB_ARG="$2"
            shift 2
            ;;
        -h|--help)
            sed -n '2,15p' "$0"
            exit 0
            ;;
        *)
            echo "[ERROR] Unknown argument: $1" >&2
            exit 2
            ;;
    esac
done

for vlsi_bin in /apps/vlsi/bin /apps/vlsi/tools/*/bin /usr/local/bin; do
    if [[ -d "${vlsi_bin}" ]] && [[ ":${PATH}:" != *":${vlsi_bin}:"* ]]; then
        export PATH="${PATH}:${vlsi_bin}"
    fi
done

if [[ ! -f "${REPO_ROOT}/openlane/src/sram_openram_1kb_bb.v" ]]; then
    echo "[ERROR] Missing blackbox file: ${REPO_ROOT}/openlane/src/sram_openram_1kb_bb.v" >&2
    exit 2
fi

# Stage into space-free /tmp/rv32i_p5_<uid> using real files (Docker-safe)
UID_VAL="$(id -u)"
STAGE_BASE="/tmp/rv32i_p5_${UID_VAL}"
SYNTH_DIR="${STAGE_BASE}/synth_check"
rm -rf "${SYNTH_DIR}"
mkdir -p "${SYNTH_DIR}/rtl" "${SYNTH_DIR}/bb"

# Copy all rtl/*.v and headers EXCEPT behavioral sram_openram_1kb.v,
# and include OpenLane structural wrapper openlane/src/sram_openram_1kb_wrap.v
cp "${REPO_ROOT}/rtl/rv32i_defs.vh" "${SYNTH_DIR}/rtl/"
RTL_FILES=()
for vf in "${REPO_ROOT}/rtl/"*.v; do
    base_v="$(basename "${vf}")"
    if [[ "${base_v}" == "sram_openram_1kb.v" ]]; then
        continue
    fi
    cp "${vf}" "${SYNTH_DIR}/rtl/${base_v}"
    RTL_FILES+=("rtl/${base_v}")
done
cp "${REPO_ROOT}/openlane/src/sram_openram_1kb_wrap.v" "${SYNTH_DIR}/bb/sram_openram_1kb_wrap.v"
RTL_FILES+=("bb/sram_openram_1kb_wrap.v")
cp "${REPO_ROOT}/openlane/src/sram_openram_1kb_bb.v" "${SYNTH_DIR}/bb/sram_openram_1kb_bb.v"

# Locate Sky130 standard-cell liberty if available for exact um^2 area measurement
STD_LIB="${STD_LIB_ARG:-${SKY130_STD_LIB:-}}"
if [[ -z "${STD_LIB}" ]]; then
    for cand_pdk in "${PDK_ROOT:-}" /apps/vlsi/pdk /apps/vlsi/share/pdk /usr/share/pdk "${HOME}/.volare"; do
        [[ -z "${cand_pdk}" ]] && continue
        for variant in sky130A sky130B; do
            for sub in lib timing; do
                cand_lib="${cand_pdk}/${variant}/libs.ref/sky130_fd_sc_hd/${sub}/sky130_fd_sc_hd__tt_025C_1v80.lib"
                if [[ -f "${cand_lib}" ]]; then
                    STD_LIB="${cand_lib}"
                    break 3
                fi
            done
        done
    done
fi

YOSYS_SCRIPT="${SYNTH_DIR}/gate1_synth.ys"
YOSYS_LOG="${SYNTH_DIR}/gate1_synth.log"

{
    echo "# Auto-generated Gate 1 Yosys Synthesis Check"
    echo "read_verilog -Irtl -DSYNTHESIS -DUSE_POWER_PINS -lib bb/sram_openram_1kb_bb.v"
    for rf in "${RTL_FILES[@]}"; do
        echo "read_verilog -Irtl -DSYNTHESIS ${rf}"
    done
    echo "hierarchy -check -top rv32i_soc_top"
    echo "proc; opt"
    echo "flatten; opt"
    echo "fsm; opt; memory -nomap; opt"
    if [[ -n "${STD_LIB}" && -f "${STD_LIB}" ]]; then
        cp "${STD_LIB}" "${SYNTH_DIR}/stdcell.lib"
        echo "techmap; opt"
        echo "dfflibmap -liberty stdcell.lib"
        echo "abc -liberty stdcell.lib"
        echo "clean"
        echo "select -module rv32i_soc_top t:sky130_sram_1kbyte_1rw1r_32x256_8"
        echo "ls"
        echo "select -clear"
        echo "stat -liberty stdcell.lib"
    else
        echo "synth -top rv32i_soc_top"
        echo "clean"
        echo "select -module rv32i_soc_top t:sky130_sram_1kbyte_1rw1r_32x256_8"
        echo "ls"
        echo "select -clear"
        echo "stat"
    fi
} > "${YOSYS_SCRIPT}"

echo "========================================================================"
echo "[PHASE5-GATE1] Running Yosys Synthesis Dry-Run in ${SYNTH_DIR}"
if [[ -n "${STD_LIB}" && -f "${STD_LIB}" ]]; then
    echo "  Liberty : ${STD_LIB}"
else
    echo "  Liberty : (none found; running generic techmap — set PDK_ROOT or --lib for um^2 area)"
fi
echo "========================================================================"

if command -v yosys >/dev/null 2>&1; then
    if ! (cd "${SYNTH_DIR}" && yosys -q -l "${YOSYS_LOG}" -s "${YOSYS_SCRIPT}"); then
        echo "[GATE1 FAIL] Yosys failed — last 40 lines of ${YOSYS_LOG}:" >&2
        tail -n 40 "${YOSYS_LOG}" >&2 || true
        exit 1
    fi
elif command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    OL_IMG="${OPENLANE_IMAGE:-$(docker images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null | grep -i openlane | head -n 1 || true)}"
    if [[ -z "${OL_IMG}" ]]; then
        echo "[ERROR] Native 'yosys' not found and no OpenLane Docker image available." >&2
        exit 1
    fi
    echo "  Runtime : Docker (${OL_IMG})"
    docker run --rm \
        -v "${SYNTH_DIR}:/work" \
        -u "$(id -u):$(id -g)" \
        "${OL_IMG}" \
        /bin/bash -c "cd /work && yosys -q -l gate1_synth.log -s gate1_synth.ys"
else
    echo "[ERROR] 'yosys' not found on PATH and Docker OpenLane runtime unavailable." >&2
    exit 1
fi

python3 - "${YOSYS_LOG}" <<'PY'
import re
import sys
from pathlib import Path

log_path = Path(sys.argv[1])
text = log_path.read_text(encoding="utf-8", errors="replace")

# Extract the final top-level statistics section ("=== rv32i_soc_top ===")
sections = re.split(r"(?m)^===\s+(.+?)\s+===\s*$", text)
top_block = text
for i in range(1, len(sections), 2):
    if sections[i].strip() == "rv32i_soc_top":
        top_block = sections[i + 1]

print("\n--- Gate 1 Yosys Statistics (rv32i_soc_top) ---")
print(top_block.strip())
print("-----------------------------------------------")

# Parse cell counts from top_block (supports both Yosys `stat -liberty` and generic `stat`)
SUMMARY_TOKENS = {
    "wires", "wire", "public", "memories", "memory",
    "processes", "ports", "port", "cells", "submodules",
}
cells = {}
# Format A (Yosys stat -liberty): "<count>  <area|->  <cell_name>" (supports scientific notation e.g. 5.37E+04)
for m in re.finditer(r"(?m)^\s*(\d+)\s+(?:[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?\d+)?|-)\s+(\S+)\s*$", top_block):
    cnt, cname = int(m.group(1)), m.group(2)
    if cname not in SUMMARY_TOKENS:
        cells[cname] = cnt

if not cells:
    for m in re.finditer(r"(?m)^\s*(\S+)\s+(\d+)\s*$", top_block):
        cname, cnt = m.group(1), int(m.group(2))
        if cname not in SUMMARY_TOKENS:
            cells[cname] = cnt

sram_count = cells.get("sky130_sram_1kbyte_1rw1r_32x256_8", 0)
macro_insts = []
if "select -module rv32i_soc_top" in text:
    sel_sec = text.split("select -module rv32i_soc_top")[-1].split("select -clear")[0]
    macro_insts = [
        ln.strip() for ln in sel_sec.splitlines()
        if ln.strip() and ("u_imem" in ln or "u_dmem" in ln or "u_macro" in ln)
    ]

dff_count = 0
latch_cells = {}
for cname, cnt in cells.items():
    low = cname.lower()
    if "dlatch" in low or "latch" in low or low.startswith("sky130_fd_sc_hd__dl"):
        latch_cells[cname] = cnt
    elif "dff" in low or low.startswith("sky130_fd_sc_hd__df"):
        dff_count += cnt

area_m = re.search(r"Chip area for module '\\rv32i_soc_top':\s*([0-9.]+)", top_block)
stdcell_area = float(area_m.group(1)) if area_m else None

print(f"\n[CHECK] sky130_sram_1kbyte_1rw1r_32x256_8 instances : {sram_count} (expected 2)")
if macro_insts:
    print(f"[INFO]  Flattened macro instance names            : {', '.join(x for x in macro_insts if 'u_' in x)}")
print(f"[CHECK] Total inferred DFF cells                   : {dff_count} (limit < 10000 to guard un-blackboxed SRAM)")
print(f"[CHECK] Inferred latch cells                       : {sum(latch_cells.values())} {latch_cells if latch_cells else ''}")
if stdcell_area is not None:
    print(f"[STATS] Standard-cell area (excl. blackboxes): {stdcell_area:.2f} um^2")
    print(f"        At 45% stdcell target density -> stdcell budget ~ {stdcell_area / 0.45:.1f} um^2")
    print("        Macro size = 479.78 x 397.50 um each (2x macros = 381425.10 um^2). Calibrate DIE_AREA from total.")

failed = False
if sram_count != 2:
    print(f"[FAIL] Expected 2 blackboxed sky130_sram_1kbyte_1rw1r_32x256_8 instances, found {sram_count}.", file=sys.stderr)
    failed = True
if dff_count > 10000:
    print(f"[FAIL] DFF count ({dff_count}) > 10000 — behavioral SRAM likely leaked into synthesis!", file=sys.stderr)
    failed = True
if latch_cells:
    print(f"[FAIL] Inferred latches detected: {latch_cells}", file=sys.stderr)
    failed = True

if failed:
    sys.exit(1)

print("\n[GATE1 PASS] Blackbox integrity & zero-latch synthesis verified.")
print(f"Full Yosys log saved at: {log_path}")
PY
