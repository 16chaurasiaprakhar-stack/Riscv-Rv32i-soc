# Step 0 Adversarial RTL Review Findings (`rv32i_core`)

**Reviewer**: `@adv-reviewer` (independent adversarial pass over `rtl/*.v` and `step0_review/diffs.md`)
**Scope**: Stall / flush / Wishbone / `mepc` / retirement interactions (items a–e), sibling bypass path audit (Item 2), Wishbone unmapped bus error audit (Item 1), and verification of all RTL fixes against `sim/run_sim.bat` `[1/7]`–`[7/7]`.

---

## Executive Summary

| Item | Topic | Verdict | Key Finding |
| :--- | :--- | :---: | :--- |
| **(a)** | EX branch redirect vs. simultaneous `mem_stall` | **PASS** | `mem_stall_i` strictly outranks `redirect` in `hazard_unit`; neither partially applies, `pipe_if_id` preserves `hold_inst`, and redirect executes cleanly on the `dmem_ack_i` cycle. |
| **(b)** | Wishbone / IF re-issue before `wb_ack_o` | **PASS** | IF uses a dedicated non-Wishbone SRAM port (`Port 1`); LSU/MEM freezes under `mem_stall`, slaves gate `active` with `!wb_ack_o`, and `!trap_flush_all` + `flush_mem_wb` prevent mid-transaction aborts. |
| **(c)** | `mem_stall` freeze vs. drain & `pipe_id_ex` capture | **PASS** | `IF..MEM` freeze while `MEM/WB` flushes to NOP; `pipe_id_ex` captures `fwd_rs1_data`/`fwd_rs2_data` before `WB` clears; `load_use_hazard` blocks `LW` consumers from entering EX while `LW` is in MEM. |
| **(d)** | Timer-interrupt `mepc` on taken branch / JAL / JALR | **PASS** | `ex_next_pc -> mem_next_pc -> wb_next_pc -> commit_trap_pc` carries the resolved target (including forwarded `JALR`), and `commit_sync_trap = 0` lets `JAL`/`JALR` write `rd = pc+4` before jumping to `mtvec`. |
| **(e)** | `retire_valid_o` during stall & flush bubbles | **PASS** | `retire_valid_o = wb_valid && !wb_trap_valid`; all 7 stall/flush cases explicitly clear `valid_o <= 1'b0` in `pipe_*` and propagate `0` to `wb_valid`. |
| **Extra #1** | `FWD_EX` forwarding on `WB_SRC_CSR` / `WB_SRC_PC4` | **FAIL (pre-fix) -> PASS (fixed `#23`, verified `#25`/`#35`)** | **Pre-patch bug**: `rv32i_core.v` unconditionally forwarded `mem_alu_result` on `FWD_EX` instead of `mem_csr_rdata` (`WB_SRC_CSR`). **Fixed** via `mem_fwd_data` mux (`rtl/rv32i_core.v:134, 483-501`) and verified in `tb_hazards` T4 & `tb_fuzzer`. |
| **Item 2** | Sibling bypass paths (`FWD_MEM` & `regfile` WB bypass) | **PASS** | Both `FWD_MEM` (`rtl/rv32i_core.v:490, 498`) and `regfile.v` async bypass (`rtl/rv32i_core.v:368`; `rtl/regfile.v:22-28`) read the post-`wb_src` muxed `wb_data` (`rtl/rv32i_core.v:675-682`). Verified in `tb_hazards` T6 (`#35`). |
| **Item 1 (Extra #2)** | Unmapped Wishbone address -> `m_wb_err_o` / `dmem_err_i` bus error trap | **FAIL (pre-fix) -> PASS (fixed `#33`, verified `#34`/`#35`)** | **Pre-patch bug**: `wb_intercon.v` hung `mem_stall = 1` indefinitely outside `s0`/`s1`/`s2`. **Fixed** via tightened 1KB/16B decode, `m_wb_err_o`, `!dmem_err_i` stall release, and `TRAP_LOAD/STORE_ACCESS_FAULT` (`5`/`7`) with misalignment priority; verified in `tb_hazards` T5 & `tb_fuzzer`. |

*(Note: `step0_review/diffs.md` was generated at `#24` prior to Item 1 (`#33`); citations below reference both the current final `rtl/*.v` line numbers and the `#24` `diffs.md` lines where applicable.)*

---

## Detailed Analysis: Items (a)–(e)

### (a) Branch/Jump Resolution in EX Simultaneous with `mem_stall` — **PASS**

#### Signal Priority & Mutual Exclusion
In `rtl/hazard_unit.v:53-86` (`step0_review/diffs.md:444-470`), hazard control uses a single mutually exclusive `if / else if` priority chain:
1. `trap_flush_i` (`rtl/hazard_unit.v:63-68`)
2. `mem_stall_i` (`rtl/hazard_unit.v:69-75`) — **strictly higher priority than `redirect`**
3. `redirect = branch_taken_i || jal_i || jalr_i` (`rtl/hazard_unit.v:51, 76-79`)
4. `load_use_hazard || csr_hazard` (`rtl/hazard_unit.v:80-85`)

Because `mem_stall_i` and `redirect` are in an `else if` chain, they **cannot partially apply** on the same clock edge.

#### Behavior on the Collision Cycle ($T$) and Ack Cycle ($T+1$)
Assume at cycle $T$:
- **MEM** holds an aligned `LW` or `SW` (`mem_valid = 1`, `dmem_re_o || dmem_we_o = 1`, `dmem_ack_i = 0`, `dmem_err_i = 0`), asserting `mem_stall = 1` (`rtl/rv32i_core.v:584-602`; `diffs.md:736-745`).
- **EX** holds a taken branch (`safe_branch_taken = 1`), `JAL` (`safe_jal = 1`), or `JALR` (`safe_jalr = 1`), asserting `redirect = 1` (`rtl/rv32i_core.v:153-155`; `rtl/hazard_unit.v:51`).
- **WB** has no trap/mret (`trap_flush_all = 0`).

Trace across cycle $T \to T+1 \to T+2$:
1. **Cycle $T$ (`mem_stall = 1`, `redirect = 1`):**
   - `hazard_unit` selects `mem_stall_i`: `stall_pc_o = 1`, `stall_if_id_o = 1`, `stall_id_ex_o = 1`, `stall_ex_mem_o = 1`, `flush_mem_wb_o = 1`, while `flush_if_id_o = 0`, `flush_id_ex_o = 0` (`rtl/hazard_unit.v:69-75`).
   - `pc_reg` freezes (`!stall_pc || trap_flush_all` is `0` in `rtl/rv32i_core.v:313`) — it does **not** jump prematurely while `MEM` is stalled.
   - `pipe_if_id` (`rtl/pipe_if_id.v:33-37, 45`; `diffs.md:318-322, 330`): sees `flush_i = 0`, `stall_i = 1`. On the first stall cycle (`!hold_valid`), it latches `hold_valid <= 1'b1` and `hold_inst <= inst_i` (saving the ID instruction before synchronous `u_imem_sram` Port 1 updates `dout1` to `mem[pc_reg]` at the posedge). `pc_o` and `valid_o` remain untouched. (If `valid_o` was `0`, `inst_o` remains `NOP` via `assign inst_o = (!valid_o) ? NOP : ...`.)
   - `pipe_id_ex` (`rtl/pipe_id_ex.v:113-115`; `diffs.md:382-384`): sees `flush_i = 0`, `stall_i = 1`. The branch/jump stays in EX with all control/PC/imm fields frozen, while `rs1_data_o <= fwd_rs1_data_i` and `rs2_data_o <= fwd_rs2_data_i` capture any expiring WB-stage forwarded operand before `flush_mem_wb` clears WB.
   - `pipe_ex_mem` (`rtl/pipe_ex_mem.v:93`; `diffs.md:907`): freezes `LW`/`SW` in MEM.
   - `pipe_mem_wb` (`rtl/pipe_mem_wb.v:61-82`; `diffs.md:943-951`): flushes to NOP (`wb_valid <= 0`).
2. **Cycle $T+1$ (D-SRAM `wb_ack_o` arrives: `dmem_ack_i = 1`, `mem_stall = 0`):**
   - `mem_stall` drops to `0` (`rtl/rv32i_core.v:602`).
   - `LW`/`SW` is still in MEM (`dmem_rdata_i` is formatted by `u_lsu` for `pipe_mem_wb`).
   - The branch/jump is still in EX (`safe_branch_taken || safe_jal || safe_jalr` is still `1`; it could not depend on the stalled `LW` in MEM because `load_use_hazard` in `rtl/hazard_unit.v:45-46` already stalled any dependent branch/JALR in ID behind `LW` when `LW` was in EX).
   - `hazard_unit` now enters `else if (redirect)` (`rtl/hazard_unit.v:76-79`): `stall_pc_o = 0`, `flush_if_id_o = 1`, `flush_id_ex_o = 1`, `flush_ex_mem_o = 0`, `flush_mem_wb_o = 0`.
   - `next_pc` selects `ex_branch_target` or `ex_jalr_target` (`rtl/rv32i_core.v:301-304`).
   - At posedge $T+1 \to T+2$: `pc_reg <= next_pc` (resolved target); `pipe_if_id` clears `valid_o <= 0, hold_valid <= 0, hold_inst <= NOP` (`rtl/pipe_if_id.v:28-32`); `pipe_id_ex` flushes `valid_o <= 0`; the branch/jump advances to MEM (`pipe_ex_mem`); and `LW`/`SW` advances to WB (`pipe_mem_wb`).
3. **Cycle $T+2 \to T+3$ (Target fetch):**
   - During cycle $T+2$, `imem_addr_o = pc_reg = target`, `id_valid = 0`, `ex_valid = 0`. At posedge $T+2 \to T+3$, `u_imem_sram` Port 1 samples `target` and `pipe_if_id` sets `pc_o <= target, valid_o <= 1, hold_valid <= 0`, delivering `mem[target]` cleanly in cycle $T+3$.

---

### (b) Wishbone / IF Request Re-Issue Prevention & Bus Stability — **PASS**
 
1. **IF Stage (Non-Wishbone Dedicated Port):**
   - `imem_addr_o = pc_reg` (`rtl/rv32i_core.v:318`) drives `u_imem_sram` Port 1 directly (`rtl/rv32i_soc_top.v:187-192`: `.csb1(1'b0), .addr1(imem_addr[9:2])`), **not** the Wishbone bus. During stalls, `pc_reg` holds constant and `pipe_if_id.hold_inst` holds the previously fetched instruction (`rtl/pipe_if_id.v:33-37, 45`).
2. **LSU / Wishbone Master Blocking While Outstanding:**
   - Wishbone master strobes are `wb_m_cyc = dmem_we || dmem_re` and `wb_m_stb = dmem_we || dmem_re` (`rtl/rv32i_soc_top.v:46-47`).
   - `dmem_re_o` and `dmem_we_o` are driven solely from registered `pipe_ex_mem` outputs (`mem_valid`, `mem_mem_read`, `mem_mem_write`, `mem_trap_valid`, `mem_alu_result`, `mem_funct3`) gated by `!misaligned_o` and `!trap_flush_all` (`rtl/rv32i_core.v:584-599`; `rtl/load_store_unit.v:26-33`).
   - Whenever a transaction is active, unacknowledged, and un-errored (`(dmem_re_o || dmem_we_o) && !dmem_ack_i && !dmem_err_i`), `mem_stall = 1` (`rtl/rv32i_core.v:602`), asserting `stall_ex_mem = 1` (`rtl/hazard_unit.v:74`). `pipe_ex_mem` (`rtl/pipe_ex_mem.v:93`) freezes all MEM-stage signals until `dmem_ack_i == 1` or `dmem_err_i == 1`, keeping `wb_adr`, `wb_dat`, `wb_sel`, `wb_we`, `wb_cyc`, and `wb_stb` stable and blocking any younger EX instruction from entering MEM.
3. **Slave `ack` Gating & Back-to-Back Accesses:**
   - All three Wishbone slaves gate `active` with `!wb_ack_o` and register `wb_ack_o <= active`:
     - Slave 0 (`I-SRAM` port 0): `s0_active = rst_n && s0_cyc && s0_stb && !s0_ack_reg`, `s0_ack_reg <= s0_active` (`rtl/rv32i_soc_top.v:60-70`; `diffs.md:818-827`).
     - Slave 1 (`D-SRAM`): `active = wb_rst_n_i && wb_cyc_i && wb_stb_i && !wb_ack_o`, `wb_ack_o <= active` (`rtl/wb_sram_adapter.v:18, 43-49`; `diffs.md:129, 137-143`).
     - Slave 2 (`CLINT`): `active = rst_n && wb_cyc_i && wb_stb_i && !wb_ack_o`, `wb_ack_o <= active` (`rtl/clint.v:23, 34`; `diffs.md:176, 189`).
   - On back-to-back memory ops (`LW1` followed immediately by `LW2`), `LW1` holds `wb_cyc=1, wb_stb=1` on its `ack` cycle ($T+1$), during which `active = 0` (`!wb_ack_o` prevents re-triggering `LW1`). At posedge $T+1 \to T+2$, `wb_ack_o <= 0`, `LW1` moves to WB, and `LW2` enters MEM with `wb_adr = addr_LW2` and `wb_cyc=1, wb_stb=1`. Because `wb_ack_o` returned to `0`, the slave immediately sees `active = 1` for `LW2` with zero dropped or duplicated transactions.
4. **No Mid-Transaction `trap_flush_all` Abort:**
   - Although `u_lsu` gates `mem_read_i`/`mem_write_i` with `!trap_flush_all` (`rtl/rv32i_core.v:588-589`; `diffs.md:736-737`), `trap_flush_all` can only be `1` when `wb_valid == 1` (`rtl/rv32i_core.v:272-288`).
   - If `trap_flush_all` is `1` on the cycle `LW`/`SW` enters MEM, the transaction never starts (`wb_cyc=0, wb_stb=0`).
   - If `trap_flush_all` is `0` when `LW`/`SW` starts (`mem_stall = 1`), `hazard_unit` asserts `flush_mem_wb = 1` on that first cycle, forcing `wb_valid <= 0` on every wait cycle until `dmem_ack_i = 1` (or `dmem_err_i = 1`). Thus `trap_flush_all` cannot rise while a Wishbone transaction is pending.
 
---
 
### (c) `mem_stall` Freeze vs. Drain, Forwarding Priority & `pipe_id_ex` Stall Capture — **PASS**
 
#### Which Pipeline Registers Freeze vs. Bubble During `mem_stall`
From `rtl/hazard_unit.v:69-75` (`diffs.md:460-466`) and the four `pipe_*` modules:
- **`pc_reg`** (`rtl/rv32i_core.v:313`): **Freezes** (`stall_pc = 1`, `trap_flush_all = 0`).
- **`pipe_if_id`** (`rtl/pipe_if_id.v:33-37`): **Freezes** `pc_o` and `valid_o`; latches `hold_valid <= 1, hold_inst <= inst_i` on first stall cycle.
- **`pipe_id_ex`** (`rtl/pipe_id_ex.v:113-115`): **Freezes** `valid_o`, `pc_o`, `inst_o`, `imm_o`, `rs1_addr_o`, `rs2_addr_o`, `rd_addr_o`, and all control/trap fields; **captures** `rs1_data_o <= fwd_rs1_data_i` and `rs2_data_o <= fwd_rs2_data_i`.
- **`pipe_ex_mem`** (`rtl/pipe_ex_mem.v:93`; `diffs.md:907`): **Freezes** all outputs (`stall_ex_mem = 1`).
- **`pipe_mem_wb`** (`rtl/pipe_mem_wb.v:61-82`; `diffs.md:943-951`): **Bubbles/Flushes** (`flush_mem_wb = 1`, no `stall_i` port) — clears `wb_valid <= 0`, `wb_reg_write <= 0`, `wb_csr_we <= 0`, `wb_trap_valid <= 0`, `wb_mret <= 0`.

#### Re-Derivation of `forwarding_unit` (`EX/MEM > MEM/WB`) and `pipe_id_ex` Capture
1. **Why `EX/MEM` cannot forward stale `mem_alu_result` to a stalled `LW` consumer:**
   When `LW xd, off(xs)` is in EX (`ex_mem_read = 1`) and any instruction in ID reads `xd` (`if_id_rs1_used_i` or `if_id_rs2_used_i`, verified across all opcodes in `rtl/decoder.v:58-219`), `load_use_hazard` (`rtl/hazard_unit.v:45-46`) freezes ID and flushes `pipe_id_ex`. Even if an older `mem_stall` was active when `LW` was in EX, `mem_stall` freezes both `LW` in EX and the consumer in ID until `mem_stall` clears, after which `load_use_hazard` still fires before `LW` advances to MEM. Thus, whenever `LW` is stalled in MEM, **EX can never hold a consumer of `LW`'s loaded register** (the consumer is either still frozen in ID, or hasn't been fetched yet). Any non-consumer in EX whose unused instruction bits match `mem_rd_addr` (e.g., `LUI`/`AUIPC`/`JAL`/`CSRR*I`) ignores `fwd_rs1_data`/`fwd_rs2_data`.
