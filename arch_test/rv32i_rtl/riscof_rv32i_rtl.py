import logging
import os
import shutil
import subprocess
from pathlib import Path

import riscof.utils as utils
from riscof.pluginTemplate import pluginTemplate

logger = logging.getLogger()

DEFAULT_ESP_RV32_BIN = (
    r"C:\Users\prakh\AppData\Local\Arduino15\packages\esp32\tools\esp-rv32\2411\bin"
)

CANDIDATE_PREFIXES = (
    "riscv32-unknown-elf-",
    "riscv64-unknown-elf-",
    "riscv-none-elf-",
    "riscv32-esp-elf-",
)


def _find_tool(name: str, extra_dir: str = "") -> str | None:
    found = shutil.which(name)
    if found:
        return found
    candidate_dirs = [extra_dir]
    if os.name == "nt":
        candidate_dirs.append(DEFAULT_ESP_RV32_BIN)
    for candidate_dir in candidate_dirs:
        if candidate_dir and Path(candidate_dir).is_dir():
            for ext in ("", ".exe"):
                p = Path(candidate_dir) / f"{name}{ext}"
                if p.is_file():
                    return str(p)
    return None


def _require_tool(name: str, extra_dir: str = "") -> str:
    found = _find_tool(name, extra_dir)
    if found:
        return found
    raise FileNotFoundError(
        f"Required tool not found on PATH or configured toolchain_bin: {name}"
    )


def detect_toolchain(
    configured_prefix: str = "auto", extra_dir: str = ""
) -> tuple[str, str, str, str]:
    """Return (prefix, gcc_exe, objcopy_exe, nm_exe) across Linux & Windows."""
    if not configured_prefix or configured_prefix == "auto":
        env_prefix = os.environ.get("RISCV_PREFIX", "").strip()
        prefixes = (env_prefix, *CANDIDATE_PREFIXES) if env_prefix else CANDIDATE_PREFIXES
    else:
        prefixes = (configured_prefix,)
    for prefix in prefixes:
        gcc = _find_tool(f"{prefix}gcc", extra_dir)
        objcopy = _find_tool(f"{prefix}objcopy", extra_dir)
        nm = _find_tool(f"{prefix}nm", extra_dir)
        if gcc and objcopy and nm:
            return prefix, gcc, objcopy, nm
    raise FileNotFoundError(
        f"No RISC-V toolchain found for prefixes {prefixes} (PATH or toolchain_bin={extra_dir!r})"
    )


def bin_to_word_hex(bin_path: Path, hex_path: Path) -> int:
    data = bin_path.read_bytes()
    pad = (-len(data)) % 4
    if pad:
        data += b"\x00" * pad
    with hex_path.open("w", encoding="ascii") as f:
        for i in range(0, len(data), 4):
            word = int.from_bytes(data[i : i + 4], "little")
            f.write(f"{word:08x}\n")
    return len(data)


def parse_nm_symbols(nm_exe: str, elf_path: Path) -> dict[str, int]:
    res = subprocess.run(
        [nm_exe, "-n", str(elf_path)],
        check=True,
        capture_output=True,
        text=True,
    )
    syms: dict[str, int] = {}
    for line in res.stdout.splitlines():
        parts = line.strip().split()
        if len(parts) >= 3:
            try:
                syms[parts[2]] = int(parts[0], 16)
            except ValueError:
                pass
    return syms


