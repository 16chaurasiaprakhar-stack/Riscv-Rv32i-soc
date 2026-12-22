# `rv32i_core` Master Study Guide — Phases 1 to Pre-Phase 5

> **Purpose:** Complete study reference covering what this project is, how each phase was designed and verified, what bugs and environment issues were solved, where the project stands today, and what remains for Phase 5 (RTL-to-GDSII) and Phase 6 (packaging). 

---

## 1. Big Picture: What We Are Building

We are building and physically signing off a **5-stage in-order RISC-V `RV32IZicsr` processor SoC (`rv32i_soc_top`)** targeting **SkyWater 130nm (`sky130`)** CMOS via OpenLane/OpenROAD:

* **CPU Core (`rv32i_core`):** 5-stage pipeline (`IF → ID → EX → MEM → WB`) with full EX/MEM and MEM/WB operand forwarding, load-use stalling, Machine-mode CSRs (`9` CSRs), stage-precise synchronous exceptions, and a CLINT timer interrupt.
* **Memory Subsystem:** Dual **1KB dual-port (`1RW + 1R`)** OpenRAM blocks (`sram_openram_1kb`) + **Wishbone B4** crossbar (`wb_intercon`) + **CLINT** (`clint.v`) at `0xF000_0000`.
* **Verification Bar:** Self-checking Verilog unit/integration/fuzzer suites (`iverilog`), **Spike ISA bit-exact lockstep** co-simulation, official **RISCOF `riscv-arch-test` (`76/76`)**, and **Verilator RTL line coverage (`96.88%`)**.
* **Explicit Scope Boundaries (Known Limitations `L1`–`L7`):**
  * **M-mode only:** No S-mode, no PMP, no PLIC external interrupt wiring beyond a tied-off stub (**L6**).
  * **Static always-not-taken branch prediction:** Resolved in EX with a 2-cycle flush penalty (**L4**).
  * **No `M` (mul/div) or `C` (compressed) hardware extensions:** 32-bit multiply/divide in C benchmarks uses soft-math RV32I `libgcc` (`05_matmul_4x4.c`, `12_softmath_test.c`).
  * **Conservative CSR interlock (Rule F1 / L5):** Back-to-back CSR instructions stall in ID rather than using multi-stage CSR forwarding.

---

## 2. How Each Phase Was Built & Verified

### Phase 1: 5-Stage RV32I Datapath & Hazard Control
* **Docs:** [phase1_architecture.md](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/docs/phase1_architecture.md)
* **Pipeline Stages & Modules:**
  * **IF:** `pc_reg`, `+4` adder, instruction fetch via I-SRAM Port 1, `pipe_if_id.v` (includes `hold_valid`/`hold_inst` skid buffer for synchronous memory stalls).
  * **ID:** `decoder.v` (control signals + `rs1_used`/`rs2_used` + `FENCE`/`WFI` as non-trapping NOPs), `regfile.v` (`32×32`, `x0` hardwired `0`, same-cycle WB async bypass), `imm_gen.v` (I/S/B/U/J), `hazard_unit.v`.
  * **EX:** `forwarding_unit.v` (`EX/MEM > MEM/WB` priority guard, **L1**), `alu.v` (all 10 RV32I ops), `branch_unit.v` (`BEQ`/`BNE`/`BLT`/`BGE`/`BLTU`/`BGEU`), `pipe_id_ex.v` (captures forwarded `rs1`/`rs2` during `mem_stall`).
  * **MEM & WB:** `pipe_ex_mem.v`, `pipe_mem_wb.v`, WB mux (`ALU` / `MEM` / `PC+4` / `CSR`).
* **Hazard Priority (`hazard_unit.v`):**
  `trap_flush_i > mem_stall_i > redirect (branch/jal/jalr) > (load_use_hazard || csr_hazard)`
* **Verification:** `tb_alu.v` (`14` checks, `0` errors), `tb_regfile.v` (`3` blocks, `0` errors), `tb_datapath.v` (`17/17` checks, `0` errors).

---

### Phase 2: Memory Subsystem, OpenRAM & Wishbone B4
* **Docs:** [phase2_architecture.md](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/docs/phase2_architecture.md)
* **SoC Memory Map (`rv32i_soc_top.v` + `wb_intercon.v`):**
  * `0x0000_0000 – 0x0000_03FF` (**1 KB I-SRAM**, `u_imem_sram`): Port 1 dedicated to IF fetch; Port 0 connected to Wishbone Slave 0.
  * `0x0001_0000 – 0x0001_03FF` (**1 KB D-SRAM**, `u_dmem_sram.u_sram` inside `wb_sram_adapter.v`): Port 0 connected to Wishbone Slave 1; Port 1 tied idle (`csb1 = 1'b1`).
  * `0xF000_0000 – 0xF000_000F` (**16 B CLINT**, `u_clint`): Wishbone Slave 2 (`mtime` + `mtimecmp`).
  * **Unmapped addresses:** `wb_intercon.v` asserts `m_wb_err_o` without asserting any slave strobe, triggering a synchronous Load/Store Access Fault instead of hanging the bus.