2. **Why `pipe_id_ex` stall capture preserves `MEM/WB` values across `flush_mem_wb`:**
   On the first cycle of `mem_stall` ($T$), an older producer `I0` in WB (`wb_reg_write = 1`) retires into `regfile` and is then flushed from `pipe_mem_wb` (`wb_reg_write <= 0` at cycle $T+1$). If an instruction `I2` in EX during cycle $T$ reads `I0`'s destination:
   - On cycle $T$, `forwarding_unit` selects `FWD_MEM` (`wb_data`) unless `MEM` (`LW`) writes the same `rd` — which is impossible if `I2` reads that register because `load_use_hazard` blocked `I2` from entering EX behind `LW`.
   - At posedge $T \to T+1$, `pipe_id_ex` captures `ex_rs1_data <= fwd_rs1_data` (`= wb_data`) and `ex_rs2_data <= fwd_rs2_data`.
   - On cycle $T+1$ (and any additional wait cycles), `wb_reg_write = 0`, so `forwarding_unit` selects `FWD_NONE`, and `fwd_rs1_data` reads the captured `ex_rs1_data`.
   - `mem_fwd_data` (`rtl/rv32i_core.v:483-485`; `diffs.md:688-690`) selects `mem_alu_result` for `WB_SRC_ALU` and `WB_SRC_MEM` while fixing `WB_SRC_CSR` and `WB_SRC_PC4`.

