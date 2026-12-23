# Phase 1: 5-Stage RV32I Datapath & Hazard Architecture
### Module Breakdown, Signal Interfaces, and Full Pipeline Interconnection Guide

---

## 1. System Architecture Overview 

The Phase 1 design implements a classical 5-stage in-order RISC-V RV32I pipeline consisting of:
1. **IF (Instruction Fetch):** Program Counter generation, sequential increment ($PC+4$), branch/jump redirection, and instruction memory access.
2. **ID (Instruction Decode):** Instruction parsing, 32×32-bit register file read, immediate sign-extension, and hazard interlock detection.
3. **EX (Execute):** Full ALU arithmetic/logical operations, branch condition evaluation, operand forwarding multiplexing ($EX/MEM$ and $MEM/WB$), and branch target calculation.
4. **MEM (Memory Access):** Data memory read/write staging and byte/halfword masking control (prepared for Wishbone B4).
5. **WB (Writeback):** Result selection (ALU vs. Memory vs. PC+4 for jumps) and register file commit.

```mermaid
flowchart TD
    subgraph IF_STAGE ["1. IF (Instruction Fetch)"]
        PC_MUX["Next PC Mux"] --> PC_REG["PC Register (32b)"]
        PC_REG --> PC_ADD4["Adder (+4)"]
        PC_REG --> IMEM["Instruction Memory Interface"]
    end

    PC_REG -.-> PIPE_IF_ID
    IMEM -.-> PIPE_IF_ID

    subgraph PIPE_IF_ID ["Pipeline Reg: IF / ID"]
        R_IF_ID["pipe_if_id.v\n(Holds PC & 32b Instruction)"]
    end

    PIPE_IF_ID --> ID_STAGE

    subgraph ID_STAGE ["2. ID (Instruction Decode)"]
        DEC["decoder.v\n(Control Signals)"]
        RF["regfile.v\n(32x32 General Registers)"]
        IMM["imm_gen.v\n(Sign-Extender)"]
        HAZ["hazard_unit.v\n(Stall & Flush Detection)"]
    end

    ID_STAGE --> PIPE_ID_EX

    subgraph PIPE_ID_EX ["Pipeline Reg: ID / EX"]
        R_ID_EX["pipe_id_ex.v\n(Holds Operands & Control)"]
    end

    PIPE_ID_EX --> EX_STAGE

    subgraph EX_STAGE ["3. EX (Execute)"]
        FWD_UNIT["forwarding_unit.v\n(Priority Resolver)"]
        FWD_A_MUX["Forward A Mux"]
        FWD_B_MUX["Forward B Mux"]
        ALU_A_MUX["Operand A Mux (rs1 / PC / 0)"]
        ALU_B_MUX["Operand B Mux (rs2 / Imm)"]
        CORE_ALU["alu.v\n(10 RV32I Ops)"]
        BR_UNIT["branch_unit.v\n(Comparator)"]
        BR_ADDER["Branch Target Adder (PC + Imm)"]
    end

    EX_STAGE --> PIPE_EX_MEM

    subgraph PIPE_EX_MEM ["Pipeline Reg: EX / MEM"]
        R_EX_MEM["pipe_ex_mem.v\n(ALU Result, Store Data, rd)"]
    end

    PIPE_EX_MEM --> MEM_STAGE

    subgraph MEM_STAGE ["4. MEM (Memory Access)"]
        DMEM["Data Memory Interface\n(Phase 2 Bus Target)"]
    end

    MEM_STAGE --> PIPE_MEM_WB

    subgraph PIPE_MEM_WB ["Pipeline Reg: MEM / WB"]
        R_MEM_WB["pipe_mem_wb.v\n(Result, Mem Data, rd)"]
    end

    PIPE_MEM_WB --> WB_STAGE

    subgraph WB_STAGE ["5. WB (Writeback)"]
        WB_MUX["Writeback Mux\n(ALU / Mem / PC+4)"]
    end

    WB_MUX -.->|rd_data & rd_addr| RF
    R_EX_MEM -.->|Forward EX path| FWD_A_MUX
    R_EX_MEM -.->|Forward EX path| FWD_B_MUX
    WB_MUX -.->|Forward MEM path| FWD_A_MUX
    WB_MUX -.->|Forward MEM path| FWD_B_MUX
    BR_UNIT -.->|Branch Taken Flush| HAZ
    BR_ADDER -.->|Target PC| PC_MUX
    HAZ -.->|Stall PC & IF/ID| IF_STAGE
    HAZ -.->|Flush IF/ID & ID/EX| PIPE_IF_ID
    HAZ -.->|Flush ID/EX| PIPE_ID_EX
```