* **Key Hardware Rules:**
  * **1-Cycle Synchronous OpenRAM Timing:** Both `sram_openram_1kb.v` ports and all Wishbone slaves (`s0_ack_reg`, `wb_sram_adapter`, `clint`) use registered 1-cycle reads/ACKs, stalling IF..MEM for 1 wait cycle via `mem_stall`.
  * **Load-Store Unit (`load_store_unit.v`):** Byte/halfword/word slicing and sign/zero extension (`LB`/`LBU`/`LH`/`LHU`/`LW`/`SB`/`SH`/`SW`), misaligned address detection, and **Rule F3** (`dmem_we_o`/`dmem_re_o` gated low on misalignment so SRAM is never corrupted).
* **Verification:** `tb_memory.v` (`15/15` checks, `0` errors).

---

### Phase 3: Machine-Mode CSRs, Precise Traps & CLINT Timer
* **Docs:** [phase3_architecture.md](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/docs/phase3_architecture.md), [rv32i_defs.vh](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/rtl/rv32i_defs.vh)
* **Implemented Machine CSRs (`csr_file.v`, Option A):**
  `mstatus` (`0x300`), `misa` (`0x301` = `0x40000100`), `mie` (`0x304`), `mtvec` (`0x305` Direct mode), `mscratch` (`0x340`), `mepc` (`0x341`), `mcause` (`0x342`), `mtval` (`0x343`), `mip` (`0x344`).
* **Stage-Precise Trap Detection (Exceptions beat Interrupts, L3):**
  1. **ID:** Illegal instruction (`cause 2`), `ECALL` (`cause 11`), `EBREAK` (`cause 3`).
  2. **EX:** Instruction address misaligned (`cause 0`). 
  3. **MEM:** Load/Store misaligned (`cause 4`/`6`, prioritized over Load/Store Access Fault `cause 5`/`7`).
  4. **WB:** CLINT Timer IRQ (`0x8000_0007`, `mtime >= mtimecmp`) sampled when `wb_valid && mstatus.MIE && mie.MTIE && mip.MTIP && !wb_csr_we && !sync_trap && !mret`. Completing WB instruction retires normally and `mepc` latches `wb_next_pc` (including taken branch/`JAL`/`JALR` targets).
* **Mandatory Hardware Rules:**
  * **Rule F1:** `csr_hazard` stalls ID/PC and bubbles EX when a CSR write is in EX or MEM (plus WB-stage bypass in `csr_file.v`).
  * **Rule F2:** `CSRRS`/`CSRRC`/`CSRRSI`/`CSRRCI` with `rs1 = x0` or `uimm = 0` suppress the CSR write (`ex_csr_we = 0`).
* **Verification:** `tb_traps.v` (`20/20` checks, `0` errors).

---

