# `rv32i_soc_top` (`rv32i_core`) — Complete Project Manual, Signoff Analysis & Reusable RTL-to-GDSII Guide

> **Scope & Accuracy Note:** Every RTL path, test count, bug fix, tool version, metric, and layout coordinate in this manual comes directly from verified repository files, NIELIT Ubuntu verification runs, and audited `run_p5_4` / `run_p5_5` signoff outputs under [`tapeout/`](../tapeout/).

---

## 1. System Architecture Overview 

**`rv32i_soc_top`** is a complete, silicon-targeted **5-stage in-order RISC-V `RV32IZicsr` System-on-Chip (SoC)** implemented in synthesizable Verilog, functionally verified against official RISC-V architectural references (**Spike** and **RISCOF `riscv-arch-test`**), and taken through full **RTL-to-GDSII** physical implementation on **SkyWater 130nm (`sky130A`)** CMOS using **OpenLane `1.0.2`**.

```mermaid
flowchart LR 
    subgraph Core["rv32i_core (5-Stage Pipeline)"]
        IF["IF: PC + Skid"] --> ID["ID: Decode + RegFile (x1..x31) + Hazard"]
        ID --> EX["EX: ALU + Branch + Forwarding"]
        EX --> MEM["MEM: LSU + CSR + Trap"]
        MEM --> WB["WB: Commit + Retire + IRQ"]
    end
    IF -- "Port 1 (clk1, addr1 -> dout1)" --> IMEM["u_imem_sram (1KB 1RW+1R OpenRAM)"]
    MEM -- "Wishbone B4 Master" --> WBX["wb_intercon (Crossbar)"]
    WBX -- "0x0000_0000..03FF (S0 Port 0)" --> IMEM
    WBX -- "0x0001_0000..03FF (S1)" --> DMEM["u_dmem_sram (wb_sram_adapter + 1KB OpenRAM)"]
    WBX -- "0xF000_0000..000F (S2)" --> CLINT["u_clint (mtime / mtimecmp)"]
    WBX -. "S2 Diagnostic Tap" .-> EXT["ext_wb_*"] 
    CLINT -- "timer_irq_o" --> WB
```

### 1.1 Subsystem & Memory Map 
| Subsystem | Module / Instance | Address / Specs | Role |
| :--- | :--- | :--- | :--- |
| **CPU Core** | [`rtl/rv32i_core.v`](../rtl/rv32i_core.v) (`u_core`) | `RV32IZicsr`, M-mode only, 9 CSRs | 5-stage `IF -> ID -> EX -> MEM -> WB` pipeline with `EX/MEM > MEM/WB` bypass, load-use & CSR interlocks, stage-precise exceptions, and instruction-retirement probe (`retire_*`) |
| **Instruction SRAM** | [`rtl/sram_openram_1kb.v`](../rtl/sram_openram_1kb.v) (`u_imem_sram.u_macro`) | `0x0000_0000 - 0x0000_03FF` (`1 KB`) | `sky130_sram_1kbyte_1rw1r_32x256_8`; Port 1 dedicated to single-cycle instruction fetch; Port 0 mapped to Wishbone Slave 0 |
| **Data SRAM** | [`rtl/wb_sram_adapter.v`](../rtl/wb_sram_adapter.v) (`u_dmem_sram.u_sram.u_macro`) | `0x0001_0000 - 0x0001_03FF` (`1 KB`) | Port 0 mapped to Wishbone Slave 1 for `LB/LH/LW/LBU/LHU/SB/SH/SW`; Port 1 tied idle (`csb1 = 1'b1`) | 
| **Wishbone Crossbar** | [`rtl/wb_intercon.v`](../rtl/wb_intercon.v) (`u_intercon`) | Wishbone B4 | Routes CPU master requests to S0/S1/S2; asserts synchronous `m_wb_err_o` on unmapped addresses instead of hanging `mem_stall` |
| **CLINT Timer** | [`rtl/clint.v`](../rtl/clint.v) (`u_clint`) | `0xF000_0000 - 0xF000_000F` (`16 B`) | Memory-mapped 64-bit `mtime` and `mtimecmp` driving `timer_irq_o` (`mcause = 0x8000_0007`) |

*(See [`phase1_architecture.md`](phase1_architecture.md), [`phase2_architecture.md`](phase2_architecture.md), and [`phase3_architecture.md`](phase3_architecture.md) for cycle-level pipeline diagrams and microarchitectural truth tables.)*