class rv32i_rtl(pluginTemplate):
    __model__ = "rv32i_rtl"
    __version__ = "1.1.0"

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        config = kwargs.get("config")
        if config is None:
            logger.error("Missing [rv32i_rtl] section in config.ini")
            raise SystemExit(1)

        self.pluginpath = str(Path(config["pluginpath"]).resolve())
        self.isa_spec = str(Path(config["ispec"]).resolve())
        self.platform_spec = str(Path(config["pspec"]).resolve())
        self.repo_root = Path(self.pluginpath).resolve().parents[1]
        self.toolchain_bin = config.get("toolchain_bin", "").strip()
        self.tool_prefix = config.get("tool_prefix", "auto").strip()
        self.max_cycles = int(config.get("max_cycles", "500000"))

        if config.get("target_run", "1") == "0":
            self.target_run = False
        else:
            self.target_run = True

    def initialise(self, suite, work_dir, archtest_env):
        self.suite_dir = str(Path(suite))
        self.work_dir = str(Path(work_dir))
        self.archtest_env = str(Path(archtest_env))

        _, self.gcc, self.objcopy, self.nm = detect_toolchain(
            self.tool_prefix, self.toolchain_bin
        )
        probe = subprocess.run(
            [self.gcc, "-march=rv32i_zicsr", "-mabi=ilp32", "-E", "-x", "c", "-"],
            input="",
            capture_output=True,
            text=True,
        )
        self.supports_zicsr = probe.returncode == 0
        self.iverilog = _require_tool("iverilog")
        self.vvp = _require_tool("vvp")

    def build(self, isa_yaml, platform_yaml):
        ispec = utils.load_yaml(isa_yaml)["hart0"]
        self.xlen = "64" if 64 in ispec["supported_xlen"] else "32"
        self.isa = "rv" + self.xlen + ("i" if "I" in ispec["ISA"] else "")

        rtl_dir = self.repo_root / "rtl"
        tb_file = self.repo_root / "tb" / "tb_arch_test.v"
        self.vvp_file = Path(self.work_dir) / "tb_arch_test.vvp"

        rtl_sources = [
            "alu.v",
            "regfile.v",
            "imm_gen.v",
            "decoder.v",
            "branch_unit.v",
            "forwarding_unit.v",
            "hazard_unit.v",
            "csr_file.v",
            "clint.v",
            "pipe_if_id.v",
            "pipe_id_ex.v",
            "pipe_ex_mem.v",
            "pipe_mem_wb.v",
            "load_store_unit.v",
            "rv32i_core.v",
        ]
        cmd = [
            self.iverilog,
            "-Wall",
            "-I",
            str(rtl_dir),
            "-o",
            str(self.vvp_file),
            *[str(rtl_dir / s) for s in rtl_sources],
            str(tb_file),
        ]
        subprocess.run(cmd, check=True)

    def runTests(self, testList):
        env_dir = Path(self.pluginpath) / "env"
        link_ld = env_dir / "link.ld"

        for testname, testentry in testList.items():
            test_path = Path(testentry["test_path"])
            work_dir = Path(testentry["work_dir"])
            work_dir.mkdir(parents=True, exist_ok=True)

            elf_path = work_dir / "dut.elf"
            bin_path = work_dir / "dut.bin"
            hex_path = work_dir / "dut.hex"
            sig_path = work_dir / f"{self.name[:-1]}.signature"

            march = testentry["isa"].lower()
            if not self.supports_zicsr:
                march = march.replace("_zicsr", "").replace("_zifencei", "")
            macros = [f"-D{m}" for m in testentry.get("macros", [])]
            macros.extend(["-DXLEN=32", "-DFLEN=0"])

            compile_cmd = [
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
            ]
            subprocess.run(compile_cmd, check=True)

            if not self.target_run:
                continue

            subprocess.run(
                [self.objcopy, "-O", "binary", str(elf_path), str(bin_path)],
                check=True,
            )
            bin_size = bin_to_word_hex(bin_path, hex_path)
            if bin_size > 2048 * 1024:
                raise RuntimeError(
                    f"{testname}: binary size {bin_size} exceeds 2MB unified RAM"
                )

            syms = parse_nm_symbols(self.nm, elf_path)
            tohost_addr = syms["tohost"]
            sig_start = syms["begin_signature"]
            sig_end = syms["end_signature"]

            vvp_cmd = [
                self.vvp,
                str(self.vvp_file),
                f"+MEM_HEX={hex_path}",
                f"+TOHOST_ADDR={tohost_addr:08x}",
                f"+SIG_START={sig_start:08x}",
                f"+SIG_END={sig_end:08x}",
                f"+SIG_OUT={sig_path}",
                f"+MAX_CYCLES={self.max_cycles}",
            ]
            res = subprocess.run(vvp_cmd, check=True, capture_output=True, text=True)
            (work_dir / "dut.log").write_text(res.stdout + res.stderr, encoding="utf-8")
            if "[ARCH_TEST_HALT]" not in res.stdout:
                raise RuntimeError(
                    f"{testname}: simulation did not report [ARCH_TEST_HALT]:\n{res.stdout}\n{res.stderr}"
                )
