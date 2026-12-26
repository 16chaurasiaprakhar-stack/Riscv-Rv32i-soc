# `rv32i_soc_top` — Chronological Errors, Root Causes, Solutions & Gate 0–4 Playbook

This playbook documents every RTL, verification, NIELIT Linux environment, Yosys synthesis, and OpenLane physical implementation bug encountered across **Phases 1–5**, along with the exact verified fix and the reusable **Gate 0 → Gate 4** signoff methodology derived from this tapeout.

---

## 1. Phases 1–3: RTL, Bus, Hazard & Trap Bugs

| ID / Phase | Symptom & Failure Mode | Root Cause | Exact Verified Fix | Verification Proof |
| :--- | :--- | :--- | :--- | :--- |
| **Phase 1 Hazard Priority** | Simultaneous stall + flush or load-use hazards risking partial pipeline updates | Unordered control signals across `IF/ID`, `ID/EX`, `EX/MEM`, `MEM/WB` | Encoded strict `if / else if` priority in [`rtl/hazard_unit.v`](../rtl/hazard_unit.v): `trap_flush_i > mem_stall_i > redirect > (load_use_hazard \|\| csr_hazard)` | [`tb/tb_datapath.v`](../tb/tb_datapath.v) (`17/17`), [`tb/tb_hazards.v`](../tb/tb_hazards.v) (`7/7`) |
| **BUG-02 (Phase 2)** | Combinational-read RAM testbench passed while real Sky130 OpenRAM registers reads on the clock edge | `sram_openram_1kb.v` initially used combinational `assign dout0/dout1`, hiding fetch loss during `mem_stall` | Converted [`rtl/sram_openram_1kb.v`](../rtl/sram_openram_1kb.v) to 1-cycle synchronous reads and added a `hold_valid`/`hold_inst` skid buffer in [`rtl/pipe_if_id.v`](../rtl/pipe_if_id.v) | [`tb/tb_memory.v`](../tb/tb_memory.v) (`15/15`) |
| **Wishbone Bus Hang (Phase 2 / Step 0)** | Out-of-range load/store addresses hung `mem_stall = 1` forever | [`rtl/wb_intercon.v`](../rtl/wb_intercon.v) returned neither `ack` nor `err` outside S0/S1/S2 | Tightened S0 (`0x0000_0000..03FF`), S1 (`0x0001_0000..03FF`), S2 (`0xF000_0000..000F`) decode; added synchronous `m_wb_err_o` -> `dmem_err_i` stall release & `mcause = 5 / 7` trap | [`tb/tb_hazards.v`](../tb/tb_hazards.v) T5, [`tb/tb_fuzzer.v`](../tb/tb_fuzzer.v) |
| **Misaligned Store Corruption (Rule F3)** | Misaligned `SH`/`SW` could overwrite SRAM words before trapping | Write enable reached SRAM prior to alignment trap check | [`rtl/load_store_unit.v`](../rtl/load_store_unit.v) gates `dmem_we_o` and `dmem_re_o` low on misaligned accesses | [`tb/tb_memory.v`](../tb/tb_memory.v), [`tb/tb_traps.v`](../tb/tb_traps.v) |
| **BUG-01 (Phase 3)** | Timer interrupt captured `wb_pc` instead of `wb_next_pc`, requiring software ISR PC-skip workarounds | `WB` interrupt capture wired `wb_pc` into `commit_trap_pc` | Propagated `ex_next_pc -> mem_next_pc -> wb_next_pc` (including taken branch/`JAL`/`JALR` targets) and wired `commit_trap_pc = wb_next_pc` in [`rtl/rv32i_core.v`](../rtl/rv32i_core.v) | [`tb/tb_traps.v`](../tb/tb_traps.v) (`20/20`), [`sw/10_clint_timer_irq.S`](../sw/10_clint_timer_irq.S) Case 6a/6b |
| **BUG-03 (Phase 3)** | `retire_valid_o` only pulsed on GPR writes, omitting stores/branches/`NOP`s from lockstep traces | `retire_valid_o` was gated with `wb_reg_write` | Changed to `assign retire_valid_o = wb_valid && !wb_trap_valid;` in [`rtl/rv32i_core.v`](../rtl/rv32i_core.v) | [`tb/tb_lockstep.v`](../tb/tb_lockstep.v), [`step0_review/adversarial_findings.md`](../step0_review/adversarial_findings.md) |
| **BUG-04 (Phase 3)** | `FENCE` and `WFI` raised Illegal Instruction traps (`mcause = 2`) | Missing opcode/funct12 decode cases in [`rtl/decoder.v`](../rtl/decoder.v) | Decoded `FENCE` and `WFI` as valid non-trapping NOPs | [`tb/tb_traps.v`](../tb/tb_traps.v), RISCOF `76/76` |
| **Extra Bug #1 (Step 0 Audit)** | Non-CSR consumer after `CSRR*` or `JAL`/`JALR` forwarded `mem_alu_result` on `FWD_EX` | [`rtl/rv32i_core.v`](../rtl/rv32i_core.v) unconditionally drove `mem_alu_result` onto `FWD_EX` | Added `mem_fwd_data` mux selecting `mem_csr_rdata` (`WB_SRC_CSR`), `mem_pc_plus_4` (`WB_SRC_PC4`), or `mem_alu_result` | [`tb/tb_hazards.v`](../tb/tb_hazards.v) T4 & T6 |
| **Rule F2 (Phase 3)** | `CSRRS/CSRRC/CSRRSI/CSRRCI` with `rs1=x0`/`uimm=0` falsely trapped on read-only CSRs (`mvendorid`..`mhartid`) | `csr_we` asserted whenever CSR opcode decoded | Suppressed `csr_we` when `rs1 == 5'd0` / `uimm == 5'd0` | [`tb/tb_traps.v`](../tb/tb_traps.v), RISCOF `privilege` `16/16` |

