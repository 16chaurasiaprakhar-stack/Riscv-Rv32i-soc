#!/usr/bin/env bash
# =============================================================================
# Phase 4 Linux Verification Runner for rv32i_core (NIELIT Ubuntu Server)
#
# Orchestrates the modular Phase 4 verification pipeline:
#   1. Toolchain discovery & version report
#   2. sw/ benchmark build (make clean all) + Icarus + Spike bit-exact lockstep
#   3. RISCOF architectural tests (spike/sail reference vs rv32i_rtl DUT)
#   4. Verilator RTL line coverage + [COV TARGET CHECK] (if verilator_coverage present)
#
# Usage:
#   bash scripts/run_phase4_linux.sh [--skip-lockstep] [--skip-arch] [--skip-cov]
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${REPO_ROOT}"

SKIP_LOCKSTEP=0
SKIP_ARCH=0
SKIP_COV=0

for arg in "$@"; do
    case "${arg}" in
        --skip-lockstep) SKIP_LOCKSTEP=1 ;;
        --skip-arch)     SKIP_ARCH=1 ;;
        --skip-cov)      SKIP_COV=1 ;;
        -h|--help)
            sed -n '2,13p' "$0"
            exit 0
            ;;
        *)
            echo "[ERROR] Unknown argument: ${arg}" >&2
            exit 2
            ;;
    esac
done

log_sec() {
    printf '\n========================================================================\n'
    printf '[PHASE4-LINUX] %s\n' "$1"
    printf '========================================================================\n'
}

detect_march_str() {
    local gcc_bin="$1"
    local m d
    for m in rv32i_zicsr_zifencei rv32i; do
        d="$("${gcc_bin}" -march="${m}" -mabi=ilp32 -print-multi-directory 2>/dev/null || true)"
        case "${d}" in
            rv32i/ilp32|rv32i_zicsr/ilp32|rv32i_zicsr_zifencei/ilp32)
                echo "${m}"
                return 0
                ;;
        esac
    done
    return 1
}

detect_riscv_prefix() {
    if [[ -n "${RISCV_PREFIX:-}" ]]; then
        if command -v "${RISCV_PREFIX}-gcc" >/dev/null 2>&1; then
            echo "${RISCV_PREFIX}"
            return 0
        fi
    fi
    local cand first=""
    for cand in riscv32-unknown-elf riscv64-unknown-elf riscv-none-elf riscv32-esp-elf; do
        if command -v "${cand}-gcc" >/dev/null 2>&1 && \
           command -v "${cand}-objcopy" >/dev/null 2>&1 && \
           command -v "${cand}-objdump" >/dev/null 2>&1 && \
           command -v "${cand}-nm" >/dev/null 2>&1; then
            [[ -z "${first}" ]] && first="${cand}"
            if detect_march_str "${cand}-gcc" >/dev/null; then
                echo "${cand}"
                return 0
            fi
        fi
    done
    if [[ -n "${first}" ]]; then
        echo "${first}"
        return 0
    fi
    return 1
}

# -----------------------------------------------------------------------------
# 1. Tool Discovery & Report
# -----------------------------------------------------------------------------
log_sec "1. Checking required Linux verification tools"