---

## 2. File-by-File Technical Reference 

### 1. Global Definitions: [`rv32i_defs.vh`](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/rtl/rv32i_defs.vh)
* **Purpose:** Centralized repository for all architectural constants, opcodes, ALU select codes, branch condition codes, and forwarding states.
* **Key Definitions:**
  - `OPCODE_OP` (`7'b0110011`): R-type register-register arithmetic/logic.
  - `OPCODE_OP_IMM` (`7'b0010011`): I-type register-immediate arithmetic/logic.
  - `OPCODE_BRANCH` (`7'b1100011`), `OPCODE_JAL` (`7'b1101111`), `OPCODE_JALR` (`7'b1100111`).
  - `OPCODE_LUI` (`7'b0110111`), `OPCODE_AUIPC` (`7'b0010111`).
  - `OPCODE_MISC_MEM` (`7'b0001111`): `FENCE` (decoded as non-trapping NOP).
  - `OPCODE_SYSTEM` (`7'b1110011`): CSR instructions, `ECALL`, `MRET`, and `WFI` (`funct3=3'b000, funct12=12'h105`, non-trapping NOP).
  - `ALU_*` (4-bit codes): `ALU_ADD` (`0000`), `ALU_SUB` (`0001`), `ALU_SLL` (`0010`), `ALU_SLT` (`0011`), `ALU_SLTU` (`0100`), `ALU_XOR` (`0101`), `ALU_SRL` (`0110`), `ALU_SRA` (`0111`), `ALU_OR` (`1000`), `ALU_AND` (`1001`).
  - `FWD_*` (2-bit codes): `FWD_NONE` (`2'b00`), `FWD_MEM` (`2'b01`), `FWD_EX` (`2'b10`).

---

### 2. Arithmetic & Logic Unit: [`alu.v`](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/rtl/alu.v)
* **Purpose:** Executes the mathematical, logical, and shift operations mandated by the RV32I base specification.
* **Ports:**
  - `a_i [31:0]`: Operand A (from register `rs1`, PC, or zero).
  - `b_i [31:0]`: Operand B (from register `rs2` or immediate).
  - `alu_op_i [3:0]`: 4-bit operation selector from the decode/execute pipeline register.
  - `result_o [31:0]`: 32-bit computation result.
  - `zero_o`: Asserted high when `result_o == 32'd0`.
* **Implementation Details:**
  - `SLT` uses signed comparison: `($signed(a_i) < $signed(b_i)) ? 32'd1 : 32'd0`.
  - `SLTU` uses unsigned comparison: `(a_i < b_i) ? 32'd1 : 32'd0`.
  - `SRA` performs arithmetic right shift with sign extension: `$signed(a_i) >>> b_i[4:0]`.
  - Shifts only inspect the lower 5 bits of operand B (`b_i[4:0]`), exactly matching RISC-V hardware specifications.

---

