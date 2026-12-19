# Phase 3 Architecture: Machine-Mode CSRs, Precise Trap Engine & CLINT Timer

## 1. System Overview

Phase 3 implements the privileged Machine-Mode architecture for the 5-stage in-order RV32I processor. This includes the Control and Status Register file (`csr_file.v`), CSR instruction decoding and execution (`csrrw`, `csrrs`, `csrrc`, `csrrwi`, `csrrsi`, `csrrci`), precise hardware trap entry and `mret` return sequencing, pipeline hazard interlocks for in-flight CSR writes (Rule F1), write-suppression on zero-operands (Rule F2), and the Core Local Interruptor (`clint.v`) mapped via Wishbone Slave 2.

```mermaid
flowchart TD
    subgraph Core ["rv32i_core Pipeline"]
        IF["IF Stage<br/>(PC Multiplexer)"] --> ID["ID Stage<br/>(Decoder, Regfile)"]
        ID --> EX["EX Stage<br/>(ALU, Branch, CSR Exec)"]
        EX --> MEM["MEM Stage<br/>(LSU, Misalignment Check)"]
        MEM --> WB["WB Stage<br/>(Trap & Retire Commit)"]
        
        CSR["CSR File<br/>(mstatus, mie, mtvec, mepc, mcause, mip)"]
        
        WB -->|Trap / MRET Commit| CSR
        CSR -->|mtvec, mepc| IF
        EX -->|CSR Read & Modify| CSR
    end

    subgraph Memory_System ["Wishbone B4 Bus & CLINT"]
        WB_BUS["wb_intercon (Slave 2)"] --> CLINT["CLINT Timer<br/>(0xF000_0000 - 0xF000_000F)"]
        CLINT -->|timer_irq| CSR
    end

    MEM -->|0xF000_0000| WB_BUS
```

---

## 2. Machine-Mode CSR Register Map

The processor implements the following machine-mode CSRs:

| Address | Name | Privilege | Implemented Bitfields | Architectural Function |
| :--- | :--- | :--- | :--- | :--- |
| `0x300` | `mstatus` | M-Mode R/W | `[3]` MIE, `[7]` MPIE, `[12:11]` MPP (`2'b11`) | Global interrupt enable and privilege management. |
| `0x304` | `mie` | M-Mode R/W | `[7]` MTIE, `[11]` MEIE (stub tied to 0) | Machine-mode interrupt enable mask. |
| `0x305` | `mtvec` | M-Mode R/W | `[31:2]` BASE, `[1:0]` MODE (`2'b00` Direct) | Trap handler vector base address (Direct mode). |
| `0x341` | `mepc` | M-Mode R/W | `[31:2]` MEPC, `[1:0]` hardwired `2'b00` | Faulting or interrupted Program Counter. |
| `0x342` | `mcause` | M-Mode R/W | `[31]` Interrupt, `[30:0]` Exception Code | Encodes the source of the trap or interrupt. |
| `0x344` | `mip` | M-Mode R/O | `[7]` MTIP (driven by `timer_irq_i`) | Machine-mode pending interrupt status. |

---

## 3. Precise Trap Architecture & Priorities

Traps are detected in their respective pipeline stages and tagged onto the instruction packet. Exceptions commit at the **Writeback (WB) stage** at the instruction retirement boundary, preserving full architectural precision.

```mermaid
sequenceDiagram
    autonumber
    participant IF as IF Stage
    participant ID as ID Stage
    participant EX as EX Stage
    participant MEM as MEM Stage
    participant WB as WB Stage (Commit)
    participant CSR as CSR File

    Note over ID: Decode: Illegal Inst or ECALL tagged
    Note over EX: Branch/Jump Misaligned target tagged
    Note over MEM: Load/Store Misaligned address tagged
    Note over WB: Timer Interrupt sampled at retirement boundary
    WB->>CSR: trap_valid, cause, pc
    CSR->>CSR: MPIE <= MIE, MIE <= 0, mepc <= PC, mcause <= cause
    WB->>IF: Redirect PC <= mtvec, flush IF, ID, EX, MEM
```

### Supported Trap Sources & Priority

When multiple events coincide at the retirement boundary, synchronous exceptions take priority over asynchronous interrupts (governing limitation L3):