### 1.2 Explicit Design Boundaries (Honest Scope)
- **Privilege & ISA:** Machine-mode (`M-mode`) `RV32IZicsr` only; no `S-mode`, no PMP, no hardware `M` (mul/div) or `C` (compressed) extensions, and external `ext_irq_i` beyond `timer_irq_o` is not backed by a PLIC (**L6 / Rule F4**).
- **Branch Handling:** Static always-not-taken branch prediction resolved in `EX` with a 2-cycle flush penalty (**L4**).
- **CSR Hazard Rule:** Conservative `ID` stall on back-to-back CSR hazards rather than multi-stage CSR forwarding (**L5 / Rule F1**).

---

## 2. Phase-by-Phase Execution Summary

*(For full root-cause details of every error and fix across Phases 1–5, see [`ERRORS_AND_SOLUTIONS_PLAYBOOK.md`](ERRORS_AND_SOLUTIONS_PLAYBOOK.md).)*

### Phase 1 — 5-Stage RV32I Datapath & Hazard Control
- Strict hazard priority in [`rtl/hazard_unit.v`](../rtl/hazard_unit.v): `trap_flush_i > mem_stall_i > redirect > (load_use_hazard || csr_hazard)`.
- [`rtl/forwarding_unit.v`](../rtl/forwarding_unit.v) enforces `EX/MEM > MEM/WB` (**L1**) and ignores `x0`.
- [`rtl/regfile.v`](../rtl/regfile.v) supports same-cycle `WB`-to-`ID` combinational bypass so back-to-back dependent instructions read updated operands cleanly.
- **Verification:** `tb_alu` (`14` checks), `tb_regfile` (`3` test blocks), `tb_datapath` (`17/17` checks) — **0 errors**.

### Phase 2 — Memory Subsystem, Synchronous OpenRAM & Wishbone B4
- Converted [`rtl/sram_openram_1kb.v`](../rtl/sram_openram_1kb.v) from combinational reads to realistic 1-cycle synchronous reads (**BUG-02**) and added a `hold_valid`/`hold_inst` skid buffer in [`rtl/pipe_if_id.v`](../rtl/pipe_if_id.v) so fetched instructions are never lost during `mem_stall`.
- Tightened [`rtl/wb_intercon.v`](../rtl/wb_intercon.v) address decode and asserted `m_wb_err_o` on unmapped accesses (`mcause = 5 / 7`).
- Enforced **Rule F3** in [`rtl/load_store_unit.v`](../rtl/load_store_unit.v) to gate `dmem_we_o`/`dmem_re_o` low on misaligned accesses before SRAM writes occur.
- **Verification:** `tb_memory` (`15/15` checks, `0` errors).