### 3. General Register File: [`regfile.v`](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/rtl/regfile.v)
* **Purpose:** Holds the 32 general-purpose 32-bit registers (`x0` through `x31`).
* **Ports:**
  - `clk`, `rst_n`: Clock and active-low asynchronous reset.
  - `rs1_addr_i [4:0]`, `rs1_data_o [31:0]`: Read port 1 (asynchronous).
  - `rs2_addr_i [4:0]`, `rs2_data_o [31:0]`: Read port 2 (asynchronous).
  - `reg_write_i`, `rd_addr_i [4:0]`, `rd_data_i [31:0]`: Synchronous write port.
* **Critical Design Invariants:**
  1. **Hardwired Zero (`x0`):** Register `0` is physically tied to zero. Read logic checks `rs1_addr_i == 5'd0 ? 32'd0 : ...`. Write logic guards `if (rd_addr_i != 5'd0)`.
  2. **Internal Same-Cycle Forwarding:** If the writeback stage writes to a register on the exact cycle the decode stage reads that same register, internal bypass logic forwards `rd_data_i` directly to the output ports, preventing 1-cycle stale reads.

---

### 4. Immediate Generator: [`imm_gen.v`](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/rtl/imm_gen.v)
* **Purpose:** Unpacks non-contiguous instruction bitfields and sign-extends them into full 32-bit immediates.
* **Supported Formats:**
  - **I-type (ADDI, SLTI, JALR, Loads):** `imm[11:0] = inst[31:20]`, sign-extended with bit 31.
  - **S-type (Stores):** `imm[11:0] = {inst[31:25], inst[11:7]}`, sign-extended.
  - **B-type (Branches):** Reconstructs `{inst[31], inst[7], inst[30:25], inst[11:8], 1'b0}`, sign-extended (13-bit branch offset).
  - **U-type (LUI, AUIPC):** Upper 20 bits `{inst[31:12], 12'b0}`.
  - **J-type (JAL):** Reconstructs `{inst[31], inst[19:12], inst[20], inst[30:21], 1'b0}`, sign-extended (21-bit jump offset).

---

### 5. Main Instruction Decoder: [`decoder.v`](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/rtl/decoder.v)
* **Purpose:** Pure combinational control logic that parses `inst[6:0]` (opcode), `inst[14:12]` (funct3), and `inst[31:25]` (funct7) to generate pipeline steering signals.
* **Control Outputs:**
  - `alu_op_o [3:0]`: ALU operation code.
  - `alu_src_a_o [1:0]`: Selects ALU input A (`00`: register `rs1`, `01`: `PC` for `AUIPC`, `10`: `0` for `LUI`).
  - `alu_src_b_o`: Selects ALU input B (`0`: register `rs2`, `1`: immediate).
  - `reg_write_o`: Asserted for instructions writing back to the register file.
  - `mem_read_o` / `mem_write_o`: Data memory request strobes.
  - `wb_src_o [1:0]`: Selects writeback data source (`00`: ALU result, `01`: Memory read data, `10`: `PC+4` for `JAL`/`JALR`).
  - `branch_o`, `jal_o`, `jalr_o`: Control transfer identifiers.
  - `rs1_used_o`, `rs2_used_o`: Architectural source register usage flags for load-use hazard qualification.
  - `illegal_inst_o`: Asserted when opcode or funct field does not map to RV32I (trapped in Phase 3).
  - `FENCE` (`OPCODE_MISC_MEM`) and `WFI` (`OPCODE_SYSTEM`, `funct3=3'b000`, `funct12=12'h105`): Decoded as non-trapping NOPs (`rs1_used_o=0`, `rs2_used_o=0`, `illegal_inst_o=0`).

---

### 6. Branch Evaluation Unit: [`branch_unit.v`](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/rtl/branch_unit.v)
* **Purpose:** Evaluates branch comparison conditions in the Execute stage using forwarded operand values.
* **Condition Mapping (via `funct3`):**
  - `BEQ` (`3'b000`): Taken if `a == b`.
  - `BNE` (`3'b001`): Taken if `a != b`.
  - `BLT` (`3'b100`): Taken if `$signed(a) < $signed(b)`.
  - `BGE` (`3'b101`): Taken if `$signed(a) >= $signed(b)`.
  - `BLTU` (`3'b110`): Taken if `a < b` (unsigned).
  - `BGEU` (`3'b111`): Taken if `a >= b` (unsigned).

