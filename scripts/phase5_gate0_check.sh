#!/usr/bin/env bash
# =============================================================================
# Phase 5 Gate 0 Environment & Sky130 OpenRAM Macro Probe (NIELIT Ubuntu)
#
# Discovers and verifies:
#   1. Workspace path (warns if spaces exist, e.g. ~/Desktop/New Folder/...)
#   2. OpenLane installations (/apps/vlsi/tools/openlane*, Docker, proot, native)
#   3. EDA tools: yosys, openroad, sta, magic, netgen, python3
#   4. $PDK_ROOT and Sky130 standard cell collateral (sky130_fd_sc_hd)
#   5. Sky130 dual-port 1RW1R OpenRAM 1KB macro files (.lef/.lib/.gds/.v)
#   6. LEF 0.005 um (5 nm) manufacturing grid check on ALL RECT/PIN coordinates
#      (DRT-0416 off-grid pin guard)
#
# Usage:
#   bash scripts/phase5_gate0_check.sh [--lef /path/to/macro.lef]
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
EXTRA_LEF_ARG=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --lef)
            if [[ $# -lt 2 ]]; then
                echo "[ERROR] --lef requires a path argument" >&2
                exit 2
            fi
            EXTRA_LEF_ARG="$2"
            shift 2
            ;;
        -h|--help)
            sed -n '2,18p' "$0"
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
    printf '[PHASE5-GATE0] %s\n' "$1"
    printf '========================================================================\n'
}

# Augment PATH with common NIELIT VLSI tool bin directories (without overriding user PATH)
for vlsi_bin in /apps/vlsi/bin /apps/vlsi/tools/*/bin /usr/local/bin; do
    if [[ -d "${vlsi_bin}" ]] && [[ ":${PATH}:" != *":${vlsi_bin}:"* ]]; then
        export PATH="${PATH}:${vlsi_bin}"
    fi
done

log_sec "1. Host & Workspace Path Inspection"
printf '  User / UID   : %s (%s)\n' "$(id -un)" "$(id -u)"
printf '  Host / OS    : %s (%s)\n' "$(hostname)" "$(uname -srm)"
printf '  Repo Root    : %s\n' "${REPO_ROOT}"
if [[ "${REPO_ROOT}" == *" "* ]]; then
    printf '  [WARN] Repo path contains spaces — Phase 5 scripts will stage into /tmp/rv32i_p5_%s\n' "$(id -u)"
else
    printf '  [OK]   Repo path is space-free\n'
fi

log_sec "2. OpenLane Installation & Container Runtime Probe"
OPENLANE_CANDS=()
if [[ -n "${OPENLANE_ROOT:-}" && -d "${OPENLANE_ROOT}" ]]; then
    OPENLANE_CANDS+=("${OPENLANE_ROOT}")
fi
for pat in /openlane /apps/vlsi/tools/openlane* /apps/vlsi/openlane* /opt/openlane* "${HOME}/OpenLane"* "${HOME}/openlane"*; do
    if [[ -d "${pat}" ]]; then
        OPENLANE_CANDS+=("${pat}")
    fi
done

if [[ "${#OPENLANE_CANDS[@]}" -eq 0 ]]; then
    echo "  [WARN] No local OpenLane directory found under /apps/vlsi/tools/openlane*, /openlane, or \$HOME"
else
    for ol_dir in "${OPENLANE_CANDS[@]}"; do
        flow_str="no flow.tcl"
        if [[ -f "${ol_dir}/flow.tcl" ]]; then
            flow_str="flow.tcl present"
        fi
        ver_str="unknown version"
        if [[ -d "${ol_dir}/.git" ]] && command -v git >/dev/null 2>&1; then
            ver_str="$(git -C "${ol_dir}" describe --tags --always 2>/dev/null || echo 'git-repo')"
        elif [[ -f "${ol_dir}/dependencies/tool_metadata.yml" ]]; then
            ver_str="$(head -n 3 "${ol_dir}/dependencies/tool_metadata.yml" | tr '\n' ' ')"
        fi
        printf '  [FOUND] %-40s (%s | %s)\n' "${ol_dir}" "${flow_str}" "${ver_str}"
    done
fi

echo ""
echo "  OpenLane CLI / Wrapper Binaries:"
for ol_bin in openlane openlane1 openlane2; do
    if command -v "${ol_bin}" >/dev/null 2>&1; then
        printf '  [OK]   %-14s %s -> %s\n' "${ol_bin}" "$(command -v "${ol_bin}")" "$(readlink -f "$(command -v "${ol_bin}")" 2>/dev/null || true)"
    fi
done
for extra_bin in /apps/vlsi/bin/openlane* /apps/vlsi/tools/openlane*/openlane* /apps/vlsi/tools/openlane1/flow.tcl; do
    if [[ -e "${extra_bin}" ]]; then
        printf '  [BIN]  %s\n' "${extra_bin}"
    fi
