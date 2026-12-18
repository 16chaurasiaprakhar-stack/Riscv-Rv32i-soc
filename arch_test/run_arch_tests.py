#!/usr/bin/env python3
"""Run official riscv-arch-test (old-framework-3.x) via RISCOF on rv32i_rtl (iverilog + vvp).

Portable across Windows and Linux: dynamically generates work_config.ini from
the local repository path and auto-detects riscof, RISC-V GCC, and optional
reference models (Sail or Spike).

Usage:
    python arch_test/run_arch_tests.py [--with-ref {auto,spike,sail,none}] [--skip-riscof]
"""

from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ARCH_TEST_DIR = Path(__file__).resolve().parent
PLUGIN_DIR = ARCH_TEST_DIR / "rv32i_rtl"

HEX_WORD_RE = re.compile(r"^[0-9a-f]{8}$")
HALT_RE = re.compile(
    r"\[ARCH_TEST_HALT\]\s+tohost=0x([0-9a-f]+)\s+cycles=(\d+)\s+retired=(\d+)\s+sig_words=(\d+)"
)

SPIKE_REF_PLUGIN_PY = '''import logging
import os
import shutil
import subprocess
from pathlib import Path

import riscof.utils as utils
from riscof.pluginTemplate import pluginTemplate

logger = logging.getLogger()

CANDIDATE_PREFIXES = (
    "riscv32-unknown-elf-",
    "riscv64-unknown-elf-",
    "riscv-none-elf-",
    "riscv32-esp-elf-",
)


def _find_gcc() -> str:
    env_prefix = os.environ.get("RISCV_PREFIX", "").strip()
    prefixes = (env_prefix, *CANDIDATE_PREFIXES) if env_prefix else CANDIDATE_PREFIXES
    for prefix in prefixes:
        gcc = shutil.which(f"{prefix}gcc")
        objcopy = shutil.which(f"{prefix}objcopy")
        nm = shutil.which(f"{prefix}nm")
        if gcc and objcopy and nm:
            return gcc
    for prefix in prefixes:
        exe = shutil.which(f"{prefix}gcc")
        if exe:
            return exe
    raise FileNotFoundError(f"No RISC-V GCC found on PATH for prefixes {prefixes}")


class spike_ref(pluginTemplate):
    __model__ = "spike_ref"
    __version__ = "1.0.0"

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        config = kwargs.get("config")
        if config is None:
            logger.error("Config node for spike_ref missing.")
            raise SystemExit(1)
        self.pluginpath = str(Path(config["pluginpath"]).resolve())
        self.isa_spec = str(Path(config["ispec"]).resolve()) if "ispec" in config else ""
        self.platform_spec = str(Path(config["pspec"]).resolve()) if "pspec" in config else ""
        self.spike_exe = config.get("spike_bin", "").strip() or (shutil.which("spike") or "spike")

    def initialise(self, suite, work_dir, archtest_env):
        self.suite_dir = str(Path(suite))
        self.work_dir = str(Path(work_dir))
        self.archtest_env = str(Path(archtest_env))
        self.gcc = _find_gcc()
        probe = subprocess.run(
            [self.gcc, "-march=rv32i_zicsr", "-mabi=ilp32", "-E", "-x", "c", "-"],
            input="",
            capture_output=True,
            text=True,
        )
        self.supports_zicsr = probe.returncode == 0
        if not shutil.which(self.spike_exe) and not Path(self.spike_exe).is_file():
            raise FileNotFoundError(f"Spike binary not found: {self.spike_exe}")

    def build(self, isa_yaml, platform_yaml):
        ispec = utils.load_yaml(isa_yaml)["hart0"]
        self.xlen = "64" if 64 in ispec["supported_xlen"] else "32"
        self.isa = "rv" + self.xlen + ("i" if "I" in ispec["ISA"] else "")

    def runTests(self, testList, cgf_file=None):
        env_dir = Path(self.pluginpath) / "env"
        link_ld = env_dir / "link.ld"

        for testname, testentry in testList.items():
            test_path = Path(testentry["test_path"])
            work_dir = Path(testentry["work_dir"])
            work_dir.mkdir(parents=True, exist_ok=True)

            elf_path = work_dir / "ref.elf"
            sig_path = work_dir / f"{self.name[:-1]}.signature"

            march = testentry["isa"].lower()
            if not self.supports_zicsr:
                march = march.replace("_zicsr", "").replace("_zifencei", "")
            macros = [f"-D{m}" for m in testentry.get("macros", [])]
            macros.extend(["-DXLEN=32", "-DFLEN=0"])

            subprocess.run(
                [
                    self.gcc,
                    f"-march={march}",
                    "-mabi=ilp32",
                    "-static",
                    "-mcmodel=medany",
                    "-fvisibility=hidden",
                    "-nostdlib",
                    "-nostartfiles",
                    "-Wl,--no-relax",
                    "-T",
                    str(link_ld),
                    "-I",
                    str(env_dir),
                    "-I",
                    str(self.archtest_env),
                    *macros,
                    "-o",
                    str(elf_path),
                    str(test_path),
                ],
                check=True,
            )

            spike_isa = "rv32i_zicsr_zifencei"
            spike_cmd = [
                self.spike_exe,
                f"--isa={spike_isa}",
                "--priv=m",
                "-m0x80000000:0x200000",
                "--pc=0x80000000",
                f"+signature={sig_path}",
                "+signature-granularity=4",
                str(elf_path),
            ]
            try:
                res = subprocess.run(
                    spike_cmd, check=True, capture_output=True, text=True, timeout=30
                )
            except subprocess.TimeoutExpired as exc:
                diag_cmd = [
                    self.spike_exe,
                    "-l",
                    f"--isa={spike_isa}",
                    "--priv=m",
                    "-m0x80000000:0x200000",
                    "--pc=0x80000000",
                    str(elf_path),
                ]
                diag = ""
                try:
                    subprocess.run(diag_cmd, capture_output=True, text=True, timeout=1)
                except subprocess.TimeoutExpired as d_exc:
                    out = (d_exc.stdout or b"").decode("utf-8", errors="replace") if isinstance(d_exc.stdout, bytes) else (d_exc.stdout or "")
                    err = (d_exc.stderr or b"").decode("utf-8", errors="replace") if isinstance(d_exc.stderr, bytes) else (d_exc.stderr or "")
                    lines = (out + err).splitlines()
                    exc_idx = next((i for i, l in enumerate(lines) if "exception" in l or "trap" in l), -1)
                    if exc_idx >= 0:
                        lo = max(0, exc_idx - 5)
                        diag = "\\n".join(lines[lo : exc_idx + 15])
                    else:
                        diag = "\\n".join(lines[:15] + ["..."] + lines[-15:])
                logger.error("Spike timeout on %s (gcc=%s)\\n%s", testname, self.gcc, diag)
                raise exc
            (work_dir / "ref.log").write_text(res.stdout + res.stderr, encoding="utf-8")
'''


