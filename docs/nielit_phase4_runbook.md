# Phase 4 NIELIT Linux Verification Runbook (`rv32i_core`)  
  
This runbook documents the exact commands to execute and complete Phase 4 verification (Icarus regression, RV32I+Zicsr C/ASM compilation, live Spike bit-exact lockstep, RISCOF `riscv-arch-test` reference signature diffing, and Verilator RTL line coverage) on the **NIELIT Ubuntu Linux** server.

All shell scripts and `sw/Makefile` were verified to use **pure LF (`CRLF=0`)** line endings and cross-platform path detection.

---

## 1. Prerequisites on NIELIT Linux 

Verify required tools on `PATH`:

- **HDL Simulators:** `iverilog`, `vvp`, `verilator`, `verilator_coverage`
- **RISC-V Bare-Metal GCC:** any toolchain with an `rv32i*/ilp32` soft-float multilib `libgcc.a` (auto-detected by `sw/Makefile` and `scripts/run_phase4_linux.sh` across `riscv32-unknown-elf-gcc`, `riscv64-unknown-elf-gcc`, `riscv-none-elf-gcc`, and `riscv32-esp-elf-gcc`, selecting `-march=rv32i_zicsr_zifencei` on GCC 12+ or `-march=rv32i` on GCC 10.x)
- **ISA Reference Simulators:** `spike` (and optionally `riscv_sim_RV32` for Sail)
- **Python / RISCOF:** `python3`, `riscof` (`1.25.3`), `riscv-config`, `riscv-isac`, `git`

If `riscof` is not installed yet:

```bash
python3 -m pip install --user PyYAML Cerberus ruamel.yaml GitPython==3.1.17 pytz pyelftools==0.26 colorlog pytest pytablewriter click Jinja2
python3 -m pip install --user --no-deps riscv-config riscv-isac riscof
```

---

## 2. Clone / Copy Workspace & `0x8000_0000` Phase 4 Memory Map 

```bash
git clone <repo-url> rv32i_core
cd rv32i_core
```

> **Note:** `arch_test/riscv-arch-test/` and `sw/build/` are gitignored and must be populated on the Linux machine (Steps B and D below).

### Why Phase 4 Runs at `0x8000_0000` (while Phases 1–3 Stay at `0x0000_0000`)

`rtl/rv32i_core.v` exposes `parameter [31:0] RESET_PC = 32'h0000_0000`, keeping `rv32i_soc_top.v` and Phases 1–3 (`sim/run_sim.bat` / `sim/run_sim.sh`) untouched at `0x0000_0000`. All Phase 4 harnesses instantiate `rv32i_core #(.RESET_PC(32'h8000_0000))`:

- **Avoids Spike BootROM/DebugROM collision:** Spike reserves `0x0000_0000..0x0000_1FFF` for internal BootROM/DebugROM; linking Phase 4 at `0x8000_0000` eliminates address collisions and matches standard RISC-V `sail_cSim` (`0x8000_0000`).
- **Exact bank matching (`sw/` & `tb_lockstep.v`):** `IMEM = 0x8000_0000..0x8000_FFFF` (64 KB) and `DMEM = 0x8001_0000..0x8001_FFFF` (64 KB) match Spike `-m0x80000000:0x10000,0x80010000:0x10000 --pc=0x80000000` (fixing the old oversize `-m0x0:0x40000` mismatch), while `0x4000_0000` remains unmapped for bus-fault tests.
- **Exact unified RAM (`arch_test/` & `tb_arch_test.v`):** `2 MB` unified RAM `0x8000_0000..0x801F_FFFF` matches Spike `-m0x80000000:0x200000 --pc=0x80000000` and `sail_cSim`'s `0x8000_0000` linker base.

---

## 3. Step-by-Step Phase 4 Execution on NIELIT Linux

### Step A — Run RTL Unit, Directed Hazard & Fuzzer Suite (`[1/7]`–`[7/7]`)

```bash
bash sim/run_sim.sh
```

Expected: all 7 suites (`tb_alu`, `tb_regfile`, `tb_datapath`, `tb_memory`, `tb_traps`, `tb_hazards`, `tb_fuzzer`) compile cleanly with `iverilog -Wall` and pass (`0` errors).

### Step B — Build All 11 RV32I + Zicsr Benchmarks (`sw/`) & Cross-Check Toolchain Codegen

```bash
cd sw
make clean all
# Optional if using a non-default toolchain prefix:
# make clean all RISCV_PREFIX=riscv64-unknown-elf-
cd ..
```

This compiles `01_alu_ops`..`11_dhrystone_mini` with `-march=rv32i_zicsr_zifencei -mabi=ilp32 -Wl,--no-relax` and runs `elf2hex.py --dis` to assert **0** 16-bit `C` instructions, **0** `M` (`mul`/`div`/`rem`) instructions, and only supported CSRs.

