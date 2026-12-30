# `rv32i_soc_top` — 5-Stage `RV32IZicsr` RISC-V SoC (RTL-to-GDSII on SkyWater 130nm)

[![ISA](https://img.shields.io/badge/ISA-RV32IZicsr%20(M--mode)-blue.svg)](#1-architecture--memory-map)
[![Process](https://img.shields.io/badge/PDK-SkyWater%20130nm%20(sky130A)-0f766e.svg)](#3-gdsii-silicon-layout-walkthrough)
[![Flow](https://img.shields.io/badge/EDA-OpenLane%201.0.2-6d28d9.svg)](#5-quickstart-simulate--rerun)
[![RISCOF](https://img.shields.io/badge/RISCOF-76%2F76%20PASS-16a34a.svg)](#2-verification--silicon-signoff-scorecard)
[![Spike Lockstep](https://img.shields.io/badge/Spike%20Lockstep-11%2F11%20Bit--Exact-16a34a.svg)](#2-verification--silicon-signoff-scorecard)
[![Coverage](https://img.shields.io/badge/Verilator%20Line%20Cov-97.20%25-16a34a.svg)](#2-verification--silicon-signoff-scorecard)
[![LVS](https://img.shields.io/badge/Netgen%20LVS-0%20Errors%20(13%2C969%20nets)-16a34a.svg)](#2-verification--silicon-signoff-scorecard)
[![DRT DRC](https://img.shields.io/badge/TritonRoute%20DRC-0%20Violations-16a34a.svg)](#2-verification--silicon-signoff-scorecard)
[![STA](https://img.shields.io/badge/Multi--Corner%20STA-WNS%200.00%20ns%20%40%2046%20ns-16a34a.svg)](#2-2-multi-corner-pvtrc-timing--power-signoff-run_p5_5)

**`rv32i_soc_top`** (`rv32i_core`) is a complete, silicon-targeted **5-stage in-order RISC-V `RV32IZicsr` System-on-Chip** implemented in synthesizable Verilog, verified bit-for-bit against official RISC-V golden models (**Spike** and **RISCOF `riscv-arch-test`**), and taken through full **RTL-to-GDSII physical implementation** on **SkyWater 130nm (`sky130A`)** with dual **1 KB 1RW+1R OpenRAM hard macros** using **OpenLane `1.0.2`**.

Every RTL module, verification harness, OpenLane configuration, reproduction script, and final `run_p5_5` tapeout artifact (**GDSII, DEF, MAG, SPEF, multi-corner SDF, gate-level Verilog, LVS SPICE, Liberty, SDC, and signoff reports**) is packaged in this repository.

---

## Key Engineering Highlights

- **Full-Stack Silicon Execution:** Taken from blank RTL (`alu.v`..`rv32i_soc_top.v`) through self-checking unit tests, randomized hazard fuzzing, Spike instruction-by-instruction lockstep verification, RISCOF architectural compliance (`76/76`), Verilator RTL coverage (`97.20%`), and physical P&R signoff (`1320 x 920 um` die, `108,699` physical cells, `0` LVS errors, `0` routing DRCs).
- **Hard-Macro Silicon Realism:** Models and integrates two real dual-port **`sky130_sram_1kbyte_1rw1r_32x256_8`** OpenRAM macros (`u_imem_sram` + `u_dmem_sram`), including 1-cycle synchronous fetch skid buffering (`pipe_if_id`), Wishbone B4 bus-error termination, and falling-edge OpenRAM half-cycle timing closure (`46.0 ns` period / `21.74 MHz`, `Est. SS Fmax = 22.17 MHz`).
- **Closed-Loop Signoff Discipline:** After modifying `regfile.v` (`rf_flat` + `genvar`) and `pipe_{id_ex,ex_mem,mem_wb}.v` in Phase 5 Gate 1 for Yosys `0.64+26` synthesis compatibility, the **entire Phase 1–4 regression** (`7/7` Icarus, `11/11` Spike lockstep, `76/76` RISCOF, `97.20%` Verilator coverage) was re-executed on the final synthesis RTL.

--- 

## 1. Architecture & Memory Map

```mermaid
flowchart LR
    subgraph Core["rv32i_core (5-Stage RV32IZicsr Pipeline)"]
        IF["IF: PC + Skid"] --> ID["ID: Decode + RegFile (x1..x31) + Hazard"]
        ID --> EX["EX: ALU + Branch + Forwarding"]
        EX --> MEM["MEM: LSU + CSR + Trap"]
        MEM --> WB["WB: Commit + Retire + IRQ"]
    end

    IF -- "Port 1 (clk1, addr1 -> dout1)" --> IMEM["u_imem_sram<br/>(1KB 1RW+1R OpenRAM)"]
    MEM -- "Wishbone B4 Master" --> WBX["wb_intercon<br/>(Crossbar + Error Guard)"]
    WBX -- "0x0000_0000..03FF (S0 Port 0)" --> IMEM
    WBX -- "0x0001_0000..03FF (S1)" --> DMEM["u_dmem_sram<br/>(wb_sram_adapter + 1KB OpenRAM)"]
    WBX -- "0xF000_0000..000F (S2)" --> CLINT["u_clint<br/>(mtime / mtimecmp)"]
    WBX -. "S2 Diagnostic Tap" .-> EXT["ext_wb_* Ports"]
    CLINT -- "timer_irq_o" --> WB
```

| Subsystem | Module / Instance | Address Range / Specs | Role & Design Notes |
| :--- | :--- | :--- | :--- |
| **CPU Core** | [`rtl/rv32i_core.v`](rtl/rv32i_core.v) (`u_core`) | `RV32IZicsr`, M-mode, 9 CSRs | 5-stage `IF -> ID -> EX -> MEM -> WB` pipeline; `EX/MEM > MEM/WB` forwarding (`mem_fwd_data`); load-use & CSR interlocks; stage-precise traps; `retire_*` probe |
| **Instruction SRAM** | [`rtl/sram_openram_1kb.v`](rtl/sram_openram_1kb.v) (`u_imem_sram.u_macro`) | `0x0000_0000 - 0x0000_03FF` (`1 KB`) | `sky130_sram_1kbyte_1rw1r_32x256_8`; Port 1 dedicated to single-cycle instruction fetch; Port 0 mapped to Wishbone Slave 0 |
| **Data SRAM** | [`rtl/wb_sram_adapter.v`](rtl/wb_sram_adapter.v) (`u_dmem_sram.u_sram.u_macro`) | `0x0001_0000 - 0x0001_03FF` (`1 KB`) | Wishbone Slave 1 for `LB/LH/LW/LBU/LHU/SB/SH/SW`; misaligned stores/loads gated before SRAM write (`Rule F3`); Port 1 tied idle (`csb1 = 1'b1`) |
| **Wishbone Crossbar** | [`rtl/wb_intercon.v`](rtl/wb_intercon.v) (`u_intercon`) | Wishbone B4 | Routes CPU master to S0/S1/S2; asserts synchronous `m_wb_err_o` on unmapped addresses to trigger `mcause = 5/7` instead of bus hang |
| **CLINT Timer** | [`rtl/clint.v`](rtl/clint.v) (`u_clint`) | `0xF000_0000 - 0xF000_000F` (`16 B`) | Memory-mapped 64-bit `mtime` and `mtimecmp` generating `timer_irq_o` (`mcause = 0x8000_0007`) |

> **Phase 4 Reset Vector Parameterization:** `rv32i_soc_top` keeps `RESET_PC = 32'h0000_0000` for Phases 1–3 and tapeout. Phase 4 harnesses ([`tb/tb_lockstep.v`](tb/tb_lockstep.v), [`tb/tb_arch_test.v`](tb/tb_arch_test.v), and Verilator coverage) instantiate `rv32i_core #(.RESET_PC(32'h8000_0000))` to avoid Spike's `0x0000..0x1FFF` BootROM/DebugROM and align directly with `sail_cSim`.

---

## 2. Verification & Silicon Signoff Scorecard

### 2.1 Functional, Architectural & Physical Summary

| Domain | Check / Tool | Verified Result | Reference Artifact |
| :--- | :--- | :--- | :--- |
| **Unit, Hazard & Fuzzer Sim** | Icarus Verilog (`sim/run_sim.bat` & `sim/run_sim.sh`) | **7/7 suites PASS** (`0` errors, `0` `-Wall` warnings; `tb_datapath` `17/17`, `tb_memory` `15/15`, `tb_traps` `20/20`, `tb_hazards` `7/7`, `tb_fuzzer` `11,649` cycles / `5,738` retired / `244` traps) | [`sim/run_sim.bat`](sim/run_sim.bat) |
| **ISA Lockstep** | `scripts/lockstep_compare.py --run-spike` | **11/11 deterministic C/ASM programs bit-exact vs Spike** (`12/12` self-checked; `10_clint_timer_irq` excluded from Spike oracle per **L7**) | [`scripts/lockstep_compare.py`](scripts/lockstep_compare.py) |
| **Architectural Compliance** | RISCOF `riscv-arch-test` (`--with-ref auto`, Spike ref) | **76/76 bit-exact matches** (`rv32i_m/I`: `38/38`, `rv32i_m/hints`: `22/22`, `rv32i_m/privilege`: `16/16`) | [`arch_test/run_arch_tests.py`](arch_test/run_arch_tests.py) |
| **RTL Line Coverage** | Verilator `5.052` (`scripts/run_coverage.sh`) | **97.20% (`764 / 786` lines)** across RTL (`regfile.v`, `pipe_id_ex.v`, `pipe_ex_mem.v`, `pipe_mem_wb.v` = `100.00%`; `84.00%` `666/792` point-annotated summary) | [`scripts/run_coverage.sh`](scripts/run_coverage.sh) |
| **Die & Utilization** | OpenLane `1.0.2` (`run_p5_5`) | **`1320.0 x 920.0 um` (`1.2144 mm^2`)**, Core `1,120,829.96 um^2`, `OpenDP_Util = 21.7%`, `13,006` synth cells (`435` DFF), `108,699` total physical cells | [`tapeout/run_p5_5/reports/metrics.csv`](tapeout/run_p5_5/reports/metrics.csv) |
| **Routing & Geometry** | TritonRoute DRT (`28-detailed.log` / `metrics.csv`) | **0 violations** (`Short=0, MetSpc=0, OffGrid=0, MinHole=0, Other=0`), `955,592 um` wirelength, `149,992` vias, `HPWL = 701,323,479.0` | [`tapeout/run_p5_5/logs/routing/28-detailed.log`](tapeout/run_p5_5/logs/routing/28-detailed.log) |
| **Netgen LVS** | Netgen (`42-rv32i_soc_top.lef.lvs.log`) | **0 errors** — `13,969 = 13,969` nets & `17,298 = 17,298` devices (`Circuits match uniquely.`) | [`tapeout/run_p5_5/reports/signoff/42-rv32i_soc_top.lvs.rpt`](tapeout/run_p5_5/reports/signoff/42-rv32i_soc_top.lvs.rpt) |
| **Static IR Drop** | OpenROAD PSM (`37-irdrop.log`) | **100% PDN stripes connected** (`17,911` `vccd1`, `17,964` `vssd1` nodes); worst drop `3.10 mV` (`vccd1`), `3.06 mV` (`vssd1`) *(checkerboard VSRC)* | [`tapeout/run_p5_5/logs/signoff/37-irdrop.log`](tapeout/run_p5_5/logs/signoff/37-irdrop.log) |
| **Timing Closure (STA)** | OpenLane `46.0 ns` (`21.74 MHz`) + OpenSTA `3.1.0` | **`WNS = 0.00 ns / TNS = 0.00 ns` across all 9 PVT+RC corners**; standalone 3-corner SS setup `+0.893 ns` (`Est. SS Fmax = 22.17 MHz`), FF hold `+0.175 ns` | [`tapeout/run_p5_5/reports/signoff/36-rcx_sta.summary.rpt`](tapeout/run_p5_5/reports/signoff/36-rcx_sta.summary.rpt) |

### 2.2 Multi-Corner PVT+RC Timing & Power Signoff (`run_p5_5`)

Target clock period is **`46.0 ns` (`21.74 MHz`)** because Sky130 `sky130_sram_1kbyte_1rw1r_32x256_8` launches `dout1` on `falling_edge(clk)`, making `u_imem_sram -> decode -> DFF` a **half-cycle (`T/2 = 23.0 ns`)** critical path (`34.29 ns` absolute endpoint arrival in `metrics.csv`, `u_imem_sram.u_macro -> _23633_`).

| STA Stage / Parasitic Corner | Setup Worst Slack (`FF` / `TT` / `SS`) | Hold Worst Slack (`FF` / `TT` / `SS`) | WNS / TNS |
| :--- | :--- | :--- | :--- |
| **`31-min` (Min-RC)** | `+16.85 ns` / `+12.50 ns` / **`+1.68 ns`** | **`+0.15 ns`** / `+0.34 ns` / `+0.84 ns` | `0.00` / `0.00` |
| **`33-max` (Max-RC)** | `+16.54 ns` / `+12.08 ns` / **`+1.07 ns`** | **`+0.14 ns`** / `+0.33 ns` / `+0.85 ns` | `0.00` / `0.00` |
| **`35-nom` (Nom-RC)** | `+16.69 ns` / `+12.28 ns` / **`+1.34 ns`** | **`+0.15 ns`** / `+0.34 ns` / `+0.84 ns` | `0.00` / `0.00` |
| **`36-rcx_sta` (Typical TT RCX)** | `—` / **`+12.28 ns`** / `—` | `—` / **`+0.34 ns`** / `—` | `0.00` / `0.00` |
| **Standalone `sta_multicorner.tcl` (OpenSTA 3.1.0)** | `—` / `—` / **`+0.893 ns`** *(Est. SS Fmax: `22.17 MHz`)* | **`+0.175 ns`** / `—` / `—` | `0.00` / `0.00` |

- **Clock Skew (`36-rcx_sta.skew.rpt`):** `-0.38 ns` at Typical corner (`-0.61` / `-0.65` / `-0.68 ns` across min/nom/max).
- **Power (`36-rcx_sta.power.rpt` & multi-corner logs):** Typical (`tt_025C_1v80`) **`13.8 mW`** (`7.26 mW` internal, `6.46 mW` switching, `38.2 uW` leakage; Sequential `3.17 mW` / Combinational `10.6 mW`); Slow (`SS`) `11.4-11.6 mW`; Fast (`FF`) `15.1-16.0 mW` *(note: PDK macro `.lib` reports `0.00` macro power)*.

---

## 3. GDSII Silicon Layout Walkthrough

### Routed Metal Stack & Macro Floorplan (`run_p5_5` GDSII)
![Routed Metal Stack and Floorplan View of rv32i_soc_top](docs/images/gds_routed_overview.jpg)

1. **Inward-Facing Dual OpenRAM Macros (`Y = 460.000..857.500 um`):**
   - **Top-Left (`u_imem_sram.u_macro`, `N`)** at `X = 65.000 um` (`479.78 x 397.50 um`) with signal pins facing **East**.
   - **Top-Right (`u_dmem_sram.u_sram.u_macro`, `FN`)** at `X = 775.220 um`, mirrored so its signal pins face **West** across a **`230.440 um` central routing corridor**.
   - **Outer Tapcell Margins:** Leaving `>= 34.76 um` between core boundaries and macro halos (`FP_TAPCELL_DIST = 10`) eliminated `run_p5_1`'s `9.76 um` tap-less strip that previously caused `1,960` LVS floating-`VPB` errors.
2. **PDN Grid (`met4` / `met5`):** `6` horizontal `met5` straps and `8` vertical `met4` straps (`153.18 x 153.60 um` pitch) unify stdcell rows and both macro power rings (`3.10 mV` worst `vccd1` drop).
3. **Standard-Cell Bay & Signal Routing:** The `1260 x 430 um` lower core bay houses `rv32i_core`, `wb_intercon`, `clint`, and `wb_sram_adapter`, routing `met1-met5` cleanly into the central corridor (`0` TritonRoute DRCs).
4. **Perimeter Pin Placement ([`openlane/pin_order.cfg`](openlane/pin_order.cfg)):** `#N` holds scalar control/clock/IRQ pins; `#S` fans out `ext_wb_*` and `retire_*` probe buses cleanly along the bottom edge.

### Base Silicon, Tapcell & Decap Grid
![Standard-Cell Base Layer and Tap/Decap Grid View of rv32i_soc_top](docs/images/gds_base_tapgrid.jpg)

All **`108,699` physical cells** (`39,600` decaps, `13,185` welltaps, `20,614` diodes, `21,473` fills, `13,827` logic/non-physical cells) populate every valid standard-cell row—the lower core bay, central channel, and left/right outer margins—with clean `10 um` macro halos and `100%` `nwell`/`VPB` substrate continuity.

---

## 4. 10-Second Repository Map

| What You Need | Location | Notes |
| :--- | :--- | :--- |
| **Synthesizable SoC & Core RTL** | [`rtl/`](rtl/) | Top: [`rtl/rv32i_soc_top.v`](rtl/rv32i_soc_top.v), Core: [`rtl/rv32i_core.v`](rtl/rv32i_core.v), SRAM model: [`rtl/sram_openram_1kb.v`](rtl/sram_openram_1kb.v) |
| **Verilog Testbenches & Coverage** | [`tb/`](tb/) | Unit (`tb_alu`, `tb_regfile`, `tb_datapath`, `tb_memory`, `tb_traps`), `tb_hazards`, `tb_fuzzer`, `tb_lockstep`, `tb_arch_test`, `cov_monitor`, `sim_main_cov.cpp` |
| **One-Command RTL Regression** | [`sim/run_sim.bat`](sim/run_sim.bat) / [`sim/run_sim.sh`](sim/run_sim.sh) | Compiles & runs all 7 Icarus suites with `-Wall`; deterministic seed in [`sim/FUZZER_SEED.txt`](sim/FUZZER_SEED.txt) |
| **Bare-Metal C/ASM Firmware** | [`sw/`](sw/) & [`sw/build/`](sw/build/) | 12 benchmarks (`01_alu_ops.c`..`12_softmath_test.c`), `crt0.S`, `link.ld`, `Makefile`, prebuilt `.elf`/`.imem.hex`/`.dmem.hex`/`.dis` |
| **OpenLane 1.0.2 Physical Configs** | [`openlane/`](openlane/) | [`config.tcl`](openlane/config.tcl), [`macro_placement.cfg`](openlane/floorplan/macro_placement.cfg), [`rv32i_soc_top.sdc`](openlane/constraints/rv32i_soc_top.sdc), [`pin_order.cfg`](openlane/pin_order.cfg), [`sta_multicorner.tcl`](openlane/scripts/sta_multicorner.tcl) |
| **Verification & ASIC Rerun Scripts** | [`scripts/`](scripts/) | [`lockstep_compare.py`](scripts/lockstep_compare.py), [`run_phase4_linux.sh`](scripts/run_phase4_linux.sh), [`run_coverage.sh`](scripts/run_coverage.sh), [`phase5_gate0_check.sh`](scripts/phase5_gate0_check.sh), [`phase5_synth_check.sh`](scripts/phase5_synth_check.sh), [`run_phase5_linux.sh`](scripts/run_phase5_linux.sh) |
| **RISCOF Compliance Harness** | [`arch_test/`](arch_test/) | [`setup_nielit_linux.sh`](arch_test/setup_nielit_linux.sh), [`run_arch_tests.py`](arch_test/run_arch_tests.py), `rv32i_rtl` plugin |
| **Final Tapeout GDSII & Signoff** | [`tapeout/run_p5_5/`](tapeout/run_p5_5/) | [`results/final/gds/rv32i_soc_top.gds`](tapeout/run_p5_5/results/final/gds/rv32i_soc_top.gds), `.def`, `.mag`, `.spef`, `.sdf`, `.nl.v`, `.v`, `.spice`, `.lib`, `.sdc`, signoff logs/reports |
| **Manuals, Playbook & Audits** | [`docs/`](docs/) & [`step0_review/`](step0_review/) | [`PROJECT_COMPLETE_MANUAL.md`](docs/PROJECT_COMPLETE_MANUAL.md), [`ERRORS_AND_SOLUTIONS_PLAYBOOK.md`](docs/ERRORS_AND_SOLUTIONS_PLAYBOOK.md), [`adversarial_findings.md`](step0_review/adversarial_findings.md) |

---

## 5. Quickstart: Simulate & Rerun

### 5.1 Windows — Local RTL Simulation (`7/7` Suites)
Prerequisites: **Icarus Verilog** (`iverilog`, `vvp`) on `PATH`.
```bat
cd sim
run_sim.bat
```

### 5.2 Linux — RTL Simulation & Phase 4 Verification (Lockstep, RISCOF, Coverage)
Prerequisites: `iverilog`, `vvp`, `python3`, a RISC-V bare-metal GCC with `rv32i*/ilp32` multilib, and (for full Phase 4) `spike`, `riscof`, `verilator`, `verilator_coverage`.

```bash
# 1. Core 7-suite RTL regression
bash sim/run_sim.sh

# 2. Full Phase 4 pipeline (builds sw/, runs Spike lockstep, clones & runs RISCOF, measures Verilator coverage)
bash scripts/run_phase4_linux.sh
```
Or run individual stages modularly (see [`docs/nielit_phase4_runbook.md`](docs/nielit_phase4_runbook.md)):
```bash
make -C sw clean all
python3 scripts/lockstep_compare.py --run-spike
bash arch_test/setup_nielit_linux.sh && python3 arch_test/run_arch_tests.py --with-ref auto
bash scripts/run_coverage.sh
```

### 5.3 Linux — Phase 5 RTL-to-GDSII Full Rerun (`OpenLane 1.0.2` + `sky130A`)
Prerequisites: **OpenLane `1.0.2`** (`openlane` proot wrapper or `flow.tcl`), **`sky130A` PDK** (`~/.volare` or `$PDK_ROOT`), `yosys`, `python3`, and optional `sta` (`OpenSTA`) for Stage 5.

```bash
# Gate 0 only: probe PDK paths, OpenRAM macro ports & 0.005 um (5 nm) manufacturing grid
bash scripts/run_phase5_linux.sh --gate0-only

# Gate 1 only: Yosys synthesis dry-run (verifies 2 SRAM blackboxes, 0 latches, stdcell area)
bash scripts/run_phase5_linux.sh --gate1-only

# Full RTL-to-GDSII P&R + standalone 3-corner OpenSTA signoff
bash scripts/run_phase5_linux.sh --tag run_p5_repro
```

To re-run standalone 3-corner STA directly on the packaged `run_p5_5` signoff deliverables:
```bash
PDK_ROOT=~/.volare CLOCK_PERIOD=46.0 \
  NETLIST_V=tapeout/run_p5_5/results/final/verilog/gl/rv32i_soc_top.nl.v \
  SPEF_FILE=tapeout/run_p5_5/results/final/spef/rv32i_soc_top.spef \
  sta -exit openlane/scripts/sta_multicorner.tcl
```

---

## 6. Tapeout Deliverables & Methodology

- **Tapeout Guide:** See [`tapeout/README.md`](tapeout/README.md) for a file-by-file breakdown of `tapeout/run_p5_5/results/final/` (GDSII, DEF, MAG, Liberty, SDC, multi-corner SDF/SPEF, LVS SPICE, gate-level Verilog) and how `run_p5_5` improved over `run_p5_4`.
- **Gate 0–4 Methodology & Error Playbook:** See [`docs/ERRORS_AND_SOLUTIONS_PLAYBOOK.md`](docs/ERRORS_AND_SOLUTIONS_PLAYBOOK.md) for every Phase 1–5 bug, NIELIT environment workaround, Yosys synthesis fix, and OpenLane `run_p5_1 -> run_p5_5` root-cause resolution, plus the reusable **Gate 0 -> Gate 4** ASIC signoff checklist.
- **Complete Technical Manual:** See [`docs/PROJECT_COMPLETE_MANUAL.md`](docs/PROJECT_COMPLETE_MANUAL.md).

---

## 7. Explicit Design Scope & Signoff Caveats

- **ISA & Privilege Scope (`L4`–`L7`):** Machine-mode (`M-mode`) `RV32IZicsr` only (no `S-mode`, PMP, `M`, or `C` extensions); static always-not-taken branch prediction (2-cycle EX flush penalty); conservative ID stall on back-to-back CSR hazards (`Rule F1`); `ext_irq_i` is stubbed without a PLIC (`Rule F4`); `10_clint_timer_irq.S` is self-checked rather than Spike-compared (`0xF000_0000` vs Spike `0x0200_0000`).
- **Antenna Report (`11` `met1` Pin/Net Violations):** [`44-antenna_violators.rpt`](tapeout/run_p5_5/reports/signoff/44-antenna_violators.rpt) lists 11 `met1` partial side-area antenna flags (ratio `1.05x–2.20x` over `400.0` limit, worst `net409 / _11773_/A = 880.27`), while global/detailed diode insertion reduced top-level routing DRCs to `0`.
- **SRAM Macro `.lib` Constraints & Slew/Cap:** `.volare` ships `sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib` only (no native SS/FF SRAM `.lib`), so multi-corner STA uses the TT SRAM `.lib` as macro proxy. [`36-rcx_sta.checks.rpt`](tapeout/run_p5_5/reports/signoff/36-rcx_sta.checks.rpt) shows `32` `max_slew` and `30` `max_cap` violations—**100% (`62/62`) on OpenRAM macro pins** (`0` standard-cell violations)—and `12` unconstrained endpoints from constant-tied `ext_wb_adr_o[1:0]`, `u_imem_sram.u_macro/csb1`, and `u_dmem_sram.u_sram.u_macro/{csb1,addr1[7:0]}`.
- **Magic Abstract-LEF DRC (`767` Raw / `0` Top-Level Routing):** Under `MAGIC_DRC_USE_GDS=0` (matching OpenLane `test_sram_macro` to prevent Step 40 Magic GDS internal bitcell OOM), [`drc.rpt`](tapeout/run_p5_5/reports/signoff/drc.rpt) records `741` abstract-LEF `nwell.4` well-tap false-positives and `26` `met3.3d` entries **100% inside the PDK SRAM macro bounding boxes** (`X = 65..544.78` and `775.22..1255.00`), leaving **`0` top-level `met3.3d` violations** and **`0` TritonRoute DRC violations**.
- **Repository Packaging:** To keep the Git repository cleanly cloneable under GitHub size limits (`~387 MiB`), transient `tmp/`, duplicate intermediate `results/`, and the nested `arch_test/riscv-arch-test/` `.git` clone are excluded (recreated cleanly by `arch_test/setup_nielit_linux.sh` and `scripts/run_phase5_linux.sh`), while **all 22 `run_p5_5/results/final/` tapeout files** and key signoff reports/logs are committed directly.
 