---

### 7. Operand Forwarding Unit: [`forwarding_unit.v`](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/rtl/forwarding_unit.v)
* **Purpose:** Solves Read-After-Write (RAW) data hazards by bypassing newly computed results directly to the ALU inputs, avoiding execution stalls.
* **Priority Logic:**
  - **EX Hazard (Distance 1):** If the instruction currently in `EX/MEM` writes to a non-zero register matching `ID/EX.rs1`, `forward_a_o = FWD_EX` (`2'b10`).
  - **MEM Hazard (Distance 2):** If the instruction in `MEM/WB` writes to a matching register **AND** the EX hazard condition is false, `forward_a_o = FWD_MEM` (`2'b01`).
  - **No Hazard:** `forward_a_o = FWD_NONE` (`2'b00`).
  - Same symmetric priority equations govern `rs2` via `forward_b_o`.
* **Why the Priority Guard is Mandatory:** When back-to-back instructions write to the same register (e.g. `ADDI x7, x0, 100` followed by `ADDI x7, x0, 200`), both `EX/MEM` and `MEM/WB` contain pending writes to `x7`. The priority guard guarantees the newer value (`200` from `EX/MEM`) always overrides the older value (`100` from `MEM/WB`).

---

### 8. Hazard & Pipeline Control Unit: [`hazard_unit.v`](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/rtl/hazard_unit.v)
* **Purpose:** Detects control hazards (branches, jumps), data hazards (load-use and CSR-to-CSR stalls), Wishbone memory wait-states, and trap flushes, orchestrating pipeline register freeze and flush lines with strict priority: `trap_flush_i > mem_stall_i > redirect > load_use_hazard || csr_hazard`.
* **Control Actions:**
  1. **Trap / MRET Flush (`trap_flush_i`):**
     - Asserts `flush_if_id_o`, `flush_id_ex_o`, `flush_ex_mem_o`, and `flush_mem_wb_o`.
  2. **Memory Bus Wait-State (`mem_stall_i`):**
     - Freezes IF..MEM (`stall_pc_o`, `stall_if_id_o`, `stall_id_ex_o`, `stall_ex_mem_o`) and injects a bubble into MEM/WB (`flush_mem_wb_o`).
  3. **Control Hazards (`redirect = branch_taken_i || jal_i || jalr_i`):**
     - Assert `flush_if_id_o = 1` and `flush_id_ex_o = 1`.
     - Flushes the two instructions that were speculatively fetched behind the branch/jump.
  4. **Load-Use & CSR-to-CSR Hazards (Phase 2 / Phase 3):**
     - Load-use: when `if_id_valid_i && id_ex_mem_read_i && (id_ex_rd_i != 5'd0)` matches `if_id_rs1_i` (`if_id_rs1_used_i`) or `if_id_rs2_i` (`if_id_rs2_used_i`).
     - CSR hazard (Rule F1): when `if_id_valid_i && if_id_csr_en_i && (id_ex_csr_we_i || ex_mem_csr_we_i)`.
     - Assert `stall_pc_o = 1`, `stall_if_id_o = 1`, and `flush_id_ex_o = 1` (injects a NOP bubble into Execute).

---

### 9. Pipeline Register Modules
* **[`pipe_if_id.v`](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/rtl/pipe_if_id.v):**
  - Isolates Instruction Fetch from Decode and aligns `pc_o` with 1-cycle synchronous instruction memory (`imem_inst_i` from OpenRAM Port 1).
  - Includes an internal skid buffer (`hold_valid`, `hold_inst`) to capture `inst_i` during the first cycle of `stall_i`, and gates `inst_o` to `32'h00000013` (`NOP`) whenever `!valid_o`.
  - On `flush_i`, synchronously clears `valid_o`, `pc_o`, `hold_valid`, and `hold_inst`.