**Cross-Toolchain Codegen Check (if migrating `sw/build/*.dis` from Windows `riscv32-esp-elf-gcc` to NIELIT `riscv32-unknown-elf-gcc`):**

```bash
mkdir -p /tmp/esp_dis
cp sw/build/01_alu_ops.dis sw/build/02_fibonacci.dis /tmp/esp_dis/
(cd sw && make clean all RISCV_PREFIX=riscv32-unknown-elf-)
diff -u /tmp/esp_dis/01_alu_ops.dis sw/build/01_alu_ops.dis
diff -u /tmp/esp_dis/02_fibonacci.dis sw/build/02_fibonacci.dis
```

### Step C — Run Icarus Lockstep + Live Spike Bit-Exact Comparison

```bash
python3 scripts/lockstep_compare.py --run-spike
```

- Runs all 11 programs on `tb/tb_lockstep.v` (generating `sim/traces/<prog>.rtl.trace` + `cov_monitor` functional coverage + F5 timer-IRQ latency summary).
- Invokes `spike --isa=rv32i_zicsr_zifencei --priv=m -m0x80000000:0x10000,0x80010000:0x10000 --pc=0x80000000 --log-commits` on the **10 deterministic programs (`01`..`09`, `11`)**, saves `sim/traces/<prog>.spike.log`, and compares every retired `(pc, inst, reg_write, rd, wdata)` and synchronous `TRAP (irq, cause, epc)` bit-exactly.
- **Residual Risk L7 (`10_clint_timer_irq`):** Explicitly excluded from Spike oracle lockstep (and printed as `[RESIDUAL RISK - L7]`) because `rtl/clint.v` maps `mtime`/`mtimecmp` at `0xF000_0000` with cycle-accurate ticking, whereas Spike maps CLINT at `0x0200_0000` with an asynchronous RTC tick. Timer-IRQ `mcause=0x8000_0007`, `mepc` (including Case 6a taken-`beq` and Case 6b `jalr` resolved targets in `wb_next_pc`), F5 latency, and L3 exception-beats-IRQ priority are self-verified via `sw/10_clint_timer_irq.S`, `tb_traps`, `tb_hazards` (T3), and `tb_lockstep`.
- Optional wait-state stress check:
  ```bash
  python3 scripts/lockstep_compare.py --wait-states 2
  ```

### Step D — Clone `riscv-arch-test` & Run RISCOF with Reference Signatures  

```bash
bash arch_test/setup_nielit_linux.sh
python3 arch_test/run_arch_tests.py --with-ref auto
```

- `setup_nielit_linux.sh` clones `riscv-non-isa/riscv-arch-test` (`--depth 1 --branch old-framework-3.x`) into `arch_test/riscv-arch-test/` and checks `iverilog`, `vvp`, `riscof`, GCC, `riscv_sim_RV32`, and `spike`.
- `arch_test/run_arch_tests.py --with-ref auto` dynamically generates `arch_test/.runtime/work_config.ini`, selects `sail_cSim` (if `riscv_sim_RV32` + `riscv32-unknown-elf-gcc` + `make` are on `PATH`) or its built-in `spike_ref` plugin (if `spike` is on `PATH`), runs all **76 tests** (`rv32i_m/I`: 38, `rv32i_m/hints`: 22, `rv32i_m/privilege`: 16), and diffs every `DUT-rv32i_rtl.signature` word-for-word against the reference signature.
- To force a specific reference model: `--with-ref spike` or `--with-ref sail` (or `--with-ref none` for DUT-only).

**Methodology Note — `spike_ref` Linker/Env Sharing:**
- The RISCOF `spike_ref` plugin was switched from the standard `sail_cSim/env` (`link.ld`, `model_test.h`) to this project's own `arch_test/rv32i_rtl/env/{link.ld, model_test.h}` (with `-Wl,--no-relax` and aligned toolchain selection).
- **Why:** On NIELIT Ubuntu, the toolchain building `spike_ref` initially defaulted to GCC `15.2.0` (`/apps/vlsi/bin/riscv32-unknown-elf-gcc`) under `sail_cSim/env`, which emitted a stray 16-bit compressed `0x0001` (`c.nop`) padding word at `0x800002c8` inside `arch_test.h`'s `LA()` macro (`.option rvc; .align UNROLLSZ`). Because Spike runs with `--isa=rv32i_zicsr_zifencei` (no `C` extension), `ref.elf` trapped on `0x0001` before `mtvec` initialization and timed out.
- **Implication:** The DUT and the Spike reference share project-specific link/env infrastructure (`rv32i_rtl/env/{link.ld, model_test.h}`) rather than using `riscv-arch-test`'s fully independent default reference environment. The instruction execution comparison (signature diffing) itself remains valid; only the memory layout and linking infrastructure are shared rather than independent.

### Step E — Measure Verilator RTL Line Coverage & Run `[COV TARGET CHECK]`

```bash
bash scripts/run_coverage.sh
```