#### Concrete Cycle-by-Cycle Trace: `I0 (ADDI x1,x0,99)` -> `I1 (LW x1,0(x2))` -> `I2 (ADD x3,x1,x4)` -> `I3 (SUB x6,x7,x8)`
Assume 1-cycle D-SRAM ack (multi-cycle wait simply repeats Cycle 3 with `BUB2` in WB and `LW` frozen in MEM until `dmem_ack_i = 1`), `rf[2] = 0x00010000`, `mem[0x00010000] = 0xCAFEBABE`, `rf[4] = 10`.

| Cycle | IF (`pc_reg`) | ID (`pipe_if_id`) | EX (`pipe_id_ex`) | MEM (`pipe_ex_mem`) | WB (`pipe_mem_wb`) | Hazard / Forwarding Actions |
| :---: | :--- | :--- | :--- | :--- | :--- | :--- |
| **1** | `PC_I2` | `I1: LW x1, 0(x2)` | `I0: ADDI x1, x0, 99` | *(older)* | *(older)* | Normal advance. |
| **2** | `PC_I3` | `I2: ADD x3, x1, x4` | `I1: LW x1, 0(x2)` | `I0: ADDI x1` (`res=99`) | *(older)* | **`load_use_hazard = 1`** (`ex_mem_read && ex_rd==id_rs1==x1`): `stall_pc=1`, `stall_if_id=1`, `flush_id_ex=1`. |
| **3** | `PC_I3` (frozen) | `I2: ADD x3, x1, x4` (`hold_valid=1`) | `BUB1` (`valid=0`) | `I1: LW x1` (`dmem_re=1`, `dmem_ack=0`) | `I0: ADDI x1` (`wb_data=99`) | **`mem_stall = 1`**: `stall_pc..ex_mem = 1`, `flush_mem_wb = 1`. `I0` writes `rf[1] <= 99`; D-SRAM latches `dout0 <= 0xCAFEBABE`, `wb_ack_o <= 1`. |
| **4** | `PC_I3` (frozen) | `I2: ADD x3, x1, x4` (`hold_valid=1`) | `BUB1` (`valid=0`) | `I1: LW x1` (`dmem_ack=1`, `rdata=0xCAFEBABE`) | `BUB2` (`wb_valid=0`) | **`mem_stall = 0`** (`dmem_ack_i=1`). `load_use_hazard = 0` (`BUB1` in EX). All stalls/flushes = `0`. |
| **5** | `PC_I4` | `I3: SUB x6, x7, x8` (`hold_valid=0`) | `I2: ADD x3, x1, x4` (`ex_rs1_data=99`) | `BUB1` (`mem_reg_write=0`) | `I1: LW x1` (`wb_data=0xCAFEBABE`, `wb_reg_write=1`) | `forwarding_unit`: `ex_hazard_a=0`, `mem_hazard_a=1` -> **`FWD_MEM`**. `I2` computes `0xCAFEBABE + 10`! |
| **6** | `PC_I5` | `I4` | `I3: SUB x6, x7, x8` | `I2: ADD x3` (`mem_alu_result=0xCAFEBAC8`) | `BUB1` (`wb_valid=0`) | `I1` wrote `rf[1] <= 0xCAFEBABE` at posedge 5->6. `I3` executes cleanly. |