---

## 2. Phase 4: NIELIT Ubuntu Environment & Oracle Alignment Fixes

All 7 real toolchain/environment issues resolved on the NIELIT Ubuntu server are encoded cleanly into the repository scripts:

1. **GCC `15.2.0` Missing `rv32i/ilp32` `libgcc.a`:**
   - *Symptom:* `/apps/vlsi/bin/riscv32-unknown-elf-gcc` (`15.2.0`) lacked soft-float `rv32i/ilp32` `libgcc.a` for C multiply/divide helpers.
   - *Solution:* Added automatic multilib probing (`-print-multi-directory`) in [`sw/Makefile`](../sw/Makefile) and [`scripts/run_phase4_linux.sh`](../scripts/run_phase4_linux.sh) to select `/usr/bin/riscv64-unknown-elf-gcc` (`10.2.0`) cleanly, and added [`sw/12_softmath_test.c`](../sw/12_softmath_test.c) to stress soft-math helpers directly.
2. **GCC `10.2.0` Rejecting `-march=rv32i_zicsr`:**
   - *Symptom:* Older GCC `10.2.0` predates the `Zicsr`/`Zifencei` split and fails on `-march=rv32i_zicsr_zifencei`.
   - *Solution:* [`sw/Makefile`](../sw/Makefile) and [`arch_test/rv32i_rtl/riscof_rv32i_rtl.py`](../arch_test/rv32i_rtl/riscof_rv32i_rtl.py) probe `rv32i_zicsr_zifencei` vs `rv32i` for GCC CLI flags while keeping `ISA: RV32IZicsr` intact in [`arch_test/rv32i_rtl/rv32i_rtl_isa.yaml`](../arch_test/rv32i_rtl/rv32i_rtl_isa.yaml).
3. **`verilator_coverage` Missing on Default `PATH`:**
   - *Symptom:* `verilator` was on `PATH` via a symlink, while `verilator_coverage` lived in the target bin directory (`/apps/vlsi/tools/verilator/5.052/bin/`).
   - *Solution:* [`scripts/run_coverage.sh`](../scripts/run_coverage.sh) and [`scripts/run_phase4_linux.sh`](../scripts/run_phase4_linux.sh) resolve `dirname "$(readlink -f "$(command -v verilator)")"` automatically.