def find_riscof_cmd() -> list[str]:
    exe = shutil.which("riscof")
    if exe:
        return [exe]
    if sys.platform == "win32":
        candidates = [
            Path.home()
            / "AppData"
            / "Roaming"
            / "Python"
            / f"Python{sys.version_info.major}{sys.version_info.minor}"
            / "Scripts"
            / "riscof.exe",
            Path(sys.executable).resolve().parent / "Scripts" / "riscof.exe",
        ]
        for cand in candidates:
            if cand.is_file():
                return [str(cand)]
    return [
        sys.executable,
        "-c",
        "import sys; from riscof.cli import cli; sys.exit(cli())",
    ]


def discover_sail_plugin_dir() -> Path:
    import riscof  # noqa: PLC0415

    sail_dir = Path(riscof.__file__).resolve().parent / "Templates" / "setup" / "sail_cSim"
    if not sail_dir.is_dir():
        raise FileNotFoundError(f"RISCOF sail_cSim template not found at {sail_dir}")
    return sail_dir


def resolve_ref_mode(requested: str) -> str:
    has_sail = bool(
        shutil.which("riscv_sim_RV32")
        and shutil.which("riscv32-unknown-elf-gcc")
        and shutil.which("make")
    )
    has_spike = bool(shutil.which("spike"))

    if requested == "auto":
        if has_sail:
            return "sail"
        if has_spike:
            return "spike"
        return "none"
    if requested == "sail" and not has_sail:
        raise RuntimeError(
            "--with-ref sail requested, but riscv_sim_RV32 / riscv32-unknown-elf-gcc / make not found on PATH"
        )
    if requested == "spike" and not has_spike:
        raise RuntimeError("--with-ref spike requested, but spike not found on PATH")
    return requested