done

echo ""
echo "  Container / Sandbox Runtimes:"
for rt in docker proot singularity apptainer; do
    if command -v "${rt}" >/dev/null 2>&1; then
        rt_ver="$("${rt}" --version 2>&1 | head -n 1 || true)"
        printf '  [OK]   %-14s %s (%s)\n' "${rt}" "$(command -v "${rt}")" "${rt_ver}"
        if [[ "${rt}" == "docker" ]]; then
            if docker info >/dev/null 2>&1; then
                echo "         docker daemon reachable; OpenLane images:"
                docker images --format '           - {{.Repository}}:{{.Tag}} ({{.Size}})' 2>/dev/null | grep -i openlane || echo "           (no local openlane image listed)"
            else
                echo "         [WARN] docker binary present, but daemon unreachable (permissions or stopped daemon)"
            fi
        fi
    else
        printf '  [MISS] %-14s not found\n' "${rt}"
    fi
done

log_sec "3. Native EDA Tool Probe (yosys, openroad, sta, magic, netgen, python3)"
probe_tool() {
    local tool="$1"
    shift
    if command -v "${tool}" >/dev/null 2>&1; then
        local path ver
        path="$(command -v "${tool}")"
        ver="$("${tool}" "$@" 2>&1 | head -n 1 || true)"
        printf '  [OK]   %-12s %s (%s)\n' "${tool}" "${path}" "${ver}"
    else
        printf '  [MISS] %-12s not on PATH\n' "${tool}"
    fi
}

probe_tool python3 --version
probe_tool yosys -V
probe_tool openroad -version
probe_tool sta -version
probe_tool magic --version -dnull -noconsole
if command -v netgen >/dev/null 2>&1; then
    netgen_ver="$(printf 'quit\n' | netgen -batch 2>&1 | head -n 2 | tr '\n' ' ' || true)"
    printf '  [OK]   %-12s %s (%s)\n' "netgen" "$(command -v netgen)" "${netgen_ver}"
else
    printf '  [MISS] %-12s not on PATH\n' "netgen"
fi

log_sec "4. PDK_ROOT & Sky130 Standard Cell Discovery"
PDK_CANDS=()
if [[ -n "${PDK_ROOT:-}" ]]; then
    PDK_CANDS+=("${PDK_ROOT}")
fi
for p in /apps/vlsi/pdk /apps/vlsi/share/pdk /apps/vlsi/pdks /usr/share/pdk /opt/pdk "${HOME}/.volare" "${HOME}/pdks"; do
    if [[ -d "${p}" ]] && [[ "${p}" != "${PDK_ROOT:-}" ]]; then
        PDK_CANDS+=("${p}")
    fi
done

DETECTED_PDK_ROOT=""
if [[ "${#PDK_CANDS[@]}" -eq 0 ]]; then
    echo "  [WARN] No PDK directory found. Export PDK_ROOT before Gate 1 / OpenLane."