*(Unrelated instruction case: if `I_mid = ADD x5, x10, x11` sits between `I1 (LW x1)` and `I2 (ADD x3, x1, x4)`, `I_mid` sits in EX during Cycle 3–4, advances to MEM in Cycle 5 while `I1` is in WB and `I2` is in EX; `mem_rd_addr = x5 != x1`, so `forwarding_unit` still picks `FWD_MEM` for `I2`! If `I_mid` itself overwrote `x1`, `EX/MEM > MEM/WB` picks `FWD_EX`, which is the newer architectural value of `x1`.)*

---

### (d) Timer-Interrupt `mepc` When WB Instruction is Taken Branch / JAL / JALR — **PASS**

#### Exact Signal Path (EX $\to$ MEM $\to$ WB $\to$ `mepc`)
1. **EX stage** (`rtl/rv32i_core.v:140-158`; `diffs.md:556-561`):
   - `ex_branch_taken = ex_branch && ex_branch_condition` (`rtl/branch_unit.v:11-21` compares `fwd_rs1_data` and `fwd_rs2_data`).
   - `ex_branch_target = ex_pc + ex_imm` (used for both taken branches and `JAL`).
   - `ex_jalr_target = (fwd_rs1_data + ex_imm) & ~32'd1` (uses forwarded `rs1` from `EX/MEM`, `MEM/WB`, or `pipe_id_ex` capture).
   - `safe_branch_taken = ex_branch_taken && !ex_trap_valid_out`, `safe_jal = ex_jal && !ex_trap_valid_out`, `safe_jalr = ex_jalr && !ex_trap_valid_out`.
   - `ex_next_pc = (safe_branch_taken || safe_jal) ? ex_branch_target : (safe_jalr) ? ex_jalr_target : ex_pc_plus_4`.