def prepare_spike_ref_plugin(work_dir: Path, plugin_dir: Path = PLUGIN_DIR) -> Path:
    spike_dir = work_dir / "spike_ref"
    env_out = spike_dir / "env"
    env_out.mkdir(parents=True, exist_ok=True)
    (spike_dir / "__init__.py").write_text("", encoding="utf-8")
    (spike_dir / "riscof_spike_ref.py").write_text(SPIKE_REF_PLUGIN_PY, encoding="utf-8")
    shutil.copy2(plugin_dir / "env" / "link.ld", env_out / "link.ld")
    shutil.copy2(plugin_dir / "env" / "model_test.h", env_out / "model_test.h")
    return spike_dir


def get_riscof_arch_dir() -> Path:
    """Return a space-free real arch_test dir on POSIX (riscof calls realpath and wraps YAML keys on spaces)."""
    if os.name == "nt" or " " not in str(ARCH_TEST_DIR):
        return ARCH_TEST_DIR
    uid = os.getuid() if hasattr(os, "getuid") else 0
    stage_root = Path(f"/tmp/rv32i_repo_{uid}")
    stage_arch = stage_root / "arch_test"
    if stage_root.exists() or stage_root.is_symlink():
        if stage_root.is_symlink():
            stage_root.unlink()
        else:
            shutil.rmtree(stage_root, ignore_errors=True)
    stage_arch.mkdir(parents=True, exist_ok=True)
    repo_root = ARCH_TEST_DIR.parent
    for name in ("rtl", "tb", "scripts"):
        (stage_root / name).symlink_to(repo_root / name)
    shutil.copytree(PLUGIN_DIR, stage_arch / "rv32i_rtl")
    suite_src = ARCH_TEST_DIR / "riscv-arch-test" / "riscv-test-suite"
    suite_dst = stage_arch / "riscv-arch-test" / "riscv-test-suite"
    suite_dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copytree(suite_src, suite_dst)
    return stage_arch


def write_work_config(
    ref_mode: str,
    runtime_dir: Path,
    plugin_dir: Path = PLUGIN_DIR,
) -> Path:
    runtime_dir.mkdir(parents=True, exist_ok=True)
    isa_yaml = plugin_dir / "rv32i_rtl_isa.yaml"
    platform_yaml = plugin_dir / "rv32i_rtl_platform.yaml"

    if ref_mode == "spike":
        ref_name = "spike_ref"
        ref_path = prepare_spike_ref_plugin(runtime_dir, plugin_dir)
    else:
        ref_name = "sail_cSim"
        ref_path = discover_sail_plugin_dir()

    cfg_text = (
        "[RISCOF]\n"
        f"ReferencePlugin={ref_name}\n"
        f"ReferencePluginPath={ref_path}\n"
        "DUTPlugin=rv32i_rtl\n"
        f"DUTPluginPath={plugin_dir}\n\n"
        "[rv32i_rtl]\n"
        f"pluginpath={plugin_dir}\n"
        f"ispec={isa_yaml}\n"
        f"pspec={platform_yaml}\n"
        "tool_prefix=auto\n"
        "max_cycles=500000\n"
        "target_run=1\n\n"
        f"[{ref_name}]\n"
        f"pluginpath={ref_path}\n"
        f"ispec={isa_yaml}\n"
        f"pspec={platform_yaml}\n"
        "jobs=1\n"
    )
    cfg_path = runtime_dir / "work_config.ini"
    cfg_path.write_text(cfg_text, encoding="utf-8")
    return cfg_path