else
    for pdir in "${PDK_CANDS[@]}"; do
        for variant in sky130A sky130B; do
            if [[ -d "${pdir}/${variant}" ]]; then
                printf '  [FOUND] %s/%s\n' "${pdir}" "${variant}"
                if [[ -z "${DETECTED_PDK_ROOT}" ]]; then
                    DETECTED_PDK_ROOT="${pdir}"
                fi
                for corner in ss_100C_1v60 ff_n40C_1v95 tt_025C_1v80; do
                    for sub in lib timing; do
                        lib_f="${pdir}/${variant}/libs.ref/sky130_fd_sc_hd/${sub}/sky130_fd_sc_hd__${corner}.lib"
                        if [[ -f "${lib_f}" ]]; then
                            printf '          [LIB] %s\n' "${lib_f}"
                        fi
                    done
                done
            fi
        done
    done
fi

log_sec "5. Sky130 Dual-Port 1RW1R OpenRAM 1KB Macro Discovery"
SEARCH_ROOTS=()
for sr in "${PDK_CANDS[@]}" /apps/vlsi "${HOME}/openlane-workspace" "${HOME}/OpenLaneUser"; do
    if [[ -d "${sr}" ]]; then
        SEARCH_ROOTS+=("${sr}")
    fi
done
mapfile -t SEARCH_ROOTS < <(printf '%s\n' "${SEARCH_ROOTS[@]}" | awk '!seen[$0]++')

if [[ -d "/apps/vlsi/tools/openlane/OpenLane/designs/test_sram_macro" ]]; then
    echo "  test_sram_macro config.json + .bb.v:"
    cat /apps/vlsi/tools/openlane/OpenLane/designs/test_sram_macro/config.json | sed 's/^/    /' || true
    echo "  --- .bb.v ---"
    cat /apps/vlsi/tools/openlane/OpenLane/designs/test_sram_macro/sky130_sram_1kbyte_1rw1r_32x256_8.bb.v | sed 's/^/    /' || true
fi

echo "  libs.ref directories across PDKs:"
for pdir in "${PDK_CANDS[@]}"; do
    for variant in sky130A sky130B; do
        if [[ -d "${pdir}/${variant}/libs.ref" ]]; then
            printf '    %s/%s/libs.ref: %s\n' "${pdir}" "${variant}" "$(ls "${pdir}/${variant}/libs.ref" | tr '\n' ' ')"
        fi
    done
done

echo "  Searching for 1kbyte / 32x256 SRAM collateral across /, /apps/vlsi, /home:"
find /apps/vlsi "${HOME}" /opt -maxdepth 8 -iname '*32x256*' \( -iname '*.lef' -o -iname '*.lib' -o -iname '*.gds' -o -iname '*.v' \) 2>/dev/null | sort -u | head -n 40 | sed 's/^/    /' || true

FOUND_LEFS=()
if [[ -n "${EXTRA_LEF_ARG}" ]]; then
    if [[ -f "${EXTRA_LEF_ARG}" ]]; then
        FOUND_LEFS+=("${EXTRA_LEF_ARG}")
    else
        echo "[ERROR] Specified --lef file not found: ${EXTRA_LEF_ARG}" >&2
        exit 2
    fi
elif [[ -n "${SRAM_MACRO_LEF:-}" && -f "${SRAM_MACRO_LEF}" ]]; then
    FOUND_LEFS+=("${SRAM_MACRO_LEF}")
fi

if [[ "${#SEARCH_ROOTS[@]}" -gt 0 ]]; then
    echo "  Scanning ${SEARCH_ROOTS[*]} for *sram*1k* / *1rw1r* collateral (.lef/.lib/.gds/.v)..."
    while IFS= read -r match_file; do
        [[ -z "${match_file}" ]] && continue
        printf '    %s\n' "${match_file}"
        if [[ "${match_file}" == *.lef ]]; then
            FOUND_LEFS+=("${match_file}")
        fi
    done < <(find "${SEARCH_ROOTS[@]}" -maxdepth 7 \( -iname '*sram*1k*' -o -iname '*1rw1r*' -o -iname '*sky130_sram*' \) \
        \( -iname '*.lef' -o -iname '*.lib' -o -iname '*.gds' -o -iname '*.v' \) 2>/dev/null | sort -u)
else
    echo "  [WARN] No PDK/VLSI search roots exist on this host."
fi

