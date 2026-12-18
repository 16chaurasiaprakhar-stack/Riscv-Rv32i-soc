#!/usr/bin/env bash
# =============================================================================
# Phase 5 Staged Space-Free OpenLane Wrapper (NIELIT Ubuntu Server)
#
# Runs Gate 0 (environment + macro + 5 nm grid probe) and Gate 1 (Yosys-only
# blackbox/latch dry-run) in space-free /tmp/rv32i_p5_<uid>, verifies that
# openlane/config.tcl and openlane/floorplan/macro_placement.cfg exist and
# contain NO uncalibrated placeholders, and then executes OpenLane P&R +
# optional 3-corner OpenSTA signoff.
#
# Usage:
#   bash scripts/run_phase5_linux.sh [--tag run_p5_1] [--gate0-only] [--gate1-only]
#                                    [--skip-gate0] [--skip-gate1] [--docker|--native]
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

TAG="run_p5_1"
GATE0_ONLY=0
GATE1_ONLY=0
SKIP_GATE0=0
SKIP_GATE1=0
RUNTIME_MODE="auto"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --tag)
            if [[ $# -lt 2 ]]; then
                echo "[ERROR] --tag requires a run tag name" >&2
                exit 2
            fi
            TAG="$2"
            shift 2
            ;;
        --gate0-only) GATE0_ONLY=1; shift ;;
        --gate1-only) GATE1_ONLY=1; shift ;;
        --skip-gate0) SKIP_GATE0=1; shift ;;
        --skip-gate1) SKIP_GATE1=1; shift ;;
        --docker)     RUNTIME_MODE="docker"; shift ;;
        --native)     RUNTIME_MODE="native"; shift ;;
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

log_sec() {
    printf '\n========================================================================\n'
    printf '[PHASE5-LINUX] %s\n' "$1"
    printf '========================================================================\n'
}

# -----------------------------------------------------------------------------
# 1. Gate 0 & Gate 1 Mandatory Pre-Flight Checks
# -----------------------------------------------------------------------------
if [[ "${SKIP_GATE0}" -eq 0 ]]; then
    log_sec "Stage 1: Gate 0 Environment & LEF 0.005 um Grid Probe"
    bash "${SCRIPT_DIR}/phase5_gate0_check.sh"
fi

if [[ "${GATE0_ONLY}" -eq 1 ]]; then
    echo "[PHASE5-LINUX] --gate0-only complete."
    exit 0
fi

if [[ "${SKIP_GATE1}" -eq 0 ]]; then
    log_sec "Stage 2: Gate 1 Yosys Blackbox & Area Calibration Dry-Run"
    bash "${SCRIPT_DIR}/phase5_synth_check.sh"
fi

if [[ "${GATE1_ONLY}" -eq 1 ]]; then
    echo "[PHASE5-LINUX] --gate1-only complete."
    exit 0
fi

# -----------------------------------------------------------------------------
# 2. Pre-P&R Placeholder & Calibration Guard (Refuse Uncalibrated P&R!)
# -----------------------------------------------------------------------------
log_sec "Stage 3: Validating Calibrated OpenLane Config & Macro Placement"

CONFIG_TCL="${REPO_ROOT}/openlane/config.tcl"
MACRO_CFG="${REPO_ROOT}/openlane/floorplan/macro_placement.cfg"

if [[ ! -f "${CONFIG_TCL}" ]]; then
    echo "[ERROR] Refusing to launch P&R: ${CONFIG_TCL} does not exist." >&2
    echo "        Copy openlane/config.template.tcl -> openlane/config.tcl and calibrate" >&2
    echo "        Gate 0 macro paths + Gate 1 DIE_AREA / CORE_AREA / PL_TARGET_DENSITY." >&2
    exit 1
fi

if [[ ! -f "${MACRO_CFG}" ]]; then
    echo "[ERROR] Refusing to launch P&R: ${MACRO_CFG} does not exist." >&2
    echo "        Copy openlane/floorplan/macro_placement.template.cfg -> openlane/floorplan/macro_placement.cfg" >&2
    echo "        and fill in calibrated coordinates for u_imem_sram and u_dmem_sram.u_sram." >&2
    exit 1
fi

python3 - "${CONFIG_TCL}" "${MACRO_CFG}" <<'PY'
import os
import re
import sys
from pathlib import Path

cfg_path = Path(sys.argv[1])
macro_path = Path(sys.argv[2])