* **[`pipe_id_ex.v`](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/rtl/pipe_id_ex.v):**
  - Carries `valid_i`, decoded register addresses (`rs1`, `rs2`, `rd`), immediate constants, register data, and all control signals from Decode to Execute.
  - On `stall_i` (during `mem_stall`), latches `fwd_rs1_data_i` and `fwd_rs2_data_i` so any WB-stage forwarded operands survive MEM/WB bubbling.
  - On `flush_i`, resets `valid_o <= 0` and all control signals (`reg_write <= 0`, `mem_write <= 0`, `branch <= 0`), safely converting the bubble into a non-destructive NOP.
* **[`pipe_ex_mem.v`](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/rtl/pipe_ex_mem.v):**
  - Carries `valid_i`, `pc_i`, `inst_i`, `next_pc_i`, computed ALU result, store data (from forwarded `rs2`), target register `rd`, return PC (`pc_plus_4_i`), and memory/CSR/trap control signals to the Memory stage (supports `stall_i` and `flush_i`).
* **[`pipe_mem_wb.v`](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/rtl/pipe_mem_wb.v):**
  - Carries `valid_i`, `pc_i`, `inst_i`, `next_pc_i`, ALU result, memory read data, return PC, `rd`, and CSR/trap state to the Writeback stage (supports `flush_i`).

---

### 10. Core Datapath Top Level: [`rv32i_core.v`](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/rtl/rv32i_core.v)
* **Purpose:** Integrates all individual modules into an end-to-end 5-stage CPU core.
* **External Interfaces:**
  - `imem_addr_o [31:0]`: Instruction fetch address driven by `pc_reg` (1-cycle synchronous read returned on `imem_inst_i`).
  - `imem_inst_i [31:0]`: Instruction data returned from synchronous instruction memory.
  - `dmem_addr_o`, `dmem_wdata_o`, `dmem_sel_o`, `dmem_we_o`, `dmem_re_o`, `dmem_funct3_o`, `dmem_misaligned_o`, `dmem_rdata_i`, `dmem_ack_i`: Data memory interface with synchronous Wishbone wait-state handshake (`mem_stall = (dmem_re_o || dmem_we_o) && !dmem_ack_i`).
  - `retire_valid_o`, `retire_reg_write_o`, `retire_pc_o`, `retire_inst_o`, `retire_rd_o`, `retire_wdata_o`: Complete retirement probe for Spike lockstep co-simulation (`retire_valid_o = wb_valid && !wb_trap_valid` asserts for every committed instruction; `retire_reg_write_o` qualifies GPR writes with `wb_reg_write && wb_rd_addr != 5'd0`).

---

## 3. Comprehensive Pipeline Interconnection Matrix

The table below outlines how signals route between the physical modules across each pipeline boundary:

