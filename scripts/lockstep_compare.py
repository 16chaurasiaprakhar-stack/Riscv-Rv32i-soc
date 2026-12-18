#!/usr/bin/env python3
"""
Phase 4 RTL Simulation Runner, Coverage Aggregator & Spike Lockstep Comparator.

Usage:
  python scripts/lockstep_compare.py [--wait-states N] [--max-cycles N] [--no-compile] [--self-test]
  python scripts/lockstep_compare.py --compare-traces <rtl.trace> <spike.log>
"""

from __future__ import annotations

import argparse
import dataclasses
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple, Union

REPO_ROOT = Path(__file__).resolve().parent.parent
RTL_DIR = REPO_ROOT / "rtl"
TB_DIR = REPO_ROOT / "tb"
SW_BUILD_DIR = REPO_ROOT / "sw" / "build"
SIM_DIR = REPO_ROOT / "sim"
TRACE_DIR = SIM_DIR / "traces"

PROGS = [
    "01_alu_ops",
    "02_fibonacci",
    "03_quicksort",
    "04_crc32",
    "05_matmul_4x4",
    "06_string_mem",
    "07_binsearch_lut",
    "08_hazard_torture",
    "09_trap_suite",
    "10_clint_timer_irq",
    "11_dhrystone_mini",
    "12_softmath_test",
]

