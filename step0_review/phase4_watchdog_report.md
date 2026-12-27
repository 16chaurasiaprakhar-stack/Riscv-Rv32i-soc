# Phase 4 Independent Watchdog & Adversarial Review Report

**Reviewer:** `p4-reviewer` (independent watchdog)  
**Scope:** Independent verification of Phase 4 deliverables (`sw/*`, `tb/tb_lockstep.v`, `tb/cov_monitor.v`, `tb/tb_arch_test.v`, `tb/sim_main_cov.cpp`, `scripts/lockstep_compare.py`, `scripts/run_coverage.sh`, `scripts/run_phase4_linux.sh`, `arch_test/*`) and Choice B RTL/testbench updates (`rtl/rv32i_defs.vh`, `rtl/decoder.v`, `rtl/csr_file.v`, `rtl/pipe_id_ex.v`, `rtl/pipe_ex_mem.v`, `rtl/pipe_mem_wb.v`, `rtl/rv32i_core.v`, `tb/tb_traps.v`). Zero workspace RTL/TB/SW/script files were modified by `p4-reviewer`.

--- 

## Executive Verdict

- **Overall Status:** **PASS (Harness/Build/Static-RTL Verified on Windows; Live Oracle & Line Coverage Pending NIELIT Linux)**
- **Verification Scope Statement:** **0 defects found in harness/script/ELF/static-RTL checks; RTL architectural correctness & compliance claims pending live Spike `--log-commits` and RISCOF reference signature comparison on NIELIT Linux.**
- **What Is Proven on Windows:** All 11 C/ASM programs pass self-checks + `tohost == 1` under Icarus Verilog (`WAIT_STATES=0` and `WAIT_STATES=2`); all 76 `riscv-arch-test` cases across `I` (38), `hints` (22), and `privilege` (16) execute and halt cleanly at `tohost == 1` with valid 32-bit hex signatures; all 7 suites in `sim/run_sim.bat` pass with 0 errors.
- **What Remains Pending NIELIT Linux:** Live Spike `--log-commits` trace comparison (`01`–`09`, `11`), RISCOF reference signature comparison (`sail_cSim` / `spike_ref`), and Verilator RTL line coverage (`scripts/run_coverage.sh`), because `spike` and `verilator` are absent on this Windows host. (`10_clint_timer_irq` is excluded from Spike oracle comparison per Blueprint Section 12 **L7**.)

--- 

## 1. Compiler, `libgcc`, ELF Header & Relocation Audit (`sw/build/*.elf`)

Independently ran `riscv32-esp-elf-readelf -h -r -S`, `riscv32-esp-elf-objdump -d`, and `riscv32-esp-elf-nm -n` across all 11 compiled ELFs (plus `readelf -h -r` on `sw/build/crt0.o`):

- **ELF Header & Relocation Verification (`readelf -h -r -S`):**
  - All 11 ELFs: `Class: ELF32`, `Data: 2's complement, little endian`, `Machine: RISC-V`, `Flags: 0x0` (standard RV32I soft-float ABI; no RVC/E/float flags), static executable (`There are no relocations in this file`).
  - `sw/build/crt0.o`: `Flags: 0x0`, 56 relocations in `.rela.text.init` consisting strictly of standard `R_RISCV_PCREL_HI20`, `R_RISCV_PCREL_LO12_I`, `R_RISCV_RELAX`, `R_RISCV_BRANCH`, and `R_RISCV_JAL` (zero vendor/custom relocations).
- **Disassembly Mnemonic & Extension Audit (`objdump -d`):**
  - **0** 16-bit compressed (`C`) instructions, **0** `M`-extension (`mul`/`div`/`rem`) instructions, **0** unsupported CSRs, and **0** Espressif vendor (`esp.*` / `xqci*`) instructions across all 11 ELFs (`07_binsearch_lut.elf` emits standard `zext.b` = `andi a0, a1, 255`; `09_trap_suite.elf` contains 2 intentional `.word 0x00000000`/`0xffffffff` illegal-instruction test words at `0x274`/`0x278`; `05_matmul_4x4.elf` links pure-RV32I `__mulsi3` at `0x384`).
- `sw/Makefile` is cross-platform (`ifeq ($(OS),Windows_NT)`, pure LF, `CRLF=0`) and enforces `-march=rv32i_zicsr_zifencei -mabi=ilp32 -Wl,--no-relax` so `libgcc.a` pulls the RV32I multilib.