PLACEHOLDER_PAT = re.compile(r"__GATE[01]_PENDING_[A-Z0-9_]+__|<[A-Z0-9_]+>|\bPENDING\b|\bTBD\b|\bPLACEHOLDER\b")

errors = []

def check_non_comment_lines(path: Path):
    hits = []
    for lineno, raw in enumerate(path.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
        code = raw.split("#", 1)[0]
        if not code.strip():
            continue
        m = PLACEHOLDER_PAT.search(code)
        if m:
            hits.append((lineno, m.group(0), raw.strip()))
    return hits

cfg_text = cfg_path.read_text(encoding="utf-8", errors="replace")

# Check if placeholders exist in active code (note: env-override blocks in template
# contain placeholder strings in else branches; verify either literal is removed OR
# corresponding env override is exported).
env_fallbacks = {
    "__GATE0_PENDING_SRAM_MACRO_LEF__": "SRAM_MACRO_LEF",
    "__GATE0_PENDING_SRAM_MACRO_LIB__": "SRAM_MACRO_LIB",
    "__GATE0_PENDING_SRAM_MACRO_GDS__": "SRAM_MACRO_GDS",
    "__GATE1_PENDING_DIE_AREA__": "RV32I_DIE_AREA",
    "__GATE1_PENDING_CORE_AREA__": "RV32I_CORE_AREA",
    "__GATE1_PENDING_PL_TARGET_DENSITY__": "RV32I_PL_TARGET_DENSITY",
}

for lineno, tok, line in check_non_comment_lines(cfg_path):
    env_var = env_fallbacks.get(tok)
    if env_var and os.environ.get(env_var, "").strip():
        continue
    errors.append(f"{cfg_path.name}:L{lineno}: uncalibrated placeholder '{tok}' -> {line}")

for lineno, tok, line in check_non_comment_lines(macro_path):
    errors.append(f"{macro_path.name}:L{lineno}: uncalibrated placeholder '{tok}' -> {line}")

# Ensure behavioral sram_openram_1kb.v is NOT in VERILOG_FILES
for lineno, raw in enumerate(cfg_text.splitlines(), 1):
    code = raw.split("#", 1)[0]
    if "sram_openram_1kb.v" in code:
        errors.append(f"{cfg_path.name}:L{lineno}: behavioral sram_openram_1kb.v must NOT be in VERILOG_FILES")

# Ensure required macro instance names exist in macro_placement.cfg
macro_text = macro_path.read_text(encoding="utf-8", errors="replace")
for inst in ("u_imem_sram.u_macro", "u_dmem_sram.u_sram.u_macro"):
    if inst not in macro_text:
        errors.append(f"{macro_path.name}: missing required macro instance '{inst}'")

if errors:
    print("[ERROR] Refusing to launch OpenLane P&R due to uncalibrated/invalid configuration:", file=sys.stderr)
    for err in errors:
        print(f"  - {err}", file=sys.stderr)
    sys.exit(1)

print("[OK] Calibrated OpenLane config.tcl and macro_placement.cfg validated.")
PY

# -----------------------------------------------------------------------------
# 3. Stage Workspace & Execute OpenLane (NIELIT proot /apps/vlsi/bin/openlane)
# -----------------------------------------------------------------------------
OL_USER_DESIGNS="${HOME}/OpenLaneUser/designs"
if [[ -x "/apps/vlsi/bin/openlane" && -d "${HOME}/OpenLaneUser" ]]; then
    STAGE_DESIGN="${OL_USER_DESIGNS}/rv32i_soc_top"
else
    STAGE_DESIGN="/tmp/rv32i_p5_$(id -u)/pr_work/openlane"
fi
mkdir -p "${STAGE_DESIGN}/runs"
find "${STAGE_DESIGN}" -mindepth 1 -maxdepth 1 ! -name 'runs' -exec rm -rf {} +

for item in "${REPO_ROOT}/openlane/"*; do
    [[ "$(basename "${item}")" == "runs" ]] && continue
    cp -r "${item}" "${STAGE_DESIGN}/"
done
cp -r "${REPO_ROOT}/rtl" "${STAGE_DESIGN}/rtl"
rm -rf "${STAGE_DESIGN}/runs/${TAG}"

log_sec "Stage 4: Executing OpenLane RTL-to-GDSII (Tag: ${TAG})"
echo "  Staged Design Dir : ${STAGE_DESIGN}"

if [[ "${RUNTIME_MODE}" != "docker" ]] && command -v openlane >/dev/null 2>&1 && [[ -d "${HOME}/OpenLaneUser" ]]; then
    echo "  Runtime           : NIELIT OpenLane proot ($(command -v openlane))"
    openlane run rv32i_soc_top -tag "${TAG}" -overwrite
    RUNTIME_MODE="done"
elif [[ "${RUNTIME_MODE}" == "native" || "${RUNTIME_MODE}" == "auto" ]]; then
    if [[ -f "/openlane/flow.tcl" ]]; then
        (cd "/openlane" && ./flow.tcl -design "${STAGE_DESIGN}" -tag "${TAG}" -overwrite)
        RUNTIME_MODE="done"
    elif [[ -n "${OPENLANE_ROOT:-}" && -f "${OPENLANE_ROOT}/flow.tcl" ]]; then
        (cd "${OPENLANE_ROOT}" && ./flow.tcl -design "${STAGE_DESIGN}" -tag "${TAG}" -overwrite)
        RUNTIME_MODE="done"
    else
        for ol_cand in /apps/vlsi/tools/openlane1 /apps/vlsi/tools/openlane* /apps/vlsi/openlane*; do
            if [[ -f "${ol_cand}/flow.tcl" ]]; then
                (cd "${ol_cand}" && ./flow.tcl -design "${STAGE_DESIGN}" -tag "${TAG}" -overwrite)
                RUNTIME_MODE="done"
                break
            fi
        done
    fi
fi

if [[ "${RUNTIME_MODE}" != "done" ]]; then
    echo "[ERROR] No working NIELIT proot openlane or native flow.tcl found." >&2
    exit 1
fi

# Copy results back to repo openlane/runs/<TAG>
mkdir -p "${REPO_ROOT}/openlane/runs"
rm -rf "${REPO_ROOT}/openlane/runs/${TAG}"
cp -r "${STAGE_DESIGN}/runs/${TAG}" "${REPO_ROOT}/openlane/runs/${TAG}"

log_sec "Stage 5: Post-Run Multi-Corner STA Check (Optional if 'sta' + Netlist Present)"
STAGE_GL="${STAGE_DESIGN}/runs/${TAG}/results/final/verilog/gl/rv32i_soc_top.nl.v"
if [[ ! -f "${STAGE_GL}" ]]; then
    STAGE_GL="${STAGE_DESIGN}/runs/${TAG}/results/routing/rv32i_soc_top.nl.v"
fi
if [[ ! -f "${STAGE_GL}" ]]; then
    STAGE_GL="${STAGE_DESIGN}/runs/${TAG}/results/final/verilog/gl/rv32i_soc_top.v"
fi
STAGE_SPEF="${STAGE_DESIGN}/runs/${TAG}/results/final/spef/rv32i_soc_top.spef"
if [[ ! -f "${STAGE_SPEF}" ]]; then
    STAGE_SPEF="$(find "${STAGE_DESIGN}/runs/${TAG}/results" -name '*.nom.spef' 2>/dev/null | head -n 1 || true)"
fi
if [[ ! -f "${STAGE_SPEF}" ]]; then
    STAGE_SPEF="$(find "${STAGE_DESIGN}/runs/${TAG}/results" -name '*.spef' 2>/dev/null | head -n 1 || true)"
fi
STAGE_STA_TCL="${STAGE_DESIGN}/scripts/sta_multicorner.tcl"

if command -v sta >/dev/null 2>&1 && [[ -f "${STAGE_GL}" ]] && [[ -f "${STAGE_STA_TCL}" ]]; then
    if [[ -z "${PDK_ROOT:-}" && -d "${HOME}/.volare" ]]; then
        export PDK_ROOT="${HOME}/.volare"
    fi
    echo "  Running OpenSTA 3-corner check on ${STAGE_GL} (CLOCK_PERIOD=${RV32I_CLOCK_PERIOD:-46.0})"
    CLOCK_PERIOD="${RV32I_CLOCK_PERIOD:-46.0}" NETLIST_V="${STAGE_GL}" SPEF_FILE="${STAGE_SPEF}" \
        sta -exit "${STAGE_STA_TCL}"
else
    echo "  [INFO] Skipping standalone OpenSTA step ('sta' missing or netlist not found)."
fi

log_sec "PHASE 5 RUN COMPLETE: ${REPO_ROOT}/openlane/runs/${TAG}"