2. **EX/MEM register** (`rtl/pipe_ex_mem.v:16, 44, 97`; `rtl/rv32i_core.v:536, 559`; `diffs.md:880, 889, 911`):
   - `next_pc_i(ex_next_pc)` latches into `next_pc_o(mem_next_pc)` when `!stall_ex_mem && !flush_ex_mem`.
3. **MEM/WB register** (`rtl/pipe_mem_wb.v:15, 40, 87`; `rtl/rv32i_core.v:611, 631`; `diffs.md:929, 938, 956`):
   - `next_pc_i(mem_next_pc)` latches into `next_pc_o(wb_next_pc)` when `!flush_mem_wb`.
4. **WB trap capture & `csr_file`** (`rtl/rv32i_core.v:279-288, 297-298, 366, 661-664`; `diffs.md:593, 608`; `rtl/csr_file.v:60-65`):
   - When `wb_valid && !wb_trap_valid && !wb_mret && timer_interrupt_pending && !wb_csr_we`:
     `commit_trap_valid = 1`, `commit_trap_is_interrupt = 1`, `commit_trap_cause = TRAP_TIMER_IRQ`, **`commit_trap_pc = wb_next_pc`**.
   - `csr_file` latches `mepc_base <= trap_pc_i[31:2]` (`mepc_o = {mepc_base, 2'b00}` = resolved target).
   - Because `commit_sync_trap = wb_valid && wb_trap_valid = 0` (`rtl/rv32i_core.v:287`), `regfile.reg_write_i = wb_reg_write && !commit_sync_trap` (`rtl/rv32i_core.v:366`) remains `1` — so `JAL`/`JALR` still writes `rd <= wb_pc_plus_4`, `retire_valid_o = 1`, `pc_reg <= mtvec_out`, and `trap_flush_all = 1` flushes the younger instructions in IF/ID/EX/MEM.