---

## 2. Startup, Linker & `0x8000_0000` Memory-Map Audit (`sw/crt0.S`, `sw/link.ld`, `rtl/rv32i_core.v`)

- **Parameterized Reset Vector (`rtl/rv32i_core.v`):** `module rv32i_core #(parameter [31:0] RESET_PC = 32'h0000_0000)` leaves `rv32i_soc_top.v` and Phases 1–3 (`sim/run_sim.bat`) untouched at `0x0000_0000`, while Phase 4 (`tb_lockstep.v`, `tb_arch_test.v`, `rv32i_cov_top`) instantiates `RESET_PC = 32'h8000_0000`.
- **Why `0x8000_0000`:** Relocating Phase 4 off `0x0000_0000` eliminates collisions with Spike's internal `0x0000..0x1FFF` DebugROM/BootROM, removes the prior oversize `-m0x0:0x40000` mismatch against `tb_lockstep.v`'s split 64 KB banks, and aligns `tb_arch_test.v` directly with `sail_cSim` (`0x8000_0000`) so position/address-sensitive checks cannot diverge.
- **Memory Map (`sw/link.ld`, `sw/elf2hex.py`):**
  - `IMEM` (`0x8000_0000`, 64 KB): `.text` (with `.text.init` `_start` placed at `0x8000_0000`, matching `RESET_PC`) + `.rodata` (read via Slave 0).
  - `DMEM` (`0x8001_0000`, 64 KB): `.data` (LMA == VMA) + `.bss` (`ALIGN(4)` start/end) + `.tohost` (`ALIGN(16)`, zero-initialized, `0x8001xxxx`) + `_stack_top = 0x8002_0000` (16-byte aligned).
  - `sw/01_alu_ops.c` and `sw/07_binsearch_lut.c` IMEM bounds checks updated to `[0x80000000U, 0x80010000U)`; `09_trap_suite.S` unmapped fault address `0x4000_0000`/`0x4000_0002` remains unmapped.
- **Startup & Trap Behavior (`sw/crt0.S`):**
  - Clears `x1, x4..x31` at boot for deterministic Spike lockstep comparison.
  - Installs weak `_trap_handler` in `mtvec`; `.data` copy loop skips when `_data_lma == _data_start`; `.bss` loop zeroes 4-byte-aligned words until `__bss_end`.
  - Exit status encodes `ret == 0 ? 1 : (ret << 1) | 1` to `tohost`; `_trap_handler` encodes `(mcause + 0x100) << 1 | 1` (never `1`, including timer IRQ `0x8000_0007` -> `0x0000_020f`).

---

## 3. Testbench & Script Code Audit

- **`tb/tb_lockstep.v` & `tb/cov_monitor.v`:**
  - `RETIRE` is logged before `TRAP` on `posedge clk` (`tb/tb_lockstep.v:573-585`), matching `rv32i_core.v:285-303,708` and Spike ordering (sync traps suppress `retire_valid_o` and log `TRAP` only; async timer IRQ retires WB inst first then logs `TRAP` with `mepc = wb_next_pc`).
  - `tohost` write detection merges byte strobes `s1_sel[3:0]` and triggers only on non-zero word writes to `{tohost_addr[31:2], 2'b00}`.
  - Benign NBA reporting note: `finish_report()` executes on the active `posedge clk` when `sw tohost` retires, so `.rtl.trace` includes `sw tohost` while `u_cov.retired_insts` / `cycle` print 1 below post-posedge values (trace lockstep unaffected).
- **`tb/tb_arch_test.v` & `arch_test/*`:**
  - `rv32i_core #(.RESET_PC(32'h8000_0000))` + 2 MB unified dual-port synchronous RAM (`RAM_WORDS = 524288`, `0x8000_0000..0x801F_FFFF`, `31:21 == 11'h400`), `dmem_err` outside RAM/CLINT, signature dump iterates `< {sig_end[31:2], 2'b00}` in `%08x\n` little-endian word format after `ram_ack`.
  - `arch_test/run_arch_tests.py` dynamically generates `arch_test/.runtime/work_config.ini`, auto-detects `riscof` and RISC-V GCC (`rv32i_rtl/riscof_rv32i_rtl.py`), and supports `--with-ref {auto,spike,sail,none}` (`spike_ref` passes `-m0x80000000:0x200000 --pc=0x80000000` matching `tb_arch_test.v` and `sail_cSim`).