| Priority | Trap Type | Cause Code | Detection Stage | Hardware Handling |
| :---: | :--- | :---: | :---: | :--- |
| **1** | **Illegal Instruction** | `2` | **ID** | Opcode decode failure / unsupported CSR. Regfile and memory writes suppressed. |
| **2** | **Environment Call (`ecall`)** | `11` | **ID** | Decoded as `SYSTEM` opcode. Writes suppressed; commits at WB. |
| **3** | **Instruction Misaligned** | `0` | **EX** | Computed branch or jump target has `target[1:0] != 2'b00`. Branch redirect cancelled. |
| **4** | **Load Address Misaligned** | `4` | **MEM** | Evaluated in LSU. Memory read strobe gated low (`dmem_re_o = 0`). |
| **5** | **Store Address Misaligned** | `6` | **MEM** | Evaluated in LSU. Memory write strobe gated low (`dmem_we_o = 0`), protecting SRAM. |
| **6** | **Timer Interrupt (CLINT)** | `0x80000007` | **WB** | Sampled when `wb_valid && mstatus.MIE && mie.MTIE && mip.MTIP && !wb_csr_we` (and no synchronous exception or `mret` in WB). Completing instruction retires normally; `mepc` captures `wb_next_pc`. |

---

## 4. Hardware Sequencing Rules & Hazard Mitigations

### 4.1 Trap Entry & Return Sequences

- **Trap Entry**:
  1. `mstatus.MPIE <= mstatus.MIE`: Preserves interrupt-enable state.
  2. `mstatus.MIE <= 1'b0`: Disables nested interrupts during handler execution.
  3. `mepc <= commit_trap_pc`: For synchronous exceptions (`commit_sync_trap = wb_valid && wb_trap_valid`), saves the faulting instruction's PC (`wb_trap_pc`) and suppresses its GPR/CSR write (`!commit_sync_trap`). For asynchronous timer interrupts, the completing instruction in WB retires normally and `mepc` latches `wb_next_pc` (pipelined from `ex_next_pc`: `ex_branch_target` on taken branch/`jal`, `ex_jalr_target` on `jalr`, or `ex_pc_plus_4` sequentially) so `mret` resumes directly at the next instruction without re-executing `wb_pc`.
  4. `mcause <= {is_interrupt, cause_code}`: Updates cause register.
  5. Pipeline flush: Synchronously flushes IF/ID, ID/EX, EX/MEM, and MEM/WB registers (`trap_flush_all`).
  6. PC redirection: Loads `PC <= mtvec`.

- **Trap Return (`mret`)**:
  1. `mstatus.MIE <= mstatus.MPIE`: Restores previous interrupt enable.
  2. `mstatus.MPIE <= 1'b1`: Re-arms previous enable flag per RISC-V Privileged Spec §3.1.6.1.
  3. Pipeline flush: Synchronously clears in-flight speculative instructions.
  4. PC redirection: Loads `PC <= mepc`.

---

### 4.2 Blueprint Rule F1: CSR-to-CSR RAW Hazard Interlock (Intentional Conservative Choice)

CSR writes commit at the Writeback stage. Rather than implementing a multi-stage CSR forwarding network across EX/MEM and MEM/WB, the core uses an **intentional conservative architectural choice**: stalling any CSR instruction in ID whenever a CSR write is in flight in EX or MEM, trading minor CPI overhead on rare back-to-back CSR accesses for simpler control and zero stale side-effect hazards.

#### Hardware Interlock Equation (`hazard_unit.v`):
```verilog
wire csr_hazard = if_id_valid_i && if_id_csr_en_i && (id_ex_csr_we_i || ex_mem_csr_we_i);
```
When `csr_hazard` is asserted:
- `stall_pc_o = 1'b1` (freezes Program Counter).
- `stall_if_id_o = 1'b1` (freezes fetched CSR instruction in decode).
- `flush_id_ex_o = 1'b1` (injects synchronous NOP bubble into Execute).

Furthermore, `csr_file.v` incorporates an internal WB-stage bypass (`waddr_i == raddr_i && we_i`) ensuring seamless single-cycle resolution as the write commits.

---

### 4.3 Blueprint Rule F2: Suppression of Side-Effects on Zero Operands