log_sec "6. LEF 0.005 um (5 nm) Manufacturing Grid Check (DRT-0416 Guard)"
if ! command -v python3 >/dev/null 2>&1; then
    echo "  [ERROR] python3 is required for LEF grid checking." >&2
    exit 1
fi

if [[ "${#FOUND_LEFS[@]}" -eq 0 ]]; then
    echo "  [INFO] No SRAM macro .lef files discovered on this host."
    echo "         Re-run on NIELIT Ubuntu with PDK_ROOT set or pass: --lef /path/to/macro.lef"
    exit 0
fi

# Deduplicate FOUND_LEFS
mapfile -t UNIQUE_LEFS < <(printf '%s\n' "${FOUND_LEFS[@]}" | awk '!seen[$0]++')

python3 - "${UNIQUE_LEFS[@]}" <<'PY'
import re
import sys
from pathlib import Path

GRID = 0.005
TOL = 1e-6

def on_grid(val: float) -> bool:
    snapped = round(val / GRID) * GRID
    return abs(val - snapped) <= TOL

overall_ok = True

for lef_arg in sys.argv[1:]:
    p = Path(lef_arg)
    if not p.is_file():
        print(f"  [WARN] Skipping missing LEF: {p}")
        continue

    macro_name = None
    size_str = "unknown"
    pins = []
    cur_pin = None
    in_obs = False
    total_coords = 0
    offgrid = []

    for lineno, raw in enumerate(p.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        m_macro = re.match(r"^MACRO\s+(\S+)", line)
        if m_macro:
            macro_name = m_macro.group(1)
            continue
        m_size = re.match(r"^SIZE\s+([0-9.+-]+)\s+BY\s+([0-9.+-]+)", line)
        if m_size:
            w, h = float(m_size.group(1)), float(m_size.group(2))
            size_str = f"{w:.3f} x {h:.3f} um"
            for coord in (w, h):
                total_coords += 1
                if not on_grid(coord):
                    offgrid.append((lineno, "SIZE", coord))
            continue
        m_pin = re.match(r"^PIN\s+(\S+)", line)
        if m_pin:
            cur_pin = m_pin.group(1)
            pins.append(cur_pin)
            in_obs = False
            continue
        if line == "OBS":
            in_obs = True
            cur_pin = None
            continue
        if cur_pin and line == f"END {cur_pin}":
            cur_pin = None
            continue
        if in_obs and line == "END":
            in_obs = False
            continue

        if line.startswith("RECT ") or line.startswith("POLYGON "):
            nums = re.findall(r"[-+]?\d*\.?\d+(?:[eE][-+]?\d+)?", line)
            ctx = f"PIN {cur_pin}" if cur_pin else ("OBS" if in_obs else "MACRO")
            for n_s in nums:
                val = float(n_s)
                total_coords += 1
                if not on_grid(val):
                    offgrid.append((lineno, ctx, val))

    pwr_pins = [x for x in pins if x.lower() in ("vccd1", "vssd1", "vpwr", "vgnd", "vdd", "gnd")]
    print(f"\n  LEF File : {p}")
    print(f"    MACRO  : {macro_name or '(none)'} | SIZE: {size_str}")
    print(f"    PINS   : {len(pins)} total | power/ground candidates: {pwr_pins or 'none'}")
    if offgrid:
        overall_ok = False
        print(f"    [FAIL] DRT-0416 RISK: {len(offgrid)} / {total_coords} coordinates NOT on 0.005 um grid!")
        for ln, ctx, val in offgrid[:10]:
            snapped = round(val / GRID) * GRID
            print(f"           L{ln} ({ctx}): {val} -> nearest 5nm grid: {snapped:.3f}")
    else:
        print(f"    [PASS] All {total_coords} checked SIZE/RECT/POLYGON coordinates align to 0.005 um grid.")

if not overall_ok:
    print("\n[GATE0 FAIL] Off-grid LEF coordinates found (DRT-0416 risk). Snap LEF to 0.005 um before P&R.", file=sys.stderr)
    sys.exit(1)
PY

log_sec "Gate 0 Discovery Complete"
echo "  Next: Run 'bash scripts/phase5_synth_check.sh' (Gate 1 Yosys synthesis dry-run)."