- Generates `sim/cov_build/rv32i_cov_top.v` (core + real `rtl/clint.v` + Wishbone decode) and `sim/cov_build/sim_wb_cov.cpp` (`Vwb_intercon`, exercising Slave 0/1/2 + unmapped `0x4000_0000` `m_wb_err_o == 1`), compiles with `verilator --cc --exe --build --coverage-line`, runs all 11 `sw/build/*.hex` programs + `Vwb_intercon`, merges `.dat` logs into `sim/cov_data/cov.info`, and writes line-annotated RTL into `sim/cov_annotated/`.
- Runs **`[COV TARGET CHECK]`** on `sim/cov_annotated/rv32i_core.v` and `sim/cov_annotated/wb_intercon.v`, verifying `>= 1` hits (and failing non-zero if `0` hits) on procedural coverage targets for:
  - `(a)` `mem_fwd_data` `WB_SRC_CSR` / `WB_SRC_PC4` and `FWD_EX` consumer (`rv32i_core.v:507`),
  - `(b)` `wb_intercon` Slave 0/1/2 decode branches (`wb_intercon.v:79,84,89`), `m_wb_err_o`, and `mem_load_access_fault` / `mem_store_access_fault`,
  - `(c)` `ex_next_pc` branch/jump/`jalr` paths, timer IRQ commit, and `wb_next_pc` capture (`commit_trap_pc = wb_next_pc`, `rv32i_core.v:293,297`).
  *(Note: continuous `assign`/`wire` lines print `[INFO]` because Verilator `--coverage-line` instruments procedural blocks only; their exercise is enforced via the downstream procedural lines and `sim_wb_cov.cpp` assertions.)*

---

## 4. Wrapper Script Note (`scripts/run_phase4_linux.sh`) 

`scripts/run_phase4_linux.sh` now wraps the modular pipeline (`make -C sw`, `scripts/lockstep_compare.py --run-spike`, `arch_test/run_arch_tests.py --with-ref auto`, and `scripts/run_coverage.sh` when `verilator_coverage` is available). You can run either `bash scripts/run_phase4_linux.sh` or Steps A–E individually above.

---

## 5. Option A vs Option B Note (`mscratch`, `mtval`, `ebreak`)

- **Option A (Implemented in Current RTL):** `rtl/decoder.v`, `rtl/csr_file.v`, `rtl/rv32i_core.v`, `rtl/rv32i_defs.vh`, and `arch_test/rv32i_rtl/rv32i_rtl_isa.yaml` (`ISA: RV32IZicsr`) implement `ebreak` (`mcause=3`), `misa` (`0x40000100`), `mscratch` (`0x340`), `mtval` (`0x343`, populated on illegal instruction, `ebreak`, misaligned/faulting addresses), and strict `funct7`/`funct3` decode checks. This allows `arch_test.h`'s `rvtest_mtrap_routine` and **all 76/76** `riscv-arch-test` suites (`I` + `hints` + `privilege`) to run cleanly.
- **Option B (Minimal-CSR Alternative for Phase 5 Area Reduction):** If Phase 5 synthesis ever needed to strip `mscratch`/`mtval`/`misa`/`ebreak` back to the original 6 CSRs (`mstatus`, `mie`, `mtvec`, `mepc`, `mcause`, `mip`), `ISA` would revert to `RV32I` and architectural tests would be scoped to the 41 non-mtrap tests (`38` `rv32i_m/I` + `2` `hints` + `misalign1-jalr-01.S`). With Option A already implemented and passing, keep Option A for full RV32I + Zicsr + M-mode privilege compliance.

---

## 6. Verified Windows Baseline (Pre-Linux Handoff)

All Windows-executable checks were re-run after final updates and passed with zero regressions:

- `sw/` (`mingw32-make clean all`): **11/11** ELFs/hex/dis built; `readelf -h -r -S` + `objdump -d` confirmed `Flags: 0x0`, **0** `C`/`M`/vendor extensions, and standard `R_RISCV_*` relocations only.
- `sim/run_sim.bat` (`[1/7]`–`[7/7]`): **7/7 PASS** (`tb_fuzzer`: `11,649` cycles, `5,738` retired, `244` traps, `0` errors).
- `scripts/lockstep_compare.py`: **11/11 PASS** (`128,078` cycles, `77,199` reported retired, avg CPI `1.6591`; `10_clint_timer_irq` includes Case 6a/6b branch+JALR IRQ `mepc` checks; `7` timer IRQs + `1` L3; parser `--self-test` PASS).
- `arch_test/run_arch_tests.py`: **76/76 halted cleanly (`tohost=0x00000001`)** — `38/38` `rv32i_m/I`, `22/22` `rv32i_m/hints`, `16/16` `rv32i_m/privilege` (`133,607` cycles, `15,748` valid hex signature words; `ref_mode=none` pending NIELIT Linux Spike/Sail).
 