4. **Missing `dtc` for `spike 1.1.1-dev`:**
   - *Symptom:* Server lacked `dtc` and `spike 1.1.1-dev` rejected `--disable-dtb`.
   - *Solution:* Built pure-Python minimal FDT compiler [`scripts/pydtc.py`](../scripts/pydtc.py) and auto-created a `dtc` shim when `dtc` is absent.
5. **Spike BootROM & Exception Trace Formatting:**
   - *Symptom:* Spike executed a 5-instruction BootROM (`0x1000..0x1010`) before jumping to `0x8000_0000` and formatted exceptions/register spacing differently from RTL trace logs.
   - *Solution:* Parameterized `rv32i_core #(.RESET_PC(32'h8000_0000))` for Phase 4 harnesses (preserving `32'h0000_0000` for Phases 1–3/tapeout) and added robust BootROM/trap/token parsing in [`scripts/lockstep_compare.py`](../scripts/lockstep_compare.py).
6. **Spaces in Repo Path (`~/Desktop/New Folder/rv32i_core`):**
   - *Symptom:* GNU Make and RISCOF YAML broke on whitespace in working paths.
   - *Solution:* [`scripts/run_coverage.sh`](../scripts/run_coverage.sh) and [`scripts/phase5_gate0_check.sh`](../scripts/phase5_gate0_check.sh) / [`scripts/phase5_synth_check.sh`](../scripts/phase5_synth_check.sh) auto-stage into space-free `/tmp/...` directories.
7. **RISCOF `spike_ref` Hang / Stray `c.nop` (`0x0001`):**
   - *Symptom:* Compiling `spike_ref` under `sail_cSim/env` with GCC `15.2.0` injected a compressed `c.nop` via `.option rvc` inside `arch_test.h`'s `LA()` macro, causing Spike (`--isa=rv32i_zicsr_zifencei`) to trap endlessly on `add-01.S`.
   - *Solution:* Unified `spike_ref` in [`arch_test/run_arch_tests.py`](../arch_test/run_arch_tests.py) onto [`arch_test/rv32i_rtl/env/link.ld`](../arch_test/rv32i_rtl/env/link.ld) and [`model_test.h`](../arch_test/rv32i_rtl/env/model_test.h) with `-Wl,--no-relax`, achieving **76/76 bit-exact matches**.

---

## 3. Phase 5: Yosys Synthesis & OpenLane `run_p5_1` → `run_p5_5` Pitfalls 

### 3.1 Gate 0 & Gate 1 Discoveries (Caught Before Launching P&R)

1. **Host & Macro Verification ([`scripts/phase5_gate0_check.sh`](../scripts/phase5_gate0_check.sh)):**
   - Verified OpenLane `1.0.2` runs under `/apps/vlsi/bin/openlane` (`proot`), verified `sky130_sram_1kbyte_1rw1r_32x256_8` (`479.78 x 397.50 um`, `121` signal pins, `vccd1`/`vssd1`, `1306/1306` LEF coordinates aligned to `0.005 um`), and discovered `.volare` ships `TT_1p8V_25C.lib` only (no SS/FF SRAM `.lib`).