def ensure_dtc_on_env(env: dict[str, str], runtime_dir: Path) -> dict[str, str]:
    """Provide scripts/pydtc.py as a `dtc` shim on PATH when system `dtc` is absent."""
    if shutil.which("dtc", path=env.get("PATH")):
        return env
    pydtc = ARCH_TEST_DIR.parent / "scripts" / "pydtc.py"
    if not pydtc.is_file():
        return env
    shim_dir = runtime_dir / ".dtc_shim"
    shim_dir.mkdir(parents=True, exist_ok=True)
    dtc_sh = shim_dir / "dtc"
    dtc_sh.write_text(
        f'#!/bin/sh\nexec "{sys.executable}" "{pydtc}" "$@"\n',
        encoding="utf-8",
        newline="\n",
    )
    dtc_sh.chmod(0o755)
    new_env = dict(env)
    new_env["PATH"] = f"{shim_dir}{os.pathsep}{env.get('PATH', '')}"
    return new_env


def run_riscof_suite(
    riscof_cmd: list[str],
    cfg_path: Path,
    suite_rel: Path,
    work_dir: Path,
    ref_mode: str,
    arch_dir: Path = ARCH_TEST_DIR,
) -> None:
    suite_dir = arch_dir / "riscv-arch-test" / "riscv-test-suite" / suite_rel
    env_dir = arch_dir / "riscv-arch-test" / "riscv-test-suite" / "env"
    cmd = [
        *riscof_cmd,
        "run",
        "--config",
        str(cfg_path),
        "--suite",
        str(suite_dir),
        "--env",
        str(env_dir),
        "--work-dir",
        str(work_dir),
        "--no-browser",
    ]
    if ref_mode == "none":
        cmd.append("--no-ref-run")
    env = ensure_dtc_on_env(dict(os.environ), cfg_path.parent) if ref_mode == "spike" else None
    subprocess.run(cmd, cwd=arch_dir, env=env, check=True)


def audit_work_dir(
    label: str,
    work_dir_name: str,
    ref_mode: str,
    arch_dir: Path = ARCH_TEST_DIR,
) -> tuple[int, int, int, int, int, list[str]]:
    src_dir = arch_dir / work_dir_name / "src"
    logs = sorted(src_dir.glob("*/dut/dut.log"))
    passed = 0
    ref_matched = 0
    tot_cycles = 0
    tot_retired = 0
    tot_sig_words = 0
    failures: list[str] = []

    ref_sig_name = (
        "Reference-spike_ref.signature"
        if ref_mode == "spike"
        else "Reference-sail_cSim.signature"
    )

    print(f"\n=== Suite: {label} ({len(logs)} tests) ===")
    for log_path in logs:
        test_dir = log_path.parents[1]
        test_name = test_dir.name
        sig_path = log_path.parent / "DUT-rv32i_rtl.signature"
        log_txt = log_path.read_text(encoding="utf-8", errors="replace")
        m = HALT_RE.search(log_txt)
        if not m:
            failures.append(f"{test_name}: missing [ARCH_TEST_HALT]")
            continue

        tohost_val = m.group(1)
        cycles = int(m.group(2))
        retired = int(m.group(3))
        reported_words = int(m.group(4))

        if tohost_val != "00000001":
            failures.append(f"{test_name}: unexpected tohost=0x{tohost_val}")
            continue
        if not sig_path.is_file():
            failures.append(f"{test_name}: missing signature file")
            continue

        sig_lines = [
            line.strip()
            for line in sig_path.read_text(encoding="ascii").splitlines()
            if line.strip()
        ]
        if not sig_lines or len(sig_lines) != reported_words:
            failures.append(
                f"{test_name}: signature word count mismatch (file={len(sig_lines)}, log={reported_words})"
            )
            continue
        if not all(HEX_WORD_RE.match(line) for line in sig_lines):
            failures.append(f"{test_name}: invalid hex formatting in signature")
            continue
        if "bad0dad0" in sig_lines:
            failures.append(f"{test_name}: trap handler abort marker 0xbad0dad0 found")
            continue

        ref_tag = ""
        if ref_mode != "none":
            ref_sig_path = test_dir / "ref" / ref_sig_name
            if not ref_sig_path.is_file():
                failures.append(f"{test_name}: missing reference signature {ref_sig_path}")
                continue
            ref_lines = [
                line.strip()
                for line in ref_sig_path.read_text(encoding="ascii").splitlines()
                if line.strip()
            ]
            if sig_lines != ref_lines:
                failures.append(
                    f"{test_name}: DUT vs {ref_mode} signature mismatch "
                    f"(dut_words={len(sig_lines)}, ref_words={len(ref_lines)})"
                )
                continue
            ref_matched += 1
            ref_tag = f" ref={ref_mode}:MATCH"

        passed += 1
        tot_cycles += cycles
        tot_retired += retired
        tot_sig_words += len(sig_lines)
        print(
            f"  [PASS] {test_name:20s} tohost=0x{tohost_val} "
            f"cycles={cycles:6d} retired={retired:6d} sig_words={len(sig_lines):4d}{ref_tag}"
        )

    print(
        f"Subtotal ({label}): {passed}/{len(logs)} halted cleanly | "
        f"cycles={tot_cycles} retired={tot_retired} sig_words={tot_sig_words}"
        + (f" | ref_matched={ref_matched}/{len(logs)}" if ref_mode != "none" else "")
    )
    return passed, len(logs), tot_cycles, tot_sig_words, ref_matched, failures