Per RISC-V Privileged Spec §2.1:
- `CSRRS` / `CSRRC`: When `rs1 == x0`, the operation is strictly read-only; no write side-effect shall occur.
- `CSRRSI` / `CSRRCI`: When `uimm == 5'b00000`, the operation is strictly read-only.

#### Hardware Execution Logic (`rv32i_core.v`):
```verilog
wire [31:0] ex_csr_op_val = (ex_csr_is_imm) ? {27'd0, ex_imm[4:0]} : fwd_rs1_data;

case (ex_csr_op)
    `CSR_OP_RW, `CSR_OP_RWI: begin
        ex_csr_we    = 1'b1;
        ex_csr_wdata = ex_csr_op_val;
    end
    `CSR_OP_RS, `CSR_OP_RSI: begin
        ex_csr_we    = (ex_csr_op_val != 32'd0); // Rule F2 write suppression
        ex_csr_wdata = csr_rdata | ex_csr_op_val;
    end
    `CSR_OP_RC, `CSR_OP_RCI: begin
        ex_csr_we    = (ex_csr_op_val != 32'd0); // Rule F2 write suppression
        ex_csr_wdata = csr_rdata & ~ex_csr_op_val;
    end
endcase
```

---

### 4.4 Blueprint Rule F3: Memory Protection on Misaligned Store

When a misaligned store occurs, the hardware gates `dmem_we_o = mem_write_i && !misaligned_o` in `load_store_unit.v`. This guarantees that the D-SRAM contents remain uncorrupted while the exception propagates to WB to trigger the trap.

---

## 5. Core Local Interruptor (`clint.v`)

Mapped at Wishbone Slave 2 (`0xF000_0000 - 0xF000_000F`) with a registered 1-cycle Wishbone B4 handshake (`active = rst_n && wb_cyc_i && wb_stb_i && !wb_ack_o`, `wb_ack_o <= active`, registered `wb_dat_o` on reads):
- `0xF000_0000`: `mtime` [31:0] (free-running 64-bit cycle counter).
- `0xF000_0004`: `mtime` [63:32].
- `0xF000_0008`: `mtimecmp` [31:0] (comparator threshold).
- `0xF000_000C`: `mtimecmp` [63:32].

When `mtime >= mtimecmp`, `clint.v` asserts `timer_irq_o`, driving `csr_file`'s `mip.MTIP` (bit 7).

---

## 6. Verification Results

The full regression suite (`sim/run_sim.bat`, compiled with `iverilog -Wall` and verified independently across all 5 suites with 0 warnings and 0 errors):

| Suite | Scope | Verified Result | 
| :--- | :--- | :--- |
| `[1/5]` `tb_alu` | All 10 RV32I ALU operations & zero flag | **PASS** (14 check calls, 0 errors) |
| `[2/5]` `tb_regfile` | Dual read, `x0` hardwire, WB bypass | **PASS** (3 test blocks, 0 errors) |
| `[3/5]` `tb_datapath` | Sync 1-cycle `imem`/`dmem`, forwarding, branches/jumps, `FENCE`/`WFI`, `retire_valid_o` (GPR/branch/store/`x0`), `LW -> BEQ` | **PASS** (17/17 checks clean, 0 errors) |
| `[4/5]` `tb_memory` | Sync 1-cycle OpenRAM/Wishbone, LSU byte/half/word, load-use, retirement counts, `LW -> BEQ` flush | **PASS** (15/15 checks clean, 0 errors) |
| `[5/5]` `tb_traps` | CSR variants (`CSRRW`/`CSRRS`/`CSRRC`/`CSRRWI`/`CSRRSI`/`CSRRCI`), Rule F1, Rule F2 (5/5), `ECALL`, Illegal, Misaligned Load/Store + Rule F3, CLINT timer IRQ (hardware-captured `mepc = 0x0000006c` with no ISR overwrite), `ECALL@0xAC` priority over pending `TimerIRQ@0xB4`, `FENCE`/`WFI`/`MRET` retirement (`trap_cnt = 7`, `7x MRET`) | **PASS** (20/20 checks clean, 0 errors) |

- **Total Verified Phase Checks:** 52/52 checks PASS (17 + 15 + 20) plus both unit suites (`tb_alu`, `tb_regfile`), 0 errors, 0 `iverilog -Wall` warnings.