2. **Yosys `0.64+26` Synthesis Failures ([`scripts/phase5_synth_check.sh`](../scripts/phase5_synth_check.sh)):**
   - **Unpacked Register Array Reset ([`rtl/regfile.v`](../rtl/regfile.v)):** `reg [31:0] rf [31:1]` with an `integer i` reset loop caused `ERROR: Multiple edge sensitive events found for this signal!` in `proc_dff`. **Fix:** Replaced synthesis storage with packed 1D `reg [31*32-1:0] rf_flat` and `genvar` per-register `$adff` blocks, while preserving `` `ifndef SYNTHESIS `` `rf[31:1]` for testbenches.
   - **Mixed Async Reset + Sync Flush (`pipe_id_ex.v`, `pipe_ex_mem.v`, `pipe_mem_wb.v`):** `if (!rst_n || flush_i)` under `always @(posedge clk or negedge rst_n)` failed Yosys `proc_dff`. **Fix:** Split explicitly into `if (!rst_n) ... else if (flush_i) ...`.
   - **Gate 1 Baseline:** `107,773.36 um^2` stdcell area, `2,220` DFFs, `0` latches, and `2` OpenRAM blackboxes ([`sram_openram_1kb_wrap.v`](../openlane/src/sram_openram_1kb_wrap.v) + [`sram_openram_1kb_bb.v`](../openlane/src/sram_openram_1kb_bb.v)).

### 3.2 OpenLane P&R Debug Progression (`run_p5_1` → `run_p5_5`)

- **`run_p5_1` (IO Config Crash & 1,960-Error Floating-Well LVS):**
  - *Error 1:* Step 4 `io_place.py` crashed with `Only one entry allowed per line`. **Fix:** Normalized [`openlane/pin_order.cfg`](../openlane/pin_order.cfg) to 20 single-token entries under `#N`/`#S`.
  - *Error 2:* Step 39 Netgen LVS failed with **`1,960` errors (`+154` nets, `+331` devices)**. Spatial analysis proved SRAM macros at `X=40..519.78` and `800.22..1280` with `10 um` halos left two **`9.76 um` tap-less outer strips** (`FP_TAPCELL_DIST=13`), disconnecting `1,256` outer decaps/fills into `154` floating `VPB` substrate nets!
  - *Fix:* Shifted macros inward to `65.000` and `775.220` (`Y=460.000`) in [`openlane/floorplan/macro_placement.cfg`](../openlane/floorplan/macro_placement.cfg), leaving `>= 34.76 um` outer bays, and set `FP_TAPCELL_DIST 10`.
- **`run_p5_2` (`CLOCK_PERIOD` Stuck at `10.0`, Half-Cycle SRAM Failure & Magic GDS OOM):**
  - *Error 1:* OpenLane pre-populates `::env(CLOCK_PERIOD) = 10.0`, bypassing `if {![info exists ::env(CLOCK_PERIOD)]}`. **Fix:** Set `CLOCK_PERIOD` unconditionally in [`openlane/config.tcl`](../openlane/config.tcl).
  - *Error 2:* OpenRAM `.lib` launches `dout` on **`falling_edge(clk)`**, making `u_imem_sram -> decode -> DFF` a **half-cycle (`T/2`) path** (`~20.95 ns` at SS). **Fix:** Raised `CLOCK_PERIOD` to `44.0 ns`, then `46.0 ns`.
  - *Error 3:* Step 40 Magic GDS extraction on internal OpenRAM bitcells triggered container OOM/reset. **Fix:** Set `MAGIC_DRC_USE_GDS 0`, `RUN_KLAYOUT 0`, `RUN_KLAYOUT_XOR 0`, and `STA_MULTICORNER_READ_LIBS 1` (matching OpenLane `test_sram_macro`).
- **`run_p5_3` (764 Abstract-LEF Magic DRC False-Positives):**
  - *Symptom:* LVS & TritonRoute DRT passed (`0` errors), but Step 41 aborted on `764` Magic DRC counts.
  - *Root Cause:* Bounding-box coordinate classification proved `743` were abstract-LEF `nwell.4` well-tap false-positives and `21` were `met3.3d` inside the PDK SRAM macro (**`0` top-level routing DRCs**). **Fix:** Set `QUIT_ON_MAGIC_DRC 0`.