def main() -> int:
    parser = argparse.ArgumentParser(description="Run RISCOF architectural tests on rv32i_rtl")
    parser.add_argument(
        "--with-ref",
        choices=("auto", "spike", "sail", "none"),
        default="auto",
        help="Reference simulator mode (default: auto -> sail/spike if installed, else none)",
    )
    parser.add_argument(
        "--skip-riscof",
        action="store_true",
        help="Audit existing riscof_work* outputs only",
    )
    args = parser.parse_args()

    ref_mode = resolve_ref_mode(args.with_ref)

    suites = [
        ("rv32i_m/I", Path("rv32i_m") / "I", "riscof_work"),
        ("rv32i_m/hints", Path("rv32i_m") / "hints", "riscof_work_hints"),
        ("rv32i_m/privilege", Path("rv32i_m") / "privilege", "riscof_work_priv"),
    ]

    arch_dir = ARCH_TEST_DIR
    if not args.skip_riscof:
        riscof_cmd = find_riscof_cmd()
        arch_dir = get_riscof_arch_dir()
        cfg_path = write_work_config(
            ref_mode,
            arch_dir / ".runtime",
            arch_dir / "rv32i_rtl",
        )
        subprocess.run(
            [*riscof_cmd, "validateyaml", "--config", str(cfg_path)],
            cwd=arch_dir,
            check=True,
        )
        for _, suite_rel, work_dir_name in suites:
            work_dir = arch_dir / work_dir_name
            run_riscof_suite(
                riscof_cmd,
                cfg_path,
                suite_rel,
                work_dir,
                ref_mode,
                arch_dir=arch_dir,
            )
            if arch_dir != ARCH_TEST_DIR:
                dst_work = ARCH_TEST_DIR / work_dir_name
                if dst_work.exists():
                    shutil.rmtree(dst_work, ignore_errors=True)
                shutil.copytree(work_dir, dst_work)

    total_passed = 0
    total_tests = 0
    total_cycles = 0
    total_sig_words = 0
    total_ref_matched = 0
    all_failures: list[str] = []

    for label, _, work_dir_name in suites:
        p, t, c, s, r, f = audit_work_dir(label, work_dir_name, ref_mode, arch_dir=arch_dir)
        total_passed += p
        total_tests += t
        total_cycles += c
        total_sig_words += s
        total_ref_matched += r
        all_failures.extend(f)

    print("\n========================================================")
    print(
        f"ARCH TEST SUMMARY: {total_passed}/{total_tests} executed & halted cleanly | "
        f"{total_cycles} cycles | {total_sig_words} signature words | ref_mode={ref_mode}"
    )
    if ref_mode == "none":
        print(
            "CAVEAT: Reference signature comparison against Spike/Sail was skipped "
            "(neither spike nor riscv_sim_RV32 found on PATH)."
        )
    else:
        print(
            f"REFERENCE CHECK ({ref_mode}): {total_ref_matched}/{total_tests} "
            "DUT signatures matched reference bit-for-bit."
        )
    print("========================================================")

    if all_failures:
        for fail in all_failures:
            print(f"[ERROR] {fail}")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