#### Cycle-by-Cycle Trace (`JALR x1, 0(x5)` at `0x20` with `x5 = 0x80` from preceding `ADDI x5, x0, 0x80`)
- **Cycle $T$ (EX):** `ADDI x5` is in MEM (`mem_alu_result = 0x80`). `JALR x1, 0(x5)` is in EX (`ex_pc = 0x20`). `forwarding_unit` selects `FWD_EX` (`mem_fwd_data = 0x80`), so `fwd_rs1_data = 0x80`, `ex_jalr_target = 0x80`, `ex_inst_misaligned = 0`, `safe_jalr = 1`, `ex_next_pc = 0x80`. `hazard_unit` asserts `redirect`: `flush_if_id = 1`, `flush_id_ex = 1` (`flush_ex_mem = 0`). At posedge $T \to T+1$: `mem_next_pc <= 0x80`, `pc_reg <= 0x80`, IF/ID & ID/EX flush.
- **Cycle $T+1$ (MEM):** `JALR` is in MEM (`mem_next_pc = 0x80`, `mem_reg_write = 1`, `mem_rd_addr = x1`, `mem_pc_plus_4 = 0x24`, `mem_stall = 0`). Bubbles in EX and ID. At posedge $T+1 \to T+2$: `wb_next_pc <= 0x80`.
- **Cycle $T+2$ (WB, `timer_interrupt_pending = 1`):** `wb_valid = 1`, `wb_trap_valid = 0`, `wb_mret = 0`, `wb_csr_we = 0`, `wb_next_pc = 0x80`, `wb_data = wb_pc_plus_4 = 0x24`. `commit_trap_valid = 1`, `commit_trap_pc = 0x80`, `commit_sync_trap = 0`, `trap_flush_all = 1`, `next_pc = mtvec_out`. At posedge $T+2 \to T+3$: `rf[1] <= 0x24`, `mepc <= 0x80` (resolved `JALR` target, **not** `0x24` and **not** `0x20`), `mcause <= 0x80000007`, `mstatus.MIE <= 0`, `pc_reg <= mtvec_out`, and `IF..MEM` flush.
- *(Note: if `jump_target[1:0] != 2'b00`, `ex_inst_misaligned = 1` sets `ex_trap_valid_out = 1` and `wb_trap_valid = 1`, so the synchronous misaligned trap beats `timer_interrupt_pending` and captures `mepc = wb_trap_pc = ex_pc`.)*

---

### (e) `retire_valid_o` Deassertion During Stall & Flush Bubbles — **PASS**
 
In `rtl/rv32i_core.v:685` (`diffs.md:785`):
```verilog
assign retire_valid_o = wb_valid && !wb_trap_valid;
```
`retire_valid_o` is never latched separately; it directly reflects `wb_valid` (`pipe_mem_wb.valid_o`). Both stall-induced and flush-induced bubbles explicitly clear `valid_o <= 1'b0` in the target pipeline register (rather than holding stale `valid_o = 1`), and `0` propagates into `wb_valid`:

1. **Load-use stall** (`rtl/hazard_unit.v:45-46, 80-85`): asserts `stall_pc_o = 1`, `stall_if_id_o = 1`, `flush_id_ex_o = 1`. `pipe_id_ex` (`rtl/pipe_id_ex.v:82-83`) sets `valid_o <= 1'b0` (and `reg_write_o <= 0`, `inst_o <= NOP`). This `0` propagates `ex_valid -> mem_valid -> wb_valid` (`rtl/pipe_ex_mem.v:94`, `rtl/pipe_mem_wb.v:84`), deasserting `retire_valid_o = 0` when the bubble reaches WB.
2. **CSR stall (Rule F1)** (`rtl/hazard_unit.v:49, 80-85`): asserts `stall_pc_o = 1`, `stall_if_id_o = 1`, `flush_id_ex_o = 1`. Uses the exact same `pipe_id_ex` `valid_o <= 1'b0` bubble injection and propagation to `wb_valid = 0` -> `retire_valid_o = 0`.
3. **`mem_stall`** (`rtl/hazard_unit.v:69-75`; `diffs.md:460-466`): asserts `stall_pc_o..stall_ex_mem_o = 1` and `flush_mem_wb_o = 1`. `pipe_mem_wb` (`rtl/pipe_mem_wb.v:61-62`; `diffs.md:943-951`) immediately forces `valid_o <= 1'b0` (and `inst_o <= NOP`, `reg_write_o <= 0`), so `retire_valid_o = 0` on every cycle after the first wait cycle until `dmem_ack_i = 1` (or `dmem_err_i = 1`) allows the MEM instruction into WB.
4. **IF/ID flush** (`flush_if_id_o`, asserted by `trap_flush_i` or `redirect` in `rtl/hazard_unit.v:65, 78`): `pipe_if_id` (`rtl/pipe_if_id.v:28-32`) sets `valid_o <= 1'b0, hold_valid <= 1'b0, hold_inst <= NOP`, propagating `0` through `pipe_id_ex -> pipe_ex_mem -> pipe_mem_wb` to `wb_valid = 0` -> `retire_valid_o = 0`.
5. **ID/EX flush** (`flush_id_ex_o`, asserted by `trap_flush_i`, `redirect`, `load_use_hazard`, or `csr_hazard` in `rtl/hazard_unit.v:66, 79, 84`): `pipe_id_ex` (`rtl/pipe_id_ex.v:82-112`) clears `valid_o <= 1'b0` and all control/trap bits, propagating to `wb_valid = 0` -> `retire_valid_o = 0`.
6. **EX/MEM flush** (`flush_ex_mem_o`, asserted by `trap_flush_i` in `rtl/hazard_unit.v:67`): `pipe_ex_mem` (`rtl/pipe_ex_mem.v:68-92`) clears `valid_o <= 1'b0` and all control/trap bits, propagating to `wb_valid = 0` -> `retire_valid_o = 0`.
7. **MEM/WB flush** (`flush_mem_wb_o`, asserted by `trap_flush_i` or `mem_stall_i` in `rtl/hazard_unit.v:68, 75`): `pipe_mem_wb` (`rtl/pipe_mem_wb.v:61-82`) clears `valid_o <= 1'b0` immediately, forcing `retire_valid_o = 0`.