- **`run_p5_4` → `run_p5_5` (Final Timing, `rst_n` SDC & Antenna Polish):**
  - `run_p5_4` completed (`44.0 ns`, `0` LVS, `0` DRT, `0.00` WNS), leaving `1` missing input delay (`rst_n`), `0.14 ns` FF hold margin, and `10` `met1` antennas (worst `3.67x`).
  - For `run_p5_5`, constrained `rst_n` with `set_input_delay` + `set_false_path -from` in [`rv32i_soc_top.sdc`](../openlane/constraints/rv32i_soc_top.sdc), lowered `HEURISTIC_ANTENNA_THRESHOLD 50`, switched to `"pin"` mode (`GRT_MAX_DIODE_INS_ITERS 15`), bumped `CLOCK_PERIOD` to **`46.0 ns`**, and added `OpenSTA 3.1.0` `-corner` `catch` fallbacks in [`openlane/scripts/sta_multicorner.tcl`](../openlane/scripts/sta_multicorner.tcl).
  - *Final Closed Loop:* Re-ran Phase 4 (`7/7` Icarus, `11/11` Spike, `76/76` RISCOF, `97.20%` coverage) on the final Yosys-updated RTL.

---

## 4. Reusable Gate 0 → Gate 4 Methodology SOP

```mermaid 
flowchart TD
    G0["GATE 0: Host, Tool, PDK & 5 nm Macro Grid Probe"] --> G1["GATE 1: Yosys Synthesis Dry-Run & Area Calibration"]
    G1 --> G2["GATE 2: Mathematical Floorplan, Tapcell Margin & SDC Calibration"] 
    G2 --> G3["GATE 3: OpenLane P&R + Spatial Root-Cause Inspection"]
    G3 --> G4["GATE 4: Independent Multi-Corner STA + Post-Edit RTL Re-Verification"]
    G1 -- "Synth/Latch Error" --> FixRTL["Fix RTL & Re-Run Sim Regression"] --> G1
    G3 -- "LVS / DRT / STA Fail" --> RootCause["Classify Coordinates/Nets Before Tuning Knobs"] --> G2
```

1. **Gate 0 ([`phase5_gate0_check.sh`](../scripts/phase5_gate0_check.sh)):** Probe EDA binaries (`openlane`, `yosys`, `sta`), locate `.lef`/`.lib`/`.gds` (verify if SS/FF macro `.lib` exist), verify power pin names (`vccd1`/`vssd1`), and assert `100%` of macro LEF coordinates align to `0.005 um`.
2. **Gate 1 ([`phase5_synth_check.sh`](../scripts/phase5_synth_check.sh)):** Run `<60 s` Yosys blackbox synthesis dry-run before P&R. Confirm hard macros appear as `1` instance each (not DFFs), `0` latches, `0` `proc_dff` errors, and record exact `um^2` stdcell area.
3. **Gate 2 (Floorplan & SDC Calibration):**
   - **Tapcell Margin Rule:** Never leave a `< 2 * FP_TAPCELL_DIST` sliver between `CORE_AREA` and a macro `HALO` (`0` abutted or `>= 30–45 um` so tapcells populate every strip and prevent floating `VPB` LVS nets).
   - **Half-Cycle SRAM Check:** Inspect macro `.lib` clock trigger edges (`falling_edge` halves available setup budget to `T/2`).
   - **Unconditional `CLOCK_PERIOD` + Full Port `.sdc`:** Override OpenLane's pre-populated `10.0` default and constrain `rst_n` with both `set_false_path -from` and `set_input_delay` to keep `check_setup` clean.
4. **Gate 3 (Spatial Signoff Debugging):** Classify Magic `drc.rpt` coordinates against macro bounding boxes (`inside macro` vs `top-level`), inspect Netgen LVS class diffs (`decap`/`fill` mismatches = floating wells), and check `*.checks.rpt` (`stdcell` vs macro `.lib` bounds) before changing resizer margins.
5. **Gate 4 (Closed-Loop Signoff):** If *any* RTL file changed for synthesis (`regfile.v`, `pipe_*.v`), re-run the entire functional verification pipeline (`sim/run_sim.sh`, Spike lockstep, RISCOF, Verilator coverage) before declaring tapeout signoff.