if ! command -v verilator_coverage >/dev/null 2>&1 && command -v verilator >/dev/null 2>&1; then
    VERI_REAL_DIR="$(dirname "$(readlink -f "$(command -v verilator)" 2>/dev/null || command -v verilator)")"
    for cand_dir in "${VERI_REAL_DIR}" /apps/vlsi/tools/*/bin /usr/local/bin /usr/bin; do
        if [[ -x "${cand_dir}/verilator_coverage" ]]; then
            export PATH="${cand_dir}:${PATH}"
            break
        fi
    done
fi

if ! command -v dtc >/dev/null 2>&1 && [[ -f "${REPO_ROOT}/scripts/pydtc.py" ]]; then
    DTC_SHIM_DIR="${REPO_ROOT}/sim/.dtc_shim"
    mkdir -p "${DTC_SHIM_DIR}"
    printf '#!/bin/sh\nexec python3 "%s/scripts/pydtc.py" "$@"\n' "${REPO_ROOT}" > "${DTC_SHIM_DIR}/dtc"
    chmod +x "${DTC_SHIM_DIR}/dtc"
    export PATH="${DTC_SHIM_DIR}:${PATH}"
fi

MISSING_TOOLS=0
report_tool() {
    local name="$1"
    local required="$2"
    if command -v "${name}" >/dev/null 2>&1; then
        local path ver
        path="$(command -v "${name}")"
        ver="$("${name}" --version 2>&1 | head -n 1 || true)"
        printf '  [OK]   %-24s %s (%s)\n' "${name}" "${path}" "${ver}"
    else
        if [[ "${required}" == "1" ]]; then
            printf '  [MISS] %-24s (REQUIRED)\n' "${name}" >&2
            MISSING_TOOLS=$((MISSING_TOOLS + 1))
        else
            printf '  [WARN] %-24s (optional / stage skipped if unavailable)\n' "${name}"
        fi
    fi
}

report_tool python3 1
report_tool iverilog 1
report_tool vvp 1
report_tool spike $((1 - SKIP_LOCKSTEP))
report_tool verilator 0
report_tool verilator_coverage 0
report_tool riscof $((1 - SKIP_ARCH))

RISCV_PREFIX_DETECTED=""
if RISCV_PREFIX_DETECTED="$(detect_riscv_prefix)"; then
    export RISCV_PREFIX="${RISCV_PREFIX_DETECTED}-"
    RISCV_GCC="${RISCV_PREFIX_DETECTED}-gcc"
    printf '  [OK]   %-24s %s (%s)\n' "RISC-V GCC" "$(command -v "${RISCV_GCC}")" "$("${RISCV_GCC}" --version | head -n 1)"
else
    printf '  [MISS] %-24s (tried riscv32-unknown-elf, riscv64-unknown-elf, riscv-none-elf, riscv32-esp-elf)\n' "RISC-V GCC" >&2
    MISSING_TOOLS=$((MISSING_TOOLS + 1))
fi

if [[ "${MISSING_TOOLS}" -ne 0 ]]; then
    echo "[ERROR] ${MISSING_TOOLS} required tool(s) missing on PATH. Aborting." >&2
    exit 1
fi

# -----------------------------------------------------------------------------
# 2. Build sw/ Benchmarks + Icarus Verilog + Spike Bit-Exact Lockstep
# -----------------------------------------------------------------------------
if [[ "${SKIP_LOCKSTEP}" -eq 0 ]]; then
    log_sec "2A. Building sw/ benchmarks (RISCV_PREFIX=${RISCV_PREFIX_DETECTED}-)"
    make -C "${REPO_ROOT}/sw" RISCV_PREFIX="${RISCV_PREFIX_DETECTED}-" clean all

    log_sec "2B. Running Icarus Verilog + Live Spike bit-exact lockstep"
    python3 "${REPO_ROOT}/scripts/lockstep_compare.py" --run-spike
fi

# -----------------------------------------------------------------------------
# 3. RISCOF Architectural Tests (Spike/Sail vs rv32i_rtl DUT)
# -----------------------------------------------------------------------------
if [[ "${SKIP_ARCH}" -eq 0 ]]; then
    log_sec "3. Running RISCOF riscv-arch-test (rv32i_m/I, hints, privilege)"
    if [[ ! -d "${REPO_ROOT}/arch_test/riscv-arch-test/riscv-test-suite" ]]; then
        bash "${REPO_ROOT}/arch_test/setup_nielit_linux.sh"
    fi
    python3 "${REPO_ROOT}/arch_test/run_arch_tests.py" --with-ref auto
fi

# -----------------------------------------------------------------------------
# 4. Verilator RTL Line Coverage & [COV TARGET CHECK]
# -----------------------------------------------------------------------------
if [[ "${SKIP_COV}" -eq 0 ]]; then
    log_sec "4. Measuring Verilator RTL line coverage & [COV TARGET CHECK]"
    if command -v verilator >/dev/null 2>&1 && command -v verilator_coverage >/dev/null 2>&1; then
        bash "${REPO_ROOT}/scripts/run_coverage.sh"
    else
        echo "[WARN] Stage 4 skipped: 'verilator_coverage' was not found on PATH or under /apps/vlsi/tools."
        echo "       Stages 2 and 3 completed. Re-run with verilator_coverage on PATH or execute: bash scripts/run_coverage.sh"
    fi
fi

log_sec "PHASE 4 LINUX RUN FINISHED"