### Pre-Phase-4 Audit & Adversarial RTL Review
* **Docs:** [three_phase_audit_report.md](file:///C:/Users/prakh/.gemini/antigravity/brain/4c74e2d4-afc3-475f-8882-437a0fbbcda2/three_phase_audit_report.md), [adversarial_findings.md](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/step0_review/adversarial_findings.md)
* **Critical RTL Bugs Caught & Fixed Before Phase 4:**
  1. **BUG-01:** Timer interrupt previously latched `wb_pc` instead of `wb_next_pc` (masked by a `tb_traps.v` ISR workaround) → fixed in hardware.
  2. **BUG-02:** Combinational OpenRAM model (`assign dout0/dout1`) mismatched real 1-cycle synchronous Sky130 OpenRAM macros → converted to 1-cycle synchronous reads + `mem_stall` + skid buffer.
  3. **BUG-03:** `retire_valid_o` only fired on GPR writes → fixed to fire on every committed instruction (`wb_valid && !wb_trap_valid`) for Spike lockstep.
  4. **BUG-04:** `FENCE` and `WFI` trapped as illegal → decoded as non-trapping NOPs.
  5. **Extra Bug #1:** `FWD_EX` forwarded `mem_alu_result` instead of `mem_csr_rdata` / `mem_pc_plus_4` → fixed via `mem_fwd_data` mux (`tb_hazards` T4).
  6. **Item 1:** Unmapped Wishbone accesses hung `mem_stall` → fixed via tightened `wb_intercon` bounds + `m_wb_err_o` traps (`tb_hazards` T5).
* **Dual `RESET_PC` Parameter:** Phases 1–3 keep `0x0000_0000`; Phase 4 harnesses instantiate `rv32i_core #(.RESET_PC(32'h8000_0000))` to avoid Spike's internal `0x0000..0x1FFF` BootROM/DebugROM.

---

### Phase 4: NIELIT Ubuntu Verification & Pre-Phase-5 Archival
* **Docs:** [nielit_phase4_runbook.md](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/docs/nielit_phase4_runbook.md), [phase4_judge_report.md](file:///C:/Users/prakh/.gemini/antigravity/brain/4c74e2d4-afc3-475f-8882-437a0fbbcda2/phase4_judge_report.md), [pre_phase5_claude_report.md](file:///C:/Users/prakh/.gemini/antigravity/brain/4c74e2d4-afc3-475f-8882-437a0fbbcda2/pre_phase5_claude_report.md)
* **7 NIELIT Ubuntu Environment Issues Overcome:**
  1. `/apps/vlsi/bin/riscv32-unknown-elf-gcc` (15.2.0) lacked `rv32i/ilp32` soft-float `libgcc.a` → switched to `/usr/bin/riscv64-unknown-elf-gcc` (10.2.0) + added `sw/12_softmath_test.c`.
  2. `verilator_coverage` lived in `/apps/vlsi/tools/verilator/5.052/bin/` → resolved via `readlink -f $(command -v verilator)`.
  3. Host lacked `dtc` and `spike 1.1.1-dev` rejected `--disable-dtb` → created pure-Python FDT compiler `scripts/pydtc.py` + `dtc` shim.
  4. Spike executed a 5-instruction BootROM (`0x1000..0x1010`) and needed `-l` to emit trap lines → stripped BootROM commits & added `-l` in `lockstep_compare.py`.
  5. Spaces in `~/Desktop/New Folder/rv32i_core` broke RISCOF YAML & GNU Make → added `/tmp/rv32i_repo_<uid>` & `/tmp/rv32i_cov_<uid>` staging.
  6. `spike_ref` under `sail_cSim/env` + GCC 15.2.0 emitted a stray `0x0001` (`c.nop`) inside `arch_test.h`'s `LA()` macro → unified `spike_ref` onto `rv32i_rtl/env/{link.ld, model_test.h}` (`-Wl,--no-relax`).
  7. GCC 10.2.0 rejected `-march=rv32i_zicsr` → probed and stripped `_zicsr`/`_zifencei` from GCC CLI flags only (leaving `rv32i_rtl_isa.yaml` `ISA: RV32IZicsr` untouched).
* **Final Verified NIELIT Results (Commit `8d2513b`, Tag `pre-phase5-verified`):**
  * **Icarus Regression (`sim/run_sim.sh`):** **7/7 suites PASS** (`0` `iverilog -Wall` warnings).
  * **SW Builds (`make -C sw`):** **12/12** RV32I+Zicsr programs (`01_alu_ops`..`12_softmath_test`), `0` `C`/`M`/vendor opcodes.
  * **Spike Lockstep (`lockstep_compare.py --run-spike`):** **11/11** deterministic programs matched Spike bit-exactly (`10_clint_timer_irq` excluded per **L7** `0xF000_0000` vs `0x0200_0000`; self-verified via Case 6a/6b & Case 7).
  * **RISCOF Compliance (`ref_mode=spike`):** **76/76** bit-exact signature matches (`rv32i_m/I`: `38/38`, `hints`: `22/22`, `privilege`: `16/16`; `133,607` cycles; `15,748` signature words).
  * **Verilator `5.052` Line Coverage:** **Total RTL `684 / 706` (`96.88%`)**, `csr_file.v` **`100.00%` (`63/63`)**, `clint.v` **`97.44%` (`38/39`)**, `[COV TARGET CHECK PASS]`.
* **Honest Caveats Carried Forward:**
  * `spike_ref` and DUT share `rv32i_rtl/env/{link.ld, model_test.h}` rather than `sail_cSim/env`; `Zifencei` (`Fencei.S`) is outside declared `RV32IZicsr` YAML scope.
  * NIELIT Ubuntu holds tag `pre-phase5-verified` (`8d2513b`) and `/tmp/pre_phase5.bundle`; the Windows checkout (`c4ff527`) has the working edits but not yet the `artifacts/pre-phase5-verified/` archive.

---

## 3. Where We Are Right Now: Pre-Phase-5 / Phase 5 Prep 

We have created and verified **9 Phase 5 preparation files** on Windows with **zero edits** to `rtl/`, `tb/`, `sw/`, or `arch_test/`, incorporating every lesson learned from your earlier `soc_subsystem_sky130` and `async_fifo` flows:

| File | What It Does |
| :--- | :--- |
| [sram_openram_1kb_bb.v](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/openlane/src/sram_openram_1kb_bb.v) | Dual-port 1RW+1R OpenLane/OpenSTA blackbox (`/// sta-blackbox`, `(* blackbox *)`, `USE_POWER_PINS` `vccd1`/`vssd1`, all 11 ports). |
| [rv32i_soc_top.sdc](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/openlane/constraints/rv32i_soc_top.sdc) | 18-port SDC (`clk` `10.0` ns default, `set_false_path -from [get_ports rst_n]`, I/O bounds on `ext_wb_*`, `ext_irq_i`, `timer_irq_o`, `retire_*`). |
| [pin_order.cfg](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/openlane/pin_order.cfg) | Clean perimeter IO grouping keeping `#E`/`#W` clear of macro halos. |
| [config.template.tcl](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/openlane/config.template.tcl) | OpenLane template with `VERILOG_INCLUDE_DIRS`, 18 non-SRAM RTL files, `FP_PDN_MACRO_HOOKS` (`u_imem_sram` & **`u_dmem_sram.u_sram`**), `10 um` halos, `CTS_ROOT_BUFFER`, `CTS_TARGET_SKEW "150"`, `GRT_ADJUSTMENT 0.20`, `MAGIC_GENERATE_LEF 0`, and Gate 0/1 placeholders. |
| [macro_placement.template.cfg](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/openlane/floorplan/macro_placement.template.cfg) | Inward-facing `u_imem_sram` (`N`) & `u_dmem_sram.u_sram` (`FN`) template pending Gate 0/1 sizing. |
| [sta_multicorner.tcl](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/openlane/scripts/sta_multicorner.tcl) | 3-corner OpenSTA check (`ss_100C_1v60` setup, `ff_n40C_1v95` hold, `tt_025C_1v80` skew & $F_{\max}$). |
| [phase5_gate0_check.sh](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/scripts/phase5_gate0_check.sh) | NIELIT Gate 0 probe: OpenLane version/runtime, `$PDK_ROOT`, 1RW1R `.lef`/`.lib`/`.gds`/`.v`, and `0.005 um` (5 nm) LEF grid check (`DRT-0416` guard). |
| [phase5_synth_check.sh](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/scripts/phase5_synth_check.sh) | NIELIT Gate 1 Yosys dry-run in space-free `/tmp/rv32i_p5_<uid>`: proves SRAM blackboxing & 0 latches, measures real cell area. |
| [run_phase5_linux.sh](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/scripts/run_phase5_linux.sh) | Space-free OpenLane P&R wrapper with placeholder lock preventing uncalibrated P&R. |

**Local Verification Status:** Port/hierarchy/LF checks passed (`11/11` SRAM ports, `18/18` SoC ports, `CR=0`), `iverilog -g2012 -Wall` passed (`0` warnings), and `sim\run_sim.bat` (`[1/7]`–`[7/7]`) re-ran and passed (`0` errors).

---

## 4. What Is Left to Finish Phase 5 & Phase 6

1. **Gate 0 & Gate 1 (Immediate Next Step):**
   Copy `openlane/` and `scripts/*phase5*.sh` to NIELIT Ubuntu `~/Desktop/New Folder/rv32i_core` and run:
   ```bash
   cd "$HOME/Desktop/New Folder/rv32i_core"
   bash scripts/phase5_gate0_check.sh | tee gate0.log 
   bash scripts/phase5_synth_check.sh | tee gate1_synth.log
   ```
2. **Gate 2 — Calibrated Config & Floorplan:** Lock `openlane/config.tcl` (or `config.json` if OpenLane 2) and `openlane/floorplan/macro_placement.cfg` using measured Yosys standard-cell area and verified Sky130 dual-port 1RW1R `.lef`/`.lib`/`.gds`.
3. **Gate 3 — Full OpenLane RTL-to-GDSII & Multi-Corner STA:** Run placement, CTS (`clkbuf_16` + `2x` NDR), routing (`GRT_ADJUSTMENT 0.20`), and verify setup (`ss_100C_1v60`), hold (`ff_n40C_1v95`), and skew (`tt_025C_1v80`) with zero violations.
4. **Gate 4 — Physical Signoff & Cold-Context Review:** Clear Magic DRC (`0` errors), Netgen LVS (`0` mismatches), and complete the mandatory **cold-context RTL & constraints review** before Phase 5 signoff.
5. **Phase 6 — Final Packaging:** Generate final GDSII/layout snapshots, update README scorecard, Bugs Found & Fixed table, and optionally sync `/tmp/pre_phase5.bundle` with Windows.