---
 
## Sibling Bypass Path Audit (Item 2)

### Audit of `FWD_MEM` and `regfile` Same-Cycle WB Bypass — **PASS**

1. **`FWD_MEM` Path (`rtl/rv32i_core.v:487-501, 675-682`):**
   - `wb_data` is produced by the post-`wb_src` mux in `rtl/rv32i_core.v:675-682`:
     ```verilog
     always @(*) begin
         case (wb_wb_src)
             `WB_SRC_MEM: wb_data = wb_mem_rdata;
             `WB_SRC_PC4: wb_data = wb_pc_plus_4;
             `WB_SRC_CSR: wb_data = wb_csr_rdata;
             default:     wb_data = wb_alu_result;
         endcase
     end
     ```
   - Both EX-stage forwarding muxes read `wb_data` directly on `` `FWD_MEM `` (`rtl/rv32i_core.v:490, 498`: `` `FWD_MEM: fwd_rs1_data = wb_data; `` and `` `FWD_MEM: fwd_rs2_data = wb_data; ``), **not** an un-muxed `wb_alu_result` bus.
   - `forwarding_unit.v:19-20, 26-27, 36-37` asserts `` `FWD_MEM `` whenever `mem_wb_reg_write_i && (mem_wb_rd_i != 5'd0) && (mem_wb_rd_i == id_ex_rs{1,2}_i)` (without being shadowed by `` `FWD_EX ``). Because `mem_trap_valid_out` gates `reg_write_i` entering `pipe_mem_wb` (`rtl/rv32i_core.v:616`), trapping WB instructions never assert `wb_reg_write`.
2. **`regfile.v` Same-Cycle WB Bypass (`rtl/rv32i_core.v:359-369`; `rtl/regfile.v:22-28`):**
   - `u_regfile.rd_data_i` is wired directly to `wb_data` (`rtl/rv32i_core.v:368`: `.rd_data_i(wb_data)`), and `reg_write_i` is `wb_reg_write && !commit_sync_trap` (`rtl/rv32i_core.v:366`).
   - In `rtl/regfile.v:22-28`, the asynchronous read ports bypass `rd_data_i` (`wb_data`) whenever `reg_write_i && (rd_addr_i == rs{1,2}_addr_i)` and `rs{1,2}_addr_i != 5'd0`.
   - Therefore, both `FWD_MEM` and same-cycle `regfile` WB bypass supply the exact `WB_SRC_MEM`, `WB_SRC_PC4`, `WB_SRC_CSR`, and `WB_SRC_ALU` writeback value. Verified in `tb/tb_hazards.v` **T6** (`#35`: `CSRRS->NOP->ADDI` `x3=0x107`, `CSRRWI` WB bypass `x5=0x1C`, `JAL` `x7=0x44`, `JALR` `x10=0x50`).

---

## Additional Bugs & Fixes Verified During Review

### Extra Bug #1: `FWD_EX` Forwarded `mem_alu_result` Instead of `mem_csr_rdata` / `mem_pc_plus_4` — **FAIL (Pre-Patch) -> PASS (Fixed `#23`, Verified `#25`/`#35`)**

- **Locations**:
  - Pre-patch defect: `rtl/rv32i_core.v` (prior lines `476-490`); `rtl/forwarding_unit.v:16-39`; `rtl/hazard_unit.v:45-49`.
  - Applied fix (`#23`): `rtl/rv32i_core.v:134, 483-501` (`step0_review/diffs.md:539, 688-708`).
- **Root Cause**:
  Prior to `#23`, `` `FWD_EX `` unconditionally forwarded `mem_alu_result`. For CSR instructions (`mem_wb_src == `WB_SRC_CSR``), the architectural writeback value is `mem_csr_rdata` while `mem_alu_result` is unused adder output. Because `load_use_hazard` only checks `id_ex_mem_read_i` and `csr_hazard` only stalls when the *younger* instruction is a CSR op and the *older* op has `csr_we = 1`, any non-CSR consumer immediately following a CSR read (or a CSR instruction following a Rule-F2 read-only CSR op) received `mem_alu_result` instead of `mem_csr_rdata`.
- **Pre-Fix Raw Failure Output (`#21`, `tb_hazards.v` Test 4)**:
  ```text
  ============================================================
  TORTURE TEST 4: CSR Read -> Immediate ADDI/JALR (FWD_EX)
  ============================================================
  [FAIL][T4] Flushed instruction retired at PC 0x00000034
  [FAIL][T4] Flushed instruction retired at PC 0x00000038
  [FAIL][T4A] CSRRWI->ADDI FWD_EX mismatch: x8=0x0000000a (expected 0x0000001C)
  [FAIL][T4B] CSRRS->ADDI FWD_EX mismatch: x3=0x00000005 (expected 0x00000105)
  [FAIL][T4C] CSRRS->JALR FWD_EX mismatch: x5=0x00000034 (exp 0x34) x6=0 (exp 42) x28=888 flushed=2
  ============================================================
  [HAZARD TORTURE VERIFICATION FAILED] Total errors: 5
  ```
- **Applied Fix & Verification**:
  `rtl/rv32i_core.v:483-485` adds `mem_fwd_data = (mem_wb_src == `WB_SRC_CSR) ? mem_csr_rdata : (mem_wb_src == `WB_SRC_PC4) ? mem_pc_plus_4 : mem_alu_result;` and wires it to `` `FWD_EX `` (`lines 489, 497`). Verified passing `0` errors in `tb_hazards` T4 (`#25`, `#35`) and `tb_fuzzer` (`#34`, `#35`).

### Item 1 (Extra Bug #2): Unmapped Wishbone Address Hang -> `m_wb_err_o` / `dmem_err_i` Bus Error Trap — **FAIL (Pre-Patch) -> PASS (Fixed `#33`, Verified `#34`/`#35`)**

- **Locations**:
  - `rtl/rv32i_defs.vh:68, 70` (`TRAP_LOAD_ACCESS_FAULT = 31'd5`, `TRAP_STORE_ACCESS_FAULT = 31'd7`)
  - `rtl/wb_intercon.v:13, 63-95`
  - `rtl/rv32i_core.v:22, 214-225, 584-627`
  - `rtl/rv32i_soc_top.v:50, 118, 143`
- **Audit Checklist**:
  1. **Address Decode Bounds (`rtl/wb_intercon.v:63-65`)**:
     - `sel_s0 = (m_wb_adr_i[31:10] == 22'd0)`: `0x0000_0000 - 0x0000_03FF` (exact 1KB I-SRAM).
     - `sel_s1 = (m_wb_adr_i[31:10] == 22'h000040)`: `0x0001_0000 - 0x0001_03FF` (exact 1KB D-SRAM).
     - `sel_s2 = (m_wb_adr_i[31:4] == 28'hF000000)`: `0xF000_0000 - 0xF000_000F` (exact 16B CLINT).
     - Out-of-bounds aliases (e.g., `0x0001_0400`) now cleanly fall outside `sel_s0..s2` instead of aliasing onto the 1KB SRAMs.
  2. **Zero Partial Slave Writes on Error (`rtl/wb_intercon.v:67, 69-95`)**:
     - `m_wb_err_o = (m_wb_cyc_i && m_wb_stb_i) && !(sel_s0 || sel_s1 || sel_s2);`.
     - In `always @(*)`, `s0/s1/s2_wb_stb_o` and `s0/s1/s2_wb_cyc_o` default to `1'b0` and are asserted only when their corresponding `sel_s*` matches. Thus unmapped writes/reads never assert any slave strobe.
  3. **Misalignment Priority Over Access Fault (`rtl/rv32i_core.v:214-225, 588-589`; `rtl/load_store_unit.v:31-32`)**:
     - `u_lsu` suppresses `dmem_re_o`/`dmem_we_o` whenever `misaligned_o = 1`, preventing `wb_m_cyc`/`wb_m_stb`/`m_wb_err_o` from asserting on misaligned unmapped accesses.
     - `mem_load_access_fault` and `mem_store_access_fault` additionally gate on `!mem_trap_valid && !dmem_misaligned_o && dmem_err_i`, and `mem_trap_cause_out` prioritizes `mem_trap_valid`, `mem_load_misaligned` (`4`), and `mem_store_misaligned` (`6`) ahead of `TRAP_LOAD_ACCESS_FAULT` (`5`) and `TRAP_STORE_ACCESS_FAULT` (`7`).
     - `mem_trap_valid_out` gates `reg_write_i`, `csr_en_i`, and `csr_we_i` entering `pipe_mem_wb` (`rtl/rv32i_core.v:616, 618, 622`). (`mcause = {1'b0, 31'd7}` for store access fault is cleanly distinguished from `{1'b1, 31'd7}` timer IRQ.)
  4. **`mem_stall` Release (`rtl/rv32i_core.v:602`)**:
     - `assign mem_stall = (dmem_re_o || dmem_we_o) && !dmem_ack_i && !dmem_err_i;` combinationally releases `mem_stall` on the error cycle, allowing the faulting instruction to advance to `pipe_mem_wb` with `wb_trap_valid = 1`, flush `IF..MEM` via `trap_flush_all`, and vector to `mtvec_out` with `mepc = mem_pc`.
- **Pre-Fix Failure (`#35`) & Post-Fix Verification (`#34`, `#35`)**:
  - Pre-fix snapshot `tb_hazards` T5 failed with `[FAIL][T5] Unmapped Wishbone did NOT trap (cnt=1 c0=4 c1=x c2=x c3=x; no wb_err_o pre-fix)`.
  - Post-fix `sim/run_sim.bat` (`#35`) exited `0` with `0` `iverilog -Wall` warnings across all 7 suites (`tb_alu`, `tb_regfile`, `tb_datapath` 17/17, `tb_memory` 15/15, `tb_traps` 20/20, `tb_hazards` T1–T6 0 errors, and `tb_fuzzer` 11,649 cycles / 5,738 retired / 244 traps including 6 bus-error access faults, 0 errors).