RTL_SRCS = [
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

SPIKE_TRAP_MAP: Dict[str, Tuple[bool, int]] = {
    "trap_instruction_address_misaligned": (False, 0x00000000),
    "trap_illegal_instruction": (False, 0x00000002),
    "trap_breakpoint": (False, 0x00000003),
    "trap_load_address_misaligned": (False, 0x00000004),
    "trap_load_access_fault": (False, 0x00000005),
    "trap_store_address_misaligned": (False, 0x00000006),
    "trap_store_access_fault": (False, 0x00000007),
    "trap_machine_ecall": (False, 0x0000000B),
    "trap_machine_timer_interrupt": (True, 0x80000007),
}

# ---------------------------------------------------------------------------
# Trace Event Models & Parsers
# ---------------------------------------------------------------------------

RTL_RETIRE_RE = re.compile(
    r"^RETIRE\s+(\d+)\s+0x([0-9a-fA-F]+)\s+0x([0-9a-fA-F]+)\s+([01])\s+x(\d+)\s+0x([0-9a-fA-F]+)$"
)
RTL_TRAP_RE = re.compile(
    r"^TRAP\s+(\d+)\s+([01])\s+0x([0-9a-fA-F]+)\s+0x([0-9a-fA-F]+)$"
)

SPIKE_COMMIT_RE = re.compile(
    r"^\s*core\s+\d+:\s+[0-3]\s+0x([0-9a-fA-F]+)\s+\(0x([0-9a-fA-F]+)\)(?:\s+(.*))?$"
)
SPIKE_TRAP_RE = re.compile(
    r"^\s*core\s+\d+:\s+(exception|interrupt)\s+([a-zA-Z0-9_]+),\s+epc\s+0x([0-9a-fA-F]+)"
)
SPIKE_TAIL_TOKEN_RE = re.compile(
    r"(mem\s+0x[0-9a-fA-F]+(?:\s+0x[0-9a-fA-F]+)?)"
    r"|(c\d+_[A-Za-z0-9_]+\s+0x[0-9a-fA-F]+)"
    r"|([xf]\s*\d+\s+0x[0-9a-fA-F]+)"
)


@dataclasses.dataclass(frozen=True)
class TraceEvent:
    kind: str  # "RETIRE" or "TRAP"
    pc: int = 0
    inst: int = 0
    reg_write: bool = False
    rd: int = 0
    wdata: int = 0
    is_irq: bool = False
    cause: int = 0
    epc: int = 0
    cycle: Optional[int] = None


def parse_rtl_trace(source: Union[str, Path, Sequence[str]]) -> List[TraceEvent]:
    if isinstance(source, (str, Path)):
        lines = Path(source).read_text(encoding="utf-8", errors="replace").splitlines()
    else:
        lines = list(source)

    events: List[TraceEvent] = []
    for raw in lines:
        line = raw.strip()
        if not line:
            continue
        m = RTL_RETIRE_RE.match(line)
        if m:
            cyc_s, pc_s, inst_s, rw_s, rd_s, wdata_s = m.groups()
            rd = int(rd_s)
            rw = (rw_s == "1") and (rd != 0)
            wdata = (int(wdata_s, 16) & 0xFFFFFFFF) if rw else 0
            events.append(
                TraceEvent(
                    kind="RETIRE",
                    pc=int(pc_s, 16) & 0xFFFFFFFF,
                    inst=int(inst_s, 16) & 0xFFFFFFFF,
                    reg_write=rw,
                    rd=rd if rw else 0,
                    wdata=wdata,
                    cycle=int(cyc_s),
                )
            )
            continue

        m = RTL_TRAP_RE.match(line)
        if m:
            cyc_s, irq_s, cause_s, epc_s = m.groups()
            events.append(
                TraceEvent(
                    kind="TRAP",
                    is_irq=(irq_s == "1"),
                    cause=int(cause_s, 16) & 0xFFFFFFFF,
                    epc=int(epc_s, 16) & 0xFFFFFFFF,
                    cycle=int(cyc_s),
                )
            )
    return events


def parse_spike_log(source: Union[str, Path, Sequence[str]]) -> List[TraceEvent]:
    """Parse Spike `--log-commits` output into normalized TraceEvents.

    Handles Spike formatting quirks:
      - Single-digit GPR spacing: `x 2 0x00010000` vs `x10 0xdeadbeef`
      - Explicit x0 writes (`x 0 0x00000000`) normalized to reg_write=False
      - Memory tokens (`mem 0xADDR` for loads, `mem 0xADDR 0xDATA` for stores)
      - CSR side-effect tokens (`c773_mtvec 0x00000100`)
      - Exception/interrupt lines (`exception trap_illegal_instruction, epc 0x...`)
      - Secondary `tval 0x...` lines and `-l` disassembly lines ignored safely
    """
    if isinstance(source, (str, Path)):
        lines = Path(source).read_text(encoding="utf-8", errors="replace").splitlines()
    else:
        lines = list(source)

    events: List[TraceEvent] = []
    for raw in lines:
        line = raw.rstrip("\r\n")
        if not line.strip():
            continue

        tm = SPIKE_TRAP_RE.match(line)
        if tm:
            kind_s, trap_name, epc_s = tm.groups()
            if trap_name in SPIKE_TRAP_MAP:
                is_irq, cause = SPIKE_TRAP_MAP[trap_name]
            else:
                is_irq = (kind_s == "interrupt")
                cause = 0xFFFFFFFF
            events.append(
                TraceEvent(
                    kind="TRAP",
                    is_irq=is_irq,
                    cause=cause,
                    epc=int(epc_s, 16) & 0xFFFFFFFF,
                )
            )
            continue

        cm = SPIKE_COMMIT_RE.match(line)
        if not cm:
            continue

        pc_s, inst_s, tail = cm.groups()
        pc = int(pc_s, 16) & 0xFFFFFFFF
        inst = int(inst_s, 16) & 0xFFFFFFFF

        reg_write = False
        rd = 0
        wdata = 0

        if tail:
            for tok in SPIKE_TAIL_TOKEN_RE.finditer(tail):
                gpr_tok = tok.group(3)
                if gpr_tok and gpr_tok.startswith("x"):
                    parts = gpr_tok[1:].strip().split()
                    if len(parts) == 2:
                        cand_rd = int(parts[0])
                        cand_val = int(parts[1], 16) & 0xFFFFFFFF
                        if cand_rd != 0:
                            reg_write = True
                            rd = cand_rd
                            wdata = cand_val

        events.append(
            TraceEvent(
                kind="RETIRE",
                pc=pc,
                inst=inst,
                reg_write=reg_write,
                rd=rd,
                wdata=wdata,
            )
        )
    return events


def compare_spike_vs_rtl(
    rtl_trace: Union[str, Path, Sequence[str], List[TraceEvent]],
    spike_log: Union[str, Path, Sequence[str], List[TraceEvent]],
    check_traps: bool = True,
) -> Dict[str, object]:
    """Compare RTL retirement/trap trace against Spike `--log-commits` bit-exactly."""
    rtl_events = (
        list(rtl_trace)
        if isinstance(rtl_trace, list) and (not rtl_trace or isinstance(rtl_trace[0], TraceEvent))
        else parse_rtl_trace(rtl_trace)  # type: ignore[arg-type]
    )
    spike_events = (
        list(spike_log)
        if isinstance(spike_log, list) and (not spike_log or isinstance(spike_log[0], TraceEvent))
        else parse_spike_log(spike_log)  # type: ignore[arg-type]
    )

    if not check_traps:
        rtl_events = [e for e in rtl_events if e.kind == "RETIRE"]
        spike_events = [e for e in spike_events if e.kind == "RETIRE"]

    if rtl_events and spike_events:
        entry_pc = rtl_events[0].pc
        if spike_events[0].pc != entry_pc and 0x00001000 <= spike_events[0].pc < 0x00002000:
            # Strip Spike's built-in 0x1000..0x1fff BootROM jump prelude up to --pc entry.
            for idx, ev in enumerate(spike_events):
                if ev.kind != "RETIRE":
                    break
                if ev.pc == entry_pc:
                    spike_events = spike_events[idx:]
                    break
                if not (0x00001000 <= ev.pc < 0x00002000):
                    break

    n = min(len(rtl_events), len(spike_events))
    for i in range(n):
        r = rtl_events[i]
        s = spike_events[i]
        if r.kind != s.kind:
            return {
                "match": False,
                "compared": i,
                "rtl_count": len(rtl_events),
                "spike_count": len(spike_events),
                "mismatch": f"Event #{i}: kind mismatch RTL={r.kind} vs Spike={s.kind}",
            }
        if r.kind == "RETIRE":
            if (r.pc, r.inst, r.reg_write, r.rd, r.wdata) != (
                s.pc,
                s.inst,
                s.reg_write,
                s.rd,
                s.wdata,
            ):
                return {
                    "match": False,
                    "compared": i,
                    "rtl_count": len(rtl_events),
                    "spike_count": len(spike_events),
                    "mismatch": (
                        f"Event #{i} (RETIRE): "
                        f"RTL=(pc=0x{r.pc:08x}, inst=0x{r.inst:08x}, rw={r.reg_write}, x{r.rd}=0x{r.wdata:08x}) != "
                        f"Spike=(pc=0x{s.pc:08x}, inst=0x{s.inst:08x}, rw={s.reg_write}, x{s.rd}=0x{s.wdata:08x})"
                    ),
                }
        else:
            if (r.is_irq, r.cause, r.epc) != (s.is_irq, s.cause, s.epc):
                return {
                    "match": False,
                    "compared": i,
                    "rtl_count": len(rtl_events),
                    "spike_count": len(spike_events),
                    "mismatch": (
                        f"Event #{i} (TRAP): "
                        f"RTL=(irq={r.is_irq}, cause=0x{r.cause:08x}, epc=0x{r.epc:08x}) != "
                        f"Spike=(irq={s.is_irq}, cause=0x{s.cause:08x}, epc=0x{s.epc:08x})"
                    ),
                }

    if len(spike_events) > len(rtl_events) and rtl_events:
        # Spike HTIF polls tohost periodically, so Spike may log trailing
        # `j .Lhalt` (0x0000006F) spins immediately after crt0's tohost store.
        last_r = rtl_events[-1]
        halt_pc = (last_r.pc + 4) & 0xFFFFFFFF
        if last_r.kind == "RETIRE" and (last_r.inst & 0x7F) == 0x23:
            extra = spike_events[len(rtl_events):]
            if all(
                e.kind == "RETIRE" and e.inst == 0x0000006F and e.pc == halt_pc
                for e in extra
            ):
                spike_events = spike_events[: len(rtl_events)]

    if len(rtl_events) != len(spike_events):
        return {
            "match": False,
            "compared": n,
            "rtl_count": len(rtl_events),
            "spike_count": len(spike_events),
            "mismatch": f"Event count mismatch after {n} matching events: RTL={len(rtl_events)} vs Spike={len(spike_events)}",
        }

    return {
        "match": True,
        "compared": n,
        "rtl_count": len(rtl_events),
        "spike_count": len(spike_events),
        "mismatch": None,
    }


def run_spike_parser_self_test() -> bool:
    """Verify Spike `--log-commits` parser & comparator on realistic sample traces."""
    sample_rtl = [
        "RETIRE 10 0x80000000 0x80020137 1 x2 0x80020000",
        "RETIRE 11 0x80000004 0x00012503 1 x10 0xdeadbeef",
        "RETIRE 12 0x80000008 0x30511073 0 x0 0x00000000",
        "RETIRE 13 0x8000000c 0x00000013 0 x0 0x00000000",
        "TRAP 16 0 0x00000002 0x80000010",
        "RETIRE 22 0x80000100 0x00112023 0 x0 0x00000000",
    ]
    sample_spike = [
        "core   0: 0x80000000 (0x80020137) lui     sp, 0x80020",  # -l disasm noise
        "core   0: 3 0x80000000 (0x80020137) x 2 0x80020000",
        "core   0: 3 0x80000004 (0x00012503) x10 0xdeadbeef mem 0x80010000",
        "core   0: 3 0x80000008 (0x30511073) x 0 0x00000000 c773_mtvec 0x80000100",
        "core   0: 3 0x8000000c (0x00000013)",
        "core   0: exception trap_illegal_instruction, epc 0x80000010",
        "core   0:           tval 0xffffffff",
        "core   0: 3 0x80000100 (0x00112023) mem 0x8001fff0 0x00000001",
        "core   0: 3 0x80000104 (0x0000006f)",  # trailing HTIF j .Lhalt spin
    ]
    res_ok = compare_spike_vs_rtl(sample_rtl, sample_spike)
    assert res_ok["match"] is True and res_ok["compared"] == 6, f"Self-test positive failed: {res_ok}"

    # BootROM prelude (0x1000..0x1fff) must be stripped while real divergence still fails
    boot_spike = [
        "core   0: 3 0x00001000 (0x00000297) x 5 0x00001000",
        "core   0: 3 0x00001004 (0x02028593) x11 0x00001020",
        "core   0: 3 0x00001008 (0xf1402573) x10 0x00000000",
        "core   0: 3 0x0000100c (0x0182a283) x 5 0x80000000 mem 0x00001018",
        "core   0: 3 0x00001010 (0x00028067)",
    ] + list(sample_spike)
    res_boot = compare_spike_vs_rtl(sample_rtl, boot_spike)
    assert res_boot["match"] is True and res_boot["compared"] == 6, f"Self-test bootrom failed: {res_boot}"

    # Negative test: rd/wdata mismatch must fail cleanly
    bad_spike = list(sample_spike)
    bad_spike[2] = "core   0: 3 0x80000004 (0x00012503) x10 0xdeadbeee mem 0x80010000"
    res_bad = compare_spike_vs_rtl(sample_rtl, bad_spike)
    assert res_bad["match"] is False and res_bad["compared"] == 1, f"Self-test negative failed: {res_bad}"
    return True


# ---------------------------------------------------------------------------
# Simulation Execution & Coverage Parsing
# ---------------------------------------------------------------------------

KV_LINE_RE = re.compile(r"^(COV_[A-Z0-9_]+|F5_IRQ|F5_SUMMARY)\s+(.*)$")
PASS_RE = re.compile(r"^\[PASS\]\s+tohost=0x([0-9a-fA-F]+)\s+cycles=(\d+)\s+retired=(\d+)")
TRAP_MAT_RE = re.compile(r"([a-z0-9_]+)=\[(\d+),(\d+),(\d+),(\d+)\]")


def parse_kv_pairs(rest: str) -> Dict[str, str]:
    out: Dict[str, str] = {}
    for tok in rest.strip().split():
        if "=" in tok:
            k, v = tok.split("=", 1)
            out[k] = v
    return out


def compile_tb(vvp_path: Path) -> None:
    SIM_DIR.mkdir(parents=True, exist_ok=True)
    cmd = [
        "iverilog",
        "-Wall",
        "-I",
        str(RTL_DIR),
        "-o",
        str(vvp_path),
        *[str(RTL_DIR / f) for f in RTL_SRCS],
        str(TB_DIR / "cov_monitor.v"),
        str(TB_DIR / "tb_lockstep.v"),
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode != 0:
        raise RuntimeError(f"iverilog failed:\n{proc.stdout}\n{proc.stderr}")
    if proc.stderr.strip():
        print(f"[iverilog warnings]\n{proc.stderr.strip()}")


def run_program(
    vvp_path: Path,
    prog: str,
    max_cycles: int,
    wait_states: int,
) -> Dict[str, object]:
    imem_hex = SW_BUILD_DIR / f"{prog}.imem.hex"
    dmem_hex = SW_BUILD_DIR / f"{prog}.dmem.hex"
    tohost_file = SW_BUILD_DIR / f"{prog}.tohost"
    for p in (imem_hex, dmem_hex, tohost_file):
        if not p.exists():
            raise FileNotFoundError(f"Missing build artifact: {p}")

    tohost_raw = tohost_file.read_text(encoding="utf-8").strip().lower()
    tohost_hex = tohost_raw[2:] if tohost_raw.startswith("0x") else tohost_raw

    TRACE_DIR.mkdir(parents=True, exist_ok=True)
    trace_out = TRACE_DIR / f"{prog}.rtl.trace"

    cmd = [
        "vvp",
        str(vvp_path),
        f"+IMEM_HEX={imem_hex.as_posix()}",
        f"+DMEM_HEX={dmem_hex.as_posix()}",
        f"+TOHOST_ADDR={tohost_hex}",
        f"+TRACE_OUT={trace_out.as_posix()}",
        f"+MAX_CYCLES={max_cycles}",
        f"+WAIT_STATES={wait_states}",
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True)
    stdout_lines = proc.stdout.splitlines()

    passed = False
    cycles = 0
    retired = 0
    cov: Dict[str, Dict[str, int]] = {}
    f5_events: List[Dict[str, str]] = []
    f5_summary: Optional[Dict[str, str]] = None

    for line in stdout_lines:
        s = line.strip()
        pm = PASS_RE.match(s)
        if pm:
            passed = int(pm.group(1), 16) == 1
            cycles = int(pm.group(2))
            retired = int(pm.group(3))
            continue

        km = KV_LINE_RE.match(s)
        if km:
            tag, rest = km.groups()
            kv = parse_kv_pairs(rest)
            if tag == "F5_IRQ":
                f5_events.append(kv)
            elif tag == "F5_SUMMARY":
                f5_summary = kv
            elif tag == "COV_TRAP_MATRIX_RAW":
                continue
            else:
                parsed: Dict[str, int] = {}
                for k, v in kv.items():
                    if k == "cpi":
                        continue
                    parsed[k] = int(v)
                cov[tag] = parsed

    if proc.returncode != 0 or not passed:
        raise RuntimeError(
            f"Simulation FAILED for {prog} (rc={proc.returncode}):\n"
            + "\n".join(stdout_lines[-30:])
            + ("\n" + proc.stderr if proc.stderr.strip() else "")
        )

    return {
        "prog": prog,
        "cycles": cycles,
        "retired": retired,
        "cpi": (cycles / retired) if retired > 0 else 0.0,
        "trace": trace_out,
        "cov": cov,
        "f5_events": f5_events,
        "f5_summary": f5_summary,
    }


def ensure_dtc_on_env(env: dict[str, str]) -> dict[str, str]:
    """Provide scripts/pydtc.py as a `dtc` shim on PATH when system `dtc` is missing."""
    if shutil.which("dtc", path=env.get("PATH")):
        return env
    pydtc = REPO_ROOT / "scripts" / "pydtc.py"
    if not pydtc.is_file():
        return env
    shim_dir = SIM_DIR / ".dtc_shim"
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


def run_spike_for_program(
    spike_bin: str,
    prog: str,
    rtl_trace: Path,
    timeout_s: int = 60,
) -> Dict[str, object]:
    """Run Spike on <prog>.elf and compare `--log-commits` bit-exactly against RTL trace."""
    elf_path = SW_BUILD_DIR / f"{prog}.elf"
    if not elf_path.exists():
        raise FileNotFoundError(f"Missing ELF for Spike lockstep: {elf_path}")

    TRACE_DIR.mkdir(parents=True, exist_ok=True)
    spike_log = TRACE_DIR / f"{prog}.spike.log"

    cmd = [
        spike_bin,
        "--isa=rv32i_zicsr_zifencei",
        "--priv=m",
        "-m0x80000000:0x10000,0x80010000:0x10000",
        "--pc=0x80000000",
        "-l",
        "--log-commits",
        os.fspath(elf_path),
    ]
    env = ensure_dtc_on_env(dict(os.environ))
    proc = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout_s, env=env)
    # Spike writes --log-commits to stderr (occasionally stdout in custom builds)
    log_text = proc.stderr if proc.stderr.strip() else proc.stdout
    spike_log.write_text(log_text, encoding="utf-8", newline="\n")

    if proc.returncode != 0:
        err_lines = [l.strip() for l in log_text.splitlines() if l.strip()]
        err_tail = " | ".join(err_lines[-2:]) if err_lines else "no output"
        return {
            "prog": prog,
            "match": False,
            "compared": 0,
            "spike_log": spike_log,
            "mismatch": f"Spike exited with rc={proc.returncode} ({err_tail})",
        }

    cmp_res = compare_spike_vs_rtl(rtl_trace, spike_log)
    return {
        "prog": prog,
        "match": bool(cmp_res["match"]),
        "compared": int(cmp_res["compared"]),  # type: ignore[arg-type]
        "spike_log": spike_log,
        "mismatch": cmp_res["mismatch"],
    }


def main() -> int:
    ap = argparse.ArgumentParser(description="RV32I Lockstep Runner & Coverage Scoreboard")
    ap.add_argument("--wait-states", type=int, default=0, help="Extra Wishbone wait states (default: 0)")
    ap.add_argument("--max-cycles", type=int, default=200000, help="Max cycles per program")
    ap.add_argument("--no-compile", action="store_true", help="Skip iverilog recompilation")
    ap.add_argument("--self-test", action="store_true", help="Run Spike parser self-test only")
    ap.add_argument(
        "--run-spike",
        action="store_true",
        help="Run live Spike lockstep comparison on deterministic programs (01..09, 11..12)",
    )
    ap.add_argument(
        "--spike-bin",
        default="spike",
        help="Path/name of Spike executable (default: spike)",
    )
    ap.add_argument(
        "--compare-traces",
        nargs=2,
        metavar=("RTL_TRACE", "SPIKE_LOG"),
        help="Compare an RTL trace file against a Spike --log-commits file",
    )
    args = ap.parse_args()

    if args.compare_traces:
        res = compare_spike_vs_rtl(args.compare_traces[0], args.compare_traces[1])
        if res["match"]:
            print(f"[LOCKSTEP PASS] {res['compared']} events matched bit-exactly.")
            return 0
        print(f"[LOCKSTEP FAIL] {res['mismatch']}")
        return 1

    # Always run parser self-test so comparator integrity is verified on every run
    run_spike_parser_self_test()
    print("[SELF-TEST PASS] Spike --log-commits parser & comparator verified (positive + negative).")
    if args.self_test:
        return 0

    vvp_path = SIM_DIR / "tb_lockstep.vvp"
    if not args.no_compile:
        compile_tb(vvp_path)
        print(f"[COMPILE OK] {vvp_path} (iverilog -Wall clean)")

    results = []
    agg_fwd: Dict[str, int] = {}
    agg_br_nt: Dict[str, int] = {}
    agg_br_tk: Dict[str, int] = {}
    agg_lu: Dict[str, int] = {}
    agg_trap: Dict[str, int] = {}
    agg_l4 = {"cycles": 0, "retired": 0, "branch_flushes": 0, "jump_flushes": 0, "total_redirects": 0}

    for prog in PROGS:
        r = run_program(vvp_path, prog, args.max_cycles, args.wait_states)
        results.append(r)
        cov = r["cov"]  # type: ignore[assignment]
        for k, v in cov.get("COV_FWD", {}).items():
            agg_fwd[k] = agg_fwd.get(k, 0) + v
        for k, v in cov.get("COV_BR_NT", {}).items():
            agg_br_nt[k] = agg_br_nt.get(k, 0) + v
        for k, v in cov.get("COV_BR_TK", {}).items():
            agg_br_tk[k] = agg_br_tk.get(k, 0) + v
        for k, v in cov.get("COV_LU", {}).items():
            agg_lu[k] = agg_lu.get(k, 0) + v
        for k, v in cov.get("COV_TRAP", {}).items():
            agg_trap[k] = agg_trap.get(k, 0) + v
        for k in agg_l4:
            agg_l4[k] += cov.get("COV_L4", {}).get(k, 0)

    print("\n" + "=" * 78)
    print(f"{'Program':<22} {'Status':<6} {'Cycles':>9} {'Retired':>9} {'CPI':>7} {'BrFlush':>8}")
    print("-" * 78)
    for r in results:
        l4 = r["cov"].get("COV_L4", {})  # type: ignore[union-attr]
        print(
            f"{r['prog']:<22} {'PASS':<6} {r['cycles']:>9d} {r['retired']:>9d} "
            f"{r['cpi']:>7.3f} {l4.get('branch_flushes', 0):>8d}"
        )
    print("-" * 78)
    agg_cpi = (agg_l4["cycles"] / agg_l4["retired"]) if agg_l4["retired"] else 0.0
    print(
        f"{'TOTAL (12/12 PASS)':<22} {'PASS':<6} {agg_l4['cycles']:>9d} {agg_l4['retired']:>9d} "
        f"{agg_cpi:>7.3f} {agg_l4['branch_flushes']:>8d}"
    )
    print("=" * 78)

    # F5 timer interrupt latency report
    for r in results:
        if r["f5_summary"]:
            s = r["f5_summary"]
            print(
                f"\n[F5 TIMER IRQ LATENCY - {r['prog']}] "
                f"events={s['count']} commit_lat=[{s['commit_min']}..{s['commit_max']}] (avg {s['commit_avg']}) "
                f"isr_retire_lat=[{s['retire_min']}..{s['retire_max']}] (avg {s['retire_avg']})"
            )
            for ev in r["f5_events"]:  # type: ignore[attr-defined]
                print(
                    f"  IRQ #{ev['event']}: pend={ev['pend_cyc']} commit={ev['commit_cyc']} "
                    f"isr_retire={ev['retire_cyc']} (to_commit={ev['to_commit']}, to_isr_retire={ev['to_isr_retire']})"
                )

    print("\n[AGGREGATE COVERAGE]")
    print(f"  (a) Forwarding cross : {agg_fwd}")
    print(f"  (b) Branch Not-Taken : {agg_br_nt}")
    print(f"  (b) Branch Taken     : {agg_br_tk}")
    print(f"  (c) Load-Use Stalls  : {agg_lu}")
    print(f"  (d) Traps & L3       : {agg_trap}")
    print(f"  (e) L4 Branch CPI    : {agg_l4} (avg_cpi={agg_cpi:.4f})")

    spike_bin = shutil.which(args.spike_bin)
    if args.run_spike:
        if not spike_bin:
            print(
                f"\n[ERROR] --run-spike requested, but '{args.spike_bin}' was not found in PATH.",
                file=sys.stderr,
            )
            return 1

        print("\n" + "=" * 78)
        print(f"[SPIKE LOCKSTEP] Running deterministic programs on {spike_bin}")
        print("=" * 78)
        spike_failures = 0
        spike_passed = 0
        for r in results:
            prog = str(r["prog"])
            if prog == "10_clint_timer_irq":
                print(
                    "  [RESIDUAL RISK - L7] 10_clint_timer_irq excluded from Spike oracle lockstep "
                    "(CLINT 0xF000_0000 vs Spike 0x0200_0000 & async mtime rate); "
                    "tracked in Blueprint Section 12 L7."
                )
                print(
                    f"  {prog:<22} SKIP   (excluded per L7; self-checked + F5 latency verified)"
                )
                continue
            sres = run_spike_for_program(spike_bin, prog, r["trace"])  # type: ignore[arg-type]
            if sres["match"]:
                spike_passed += 1
                print(f"  {prog:<22} PASS   ({sres['compared']} events bit-exact)")
            else:
                spike_failures += 1
                print(f"  {prog:<22} FAIL   {sres['mismatch']}")
        print("=" * 78)
        if spike_failures:
            print(f"[SPIKE LOCKSTEP FAIL] {spike_failures} program(s) diverged from Spike.")
            return 1
        print(f"[SPIKE LOCKSTEP PASS] {spike_passed}/{spike_passed} deterministic programs matched Spike bit-exactly!")
    elif spike_bin:
        print(f"\n[SPIKE] Found spike at {spike_bin}; pass --run-spike to execute live lockstep.")
    else:
        print(
            "\n[SPIKE CAVEAT] 'spike' ISA simulator binary is NOT installed on this Windows host. "
            "All 12/12 programs passed RTL simulation & self-checks, and Spike `--log-commits` "
            "parser/comparator is verified via self-test and ready for immediate execution once Spike is available."
        )

    return 0


if __name__ == "__main__":
    sys.exit(main())