### Phase 3 — Machine-Mode CSRs, Precise Traps & CLINT Timer 
- Fixed interrupt `mepc` (**BUG-01**) to latch `wb_next_pc` (including taken `branch`/`JAL`/`JALR` targets) when a valid instruction retires into an enabled timer interrupt.
- Fixed `retire_valid_o` (**BUG-03**) to assert on all non-trapping committed instructions (`wb_valid && !wb_trap_valid`).
- Decoded `FENCE` and `WFI` (**BUG-04**) as valid non-trapping NOPs.
- Fixed `FWD_EX` forwarding source (**Extra Bug #1**) via `mem_fwd_data` mux (`WB_SRC_CSR` / `WB_SRC_PC4` / `WB_SRC_ALU`) and suppressed `csr_we` on `rs1=x0`/`uimm=0` read-only CSR probes (**Rule F2**).
- **Verification:** `tb_traps` (`20/20`), `tb_hazards` (`7/7`), Randomized Fuzzer (`11,649` cycles, `5,738` retired, `244` traps).

### Phase 4 — Architectural Compliance, Spike Lockstep & Coverage (NIELIT Ubuntu)
- Resolved 7 host/toolchain hurdles (GCC `15.2.0` missing `rv32i/ilp32` `libgcc.a` -> GCC `10.2.0` + `12_softmath_test.c`, `verilator_coverage` discovery, [`scripts/pydtc.py`](../scripts/pydtc.py) FDT compiler, `RESET_PC=32'h8000_0000` BootROM avoidance, `/tmp` staging for spaces in path, unified `spike_ref` linking via `rv32i_rtl/env`, and GCC `10.2.0` `-march` auto-detection).
- **Final Post-Phase-5 Re-Verified Results (on final Yosys-updated RTL):**
  - **Icarus Regression (`sim/run_sim.sh`):** **`7/7` suites PASS (`0` errors, `0` `-Wall` warnings)**.
  - **Spike Lockstep (`scripts/lockstep_compare.py --run-spike`):** **`11/11` deterministic C/ASM programs matched Spike bit-exactly** (`12/12` self-checked; `10_clint_timer_irq` excluded from Spike oracle per **L7** `0xF000_0000` vs Spike `0x0200_0000`).
  - **RISCOF Compliance (`arch_test/run_arch_tests.py --with-ref auto`):** **`76/76` bit-exact matches** (`rv32i_m/I`: `38/38`, `rv32i_m/hints`: `22/22`, `rv32i_m/privilege`: `16/16`).
  - **Verilator `5.052` RTL Line Coverage (`scripts/run_coverage.sh`):** **`97.20%` (`764 / 786`)** across all RTL (`regfile.v`, `pipe_id_ex.v`, `pipe_ex_mem.v`, `pipe_mem_wb.v` all `100.00%`; `84.00%` `666/792` point-annotated summary).

### Phase 5 — RTL-to-GDSII Physical Implementation (`run_p5_1` → `run_p5_5`)
- **Gate 0 ([`scripts/phase5_gate0_check.sh`](../scripts/phase5_gate0_check.sh)):** Probed OpenLane `1.0.2` (`proot`), verified `sky130_sram_1kbyte_1rw1r_32x256_8` (`479.78 x 397.50 um`, `121` signal pins, `1306/1306` LEF coordinates on `0.005 um` 5 nm grid), and noted `.volare` ships `TT_1p8V_25C.lib` only.
- **Gate 1 ([`scripts/phase5_synth_check.sh`](../scripts/phase5_synth_check.sh)):** Replaced `regfile.v` unpacked reset array with packed `rf_flat` + `genvar` and split `if (!rst_n)` / `else if (flush_i)` in `pipe_{id_ex,ex_mem,mem_wb}.v`. Measured `107,773.36 um^2` stdcell area, `2,220` DFFs, `0` latches, and `2` SRAM blackboxes.
- **P&R Progression (`run_p5_1` → `run_p5_5`):** Fixed `pin_order.cfg`, eliminated `1,960` LVS floating-`VPB` errors by removing `9.76 um` tap-less outer strips (`65.000`/`775.220` inward shift + `FP_TAPCELL_DIST 10`), accounted for falling-edge OpenRAM `T/2` half-cycle paths (`46.0 ns` period), disabled Magic GDS bitcell OOM (`MAGIC_DRC_USE_GDS 0`), tightened antenna/resizer/SDC constraints, and patched `OpenSTA 3.1.0` `-corner` syntax fallbacks in [`openlane/scripts/sta_multicorner.tcl`](../openlane/scripts/sta_multicorner.tcl).

---

## 3. Reading the Final `run_p5_5` Output & Visual GDS Walkthrough 

### 3.1 GDSII Layout Inspection (`run_p5_5`)

#### View A — Routed Metal Stack & Macro Floorplan (`run_p5_5` GDS)
![Routed Metal Stack and Floorplan View of rv32i_soc_top](images/gds_routed_overview.jpg)

1. **Dual OpenRAM Macros (Top Half, `Y = 460.000..857.500 um`):**
   - **Top-Left (`u_imem_sram.u_macro`, Orientation `N`)** at `X = 65.000 um` (`479.78 x 397.50 um`): Central SRAM bitcell array flanked by row/column decoders and sense-amps, with signal pins on its **East** edge facing the central channel.
   - **Top-Right (`u_dmem_sram.u_sram.u_macro`, Orientation `FN`)** at `X = 775.220 um`: Horizontally mirrored (`FN`) so its signal pins on the **West** edge face directly across the **`230.440 um` central routing corridor**.
   - **Outer Tapcell Margins (`>= 34.76 um`):** Replaced `run_p5_1`'s `9.76 um` tap-less outer strips, guaranteeing continuous power/substrate ties.
2. **Power Distribution Network (`met4` & `met5` Mesh):**
   - **6 horizontal straps (`met5`)** and **8 vertical straps (`met4`)** form a symmetric `153.18 x 153.60 um` grid across the entire `1320 x 920 um` die, bridging both SRAM power rings (`vccd1`/`vssd1`) and standard-cell rows (`3.10 mV` worst `vccd1` IR drop, `3.06 mV` worst `vssd1` IR drop).
3. **Standard-Cell Logic & Signal Routing (`met1`–`met5`):**
   - The lower core bay (`1260 x 430 um`) houses `u_core`, `u_intercon`, `u_clint`, and `wb_sram_adapter`, climbing cleanly through the central vertical channel (`955,592 um` total wirelength, `149,992` vias, **`0` TritonRoute DRC violations**).
4. **Perimeter Pin Placement (`#N` Top & `#S` Bottom):**
   - **Bottom Edge (`#S`):** Wishbone diagnostic ports (`ext_wb_*`) and retirement trace buses (`retire_*`).
   - **Top Edge (`#N`):** Scalar control/clock/IRQ ports (`clk`, `rst_n`, `ext_irq_i`, `timer_irq_o`).

#### View B — Base Silicon, Tapcell/Decap Grid & Unobstructed Floorplan Rows
![Standard-Cell Base Layer and Tap/Decap Grid View of rv32i_soc_top](images/gds_base_tapgrid.jpg)

This base-layer view shows all **`108,699` physical cells** (`39,600` decaps, `13,185` welltaps, `20,614` diodes, `21,473` fills, `13,827` logic/non-physical cells) filling **every single open standard-cell row**—the bottom bay, central `230.440 um` corridor, and both left/right outer margins beside the SRAMs—with clean `10 um` macro halos and `0` floating wells (`13,969 = 13,969` LVS net equality).

---

### 3.2 Final `run_p5_5` Signoff Scorecard & Conclusion

| Metric / Signoff Check | `run_p5_5` Measured Result | Verdict |
| :--- | :--- | :--- |
| **Die / Core Footprint** | `1320.0 x 920.0 um` (`1.2144 mm^2`), Core `1,120,829.96 um^2`, `OpenDP_Util = 21.7%` | **PASS** |
| **GDSII / Final Deliverables** | [`rv32i_soc_top.gds`](../tapeout/run_p5_5/results/final/gds/rv32i_soc_top.gds) (`66,657,978 B`), `.nl.v`, `.v`, `.spice`, `.def`, `.mag`, `.lib`, `.sdc`, MC `.sdf`/`.spef` | **PASS** |
| **Netgen LVS** | `13,969 = 13,969` nets, `17,298 = 17,298` devices (`Circuits match uniquely.`) | **PASS (`0` errors)** |
| **TritonRoute DRT DRC** | `0` total (`Short=0, MetSpc=0, OffGrid=0, MinHole=0, Other=0`) | **PASS (`0` errors)** |
| **OpenLane 4-Corner STA (`46.0 ns`)** | `wns = 0.00 / tns = 0.00` on `31-min` (`+1.68` / `+0.15`), `33-max` (`+1.07` / `+0.14`), `35-nom` (`+1.34` / `+0.15`), `36-rcx_sta` (`+12.28` / `+0.34`) | **PASS (`>= +1.07 ns` SS margin)** |
| **Standalone 3-Corner OpenSTA `3.1.0`** | SS Setup WNS `+0.893 ns` (`MET`), FF Hold WNS `+0.175 ns` (`MET`), **Est. SS Fmax = `22.17 MHz`** (`min period = 45.107 ns`) | **PASS** *(TT SRAM `.lib` proxy)* |
| **PDN & Static IR Drop (`37-irdrop.log`)** | All `vccd1` (`17,911` nodes) & `vssd1` (`17,964` nodes) stripes connected; worst IR drop `3.10 mV` / `3.06 mV` | **PASS** *(checkerboard VSRC)* |
| **Post-Edit Phase 4 Regression** | `7/7` Icarus suites, `11/11` Spike lockstep, `76/76` RISCOF, `97.20%` (`764/786`) Verilator coverage | **PASS** |
| **Documented Non-Blocking Warnings** | `11` `met1` side-area antennas (`44-antenna_violators.rpt`), `32` `max_slew` / `30` `max_cap` on OpenRAM `.lib` macro pins (`0` on stdcells), `12` constant-tied unconstrained endpoints, `767` abstract-LEF Magic DRC counts (`741` `nwell.4` + `26` SRAM-internal `met3.3d`, **`0` top-level `met3.3d`**) | **DOCUMENTED** | 

> **Engineering Conclusion:** `run_p5_5` is **LVS-clean (`0` errors), routing-DRC-clean (`0` violations), timing-closed across all corners (`22.17 MHz` Est. SS Fmax, `>= 1.07 ns` OpenLane setup margin & `>= 0.14 ns` hold margin)**, and functionally re-verified across simulation, Spike lockstep, RISCOF (`76/76`), and Verilator coverage (`97.20%`) on the final synthesis RTL.

---

## 4. Reusable Methodology for Future RTL-to-GDSII Projects

See [`ERRORS_AND_SOLUTIONS_PLAYBOOK.md`](ERRORS_AND_SOLUTIONS_PLAYBOOK.md#4-reusable-gate-0--gate-4-methodology-sop) for the full Gate 0 → Gate 4 checklist, floorplan tapcell margin formula, Yosys dry-run checks, and closed-loop post-edit verification rules.