- **`scripts/lockstep_compare.py`:**
  - Passes `-m0x80000000:0x10000,0x80010000:0x10000 --pc=0x80000000` to Spike (`--isa=rv32i_zicsr_zifencei --priv=m --log-commits`), matching `tb_lockstep.v` exactly. `parse_spike_log` handles `x 2` vs `x10` spacing, `x 0` normalization, `mem 0xADDR [0xDATA]`, `c<id>_<csr> 0xVAL`, `exception`/`interrupt` lines, `tval` lines, `-l` disasm noise, and trailing HTIF `j .Lhalt` (`0x0000006F`) spins. Under `--run-spike`, explicitly logs `[RESIDUAL RISK - L7]` for `10_clint_timer_irq`.
- **`scripts/run_coverage.sh` & `tb/sim_main_cov.cpp`:**
  - Pure LF (`CRLF=0`); exercises `rv32i_cov_top` (core + real `clint.v` + 1-cycle sync Wishbone) across all 11 benchmarks plus `sim_wb_cov.cpp` (`Vwb_intercon`, driving Slave 0/1/2 and unmapped `0x4000_0000` -> `m_wb_err_o == 1`).
  - `[COV TARGET CHECK]` asserts `>= 1` hits on procedural coverage points (`mem_fwd_data` `FWD_EX` consumer in `rv32i_core.v:507`, `wb_intercon` `sel_s0/s1/s2` in `wb_intercon.v:79,84,89`, timer IRQ commit + `wb_next_pc` capture in `rv32i_core.v:293,297`). Continuous `assign`/`wire` targets (`mem_fwd_data`, `m_wb_err_o`, `mem_*_access_fault`, `ex_next_pc`) log `[INFO]` under Verilator `--coverage-line` (which instruments procedural blocks only) and are functionally exercised via the downstream procedural paths and `sim_wb_cov.cpp` assertions.
- **`scripts/run_phase4_linux.sh` (Watchdog Warning):**
  - Not recommended directly due to 4 bugs vs the modular scripts: (1) line `254` looks up `riscof/Templates/setup/spike` which does not exist in `riscof 1.25.3`; (2) lines `226-231` omit `--priv=m` and still pass old `-m0x00000000:0x20000 --pc=0x0` instead of `0x8000_0000`; (3) lines `315-483` use a 0-cycle `dmem_ack_i`, old `0x0000_0000` addresses, and stub CLINT instead of `tb/sim_main_cov.cpp` + `rtl/clint.v`. Use the modular commands in `docs/nielit_phase4_runbook.md`.

---

## 4. Independent Re-Execution Results (Windows Baseline at `0x8000_0000`)

- **`sw/` (`mingw32-make clean all`):** **11/11** built cleanly at `0x8000_0000` (`tohost=0x8001xxxx`, `0` C/M/vendor leaks), including `10_clint_timer_irq.S` Case 6a/6b.
- **`sim/run_sim.bat` (`[1/7]`–`[7/7]`):** **7/7 PASS** (`tb_alu`, `tb_regfile`, `tb_datapath`, `tb_memory`, `tb_traps` 20/20, `tb_hazards` 7/7, `tb_fuzzer` 11,649 cycles / 5,738 retired / 244 traps / 0 errors) — confirms default `RESET_PC = 32'h0000_0000` preserves Phases 1–3 with zero regressions.
- **`scripts/lockstep_compare.py` (`WAIT_STATES=0`):** `[SELF-TEST PASS]`, **11/11 PASS** (`128,078` cycles, `77,199` retired, avg CPI `1.6591`, `5,889` branch flushes, `235` L1 simultaneous EX+MEM fwd, `1,725` load-use stalls, `7` timer IRQs `irq_wb=7` with `to_commit=[0..9]` / `to_isr_retire=[6..15]`, `1` L3 exception-beats-IRQ).
- **`arch_test/run_arch_tests.py`:** **76/76 executed & halted cleanly (`tohost=0x00000001`)** at `0x8000_0000` — `rv32i_m/I` (`38/38`), `rv32i_m/hints` (`22/22`), `rv32i_m/privilege` (`16/16`), `133,607` cycles, `15,748` signature words, `0` `bad0dad0` aborts (`ref_mode=none` on Windows).