| Source Module | Output Signal | Target Module(s) | Target Port(s) | Function / Description |
| :--- | :--- | :--- | :--- | :--- |
| `rv32i_core` | `pc_reg` | External / `pipe_if_id` | `imem_addr_o`, `pc_i` | Drives instruction memory and passes PC into pipeline. |
| External | `imem_inst_i` | `pipe_if_id` | `inst_i` | Fetched instruction fed into Fetch/Decode register. |
| `pipe_if_id` | `inst_o [31:0]` | `decoder`, `imm_gen`, `regfile`, `hazard_unit` | `inst_i`, `rs1_addr_i`, `rs2_addr_i` | Broadcasts instruction bitfields across Decode stage. |
| `decoder` | `alu_op_o`, `alu_src_*` | `pipe_id_ex` | `alu_op_i`, `alu_src_*` | Registers control vectors for Execute stage. |
| `regfile` | `rs1_data_o`, `rs2_data_o` | `pipe_id_ex` | `rs1_data_i`, `rs2_data_i` | Passes raw register values into Decode/Execute boundary. |
| `imm_gen` | `imm_o [31:0]` | `pipe_id_ex` | `imm_i` | Passes sign-extended constant into Execute stage. |
| `forwarding_unit`| `forward_a_o [1:0]` | `rv32i_core` (Mux A) | `forward_a` | Controls bypass selection for Operand A: raw vs EX vs MEM. |
| `forwarding_unit`| `forward_b_o [1:0]` | `rv32i_core` (Mux B) | `forward_b` | Controls bypass selection for Operand B: raw vs EX vs MEM. |
| `alu` | `result_o [31:0]` | `pipe_ex_mem`, `forwarding_unit` | `alu_result_i` | Feeds ALU result to Memory stage and EX forwarding bus. |
| `branch_unit` | `branch_taken_o` | `hazard_unit`, `rv32i_core` | `branch_taken_i` | Signals branch condition satisfied; triggers PC redirection and flushes. |
| `hazard_unit` | `flush_if_id_o` | `pipe_if_id` | `flush_i` | Injects NOP into IF/ID register on control hazard. |
| `hazard_unit` | `flush_id_ex_o` | `pipe_id_ex` | `flush_i` | Injects bubble (clears controls) into ID/EX register on branch/stall. |
| `pipe_ex_mem` | `alu_result_o` | `pipe_mem_wb`, `forwarding_unit` | `alu_result_i`, `mem_alu_result` | Supplies MEM stage and EX-to-EX forwarding path. |
| `pipe_mem_wb` | `alu_result_o`, `mem_rdata_o` | `rv32i_core` (WB Mux) | `wb_alu_result`, `wb_mem_rdata` | Feeds Writeback multiplexer. |
| `rv32i_core` | `wb_data` | `regfile`, `forwarding_unit` | `rd_data_i` | Commits final result to register file and supplies MEM-to-EX forwarding path. |

---

## 4. Verification Suite & Reproducibility

### Simulation Files
* **[`tb_alu.v`](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/tb/tb_alu.v):** Standalone unit test for the ALU verifying all 10 operations, arithmetic sign extensions, signed comparison boundaries, and zero-flag assertion.
* **[`tb_regfile.v`](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/tb/tb_regfile.v):** Standalone unit test for the register file verifying independent dual reads, synchronous writes, immutable zero on `x0`, and internal same-cycle forwarding.
* **[`tb_datapath.v`](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/tb/tb_datapath.v):** Full-core self-checking testbench using 1-cycle synchronous `imem` and `dmem` models (17/17 checks clean, 0 errors):
  - Back-to-back EX-to-EX forwarding (distance 1 RAW hazard).
  - MEM-to-EX forwarding across a bubble (distance 2 RAW hazard).
  - Simultaneous EX and MEM hazards proving EX priority.
  - Branch taken with synchronous 2-stage pipeline flush.
  - Branch not taken sequential execution.
  - JAL/JALR jumps with link register save and trailing pipeline flush.
  - `FENCE` and `WFI` non-trapping NOP execution.
  - Complete `retire_valid_o` coverage across GPR writes (21), branches (3), stores (1), `rd=x0` instructions (2), `FENCE` (1), `WFI` (1), and 0 flushed retires.
  - `LW -> BEQ` load-use stall combined with branch flush under synchronous memory timing.
* **[`run_sim.bat`](file:///C:/Users/prakh/.gemini/antigravity/scratch/rv32i_core/sim/run_sim.bat):** Automated build and execution batch script. Compiles all 5 suites (`tb_alu`, `tb_regfile`, `tb_datapath`, `tb_memory`, `tb_traps`) with `iverilog -Wall` and executes them in Icarus Verilog (`vvp`). 
