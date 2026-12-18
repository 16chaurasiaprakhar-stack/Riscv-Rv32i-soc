#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ARCH_REPO_DIR="${SCRIPT_DIR}/riscv-arch-test"

echo "=== RV32I Architectural Test Setup (NIELIT Linux) ==="

if [ ! -d "${ARCH_REPO_DIR}/.git" ]; then
    echo "[1/3] Cloning riscv-arch-test (branch: old-framework-3.x)..."
    git clone --depth 1 --branch old-framework-3.x \
        https://github.com/riscv-non-isa/riscv-arch-test.git "${ARCH_REPO_DIR}"
else
    echo "[1/3] Found existing ${ARCH_REPO_DIR} (branch: $(git -C "${ARCH_REPO_DIR}" rev-parse --abbrev-ref HEAD))"
fi

echo "[2/3] Checking Python & RISCOF..."
if ! command -v python3 >/dev/null 2>&1; then
    echo "ERROR: python3 not found." >&2
    exit 1
fi

if ! command -v riscof >/dev/null 2>&1 && ! python3 -c "import riscof" >/dev/null 2>&1; then
    echo "RISCOF not found. Install with:"
    echo "  python3 -m pip install PyYAML Cerberus ruamel.yaml GitPython==3.1.17 pytz pyelftools==0.26 colorlog pytest pytablewriter click Jinja2"
    echo "  python3 -m pip install --no-deps riscv-config riscv-isac riscof"
    exit 1
fi
python3 -c "import riscof, riscv_config; print('  riscof/riscv_config OK')"

echo "[3/3] Checking simulators & RISC-V GCC toolchain..."
for tool in iverilog vvp; do
    if command -v "${tool}" >/dev/null 2>&1; then
        echo "  [OK] ${tool}: $(command -v "${tool}")"
    else
        echo "  [MISSING] ${tool} (install iverilog)" >&2
        exit 1
    fi
done

found_gcc=""
for prefix in riscv32-unknown-elf- riscv64-unknown-elf- riscv-none-elf- riscv32-esp-elf-; do
    if command -v "${prefix}gcc" >/dev/null 2>&1; then
        found_gcc="${prefix}gcc"
        echo "  [OK] GCC: $(command -v "${found_gcc}")"
        break
    fi
done
if [ -z "${found_gcc}" ]; then
    echo "  [MISSING] No RISC-V GCC found on PATH" >&2
    exit 1
fi

if command -v riscv_sim_RV32 >/dev/null 2>&1; then
    echo "  [OK] Sail RV32: $(command -v riscv_sim_RV32)"
else
    echo "  [INFO] riscv_sim_RV32 not on PATH"
fi

if command -v spike >/dev/null 2>&1; then
    echo "  [OK] Spike: $(command -v spike)"
else
    echo "  [INFO] spike not on PATH"
fi

echo
echo "Setup complete. Run full architectural tests with:"
echo "  python3 arch_test/run_arch_tests.py --with-ref auto"
