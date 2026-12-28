# Step 0 Review: Pre-Fix vs Current Unified Diffs

- **Pre-fix baseline**: Reconstructed from `transcript_full.jsonl` (state prior to `2026-12-05T11:55:00Z` / `17:25` IST; cross-verified 100% line-for-line against `read_file` snapshots at `2026-11-18T18:10-18:11Z` and compiled/simulated cleanly with `iverilog -Wall`).
- **Snapshot directory**: `C:\Users\prakh\.gemini\antigravity\brain\4c74e2d4-afc3-475f-8882-437a0fbbcda2\scratch\pre_fix_snapshot\`
- **Current directory**: `C:\Users\prakh\.gemini\antigravity\scratch\rv32i_core\`
- **Diff tool**: Python `difflib.unified_diff(..., n=3)` with line endings normalized (`CRLF` -> `LF`).

## Summary of Target 15 Files

| # | File | Pre-fix Lines | Current Lines | +Added | -Removed | Unified Diff Lines |
|---|------|---------------|---------------|--------|----------|--------------------|
| 1 | `rtl/sram_openram_1kb.v` | 45 | 52 | +20 | -13 | 59 |
| 2 | `rtl/wb_sram_adapter.v` | 46 | 53 | +10 | -3 | 31 |
| 3 | `rtl/wb_intercon.v` | 94 | 94 | +0 | -0 | 0 (identical) |
| 4 | `rtl/clint.v` | 78 | 79 | +44 | -43 | 114 |
| 5 | `rtl/pipe_if_id.v` | 35 | 47 | +23 | -11 | 52 |
| 6 | `rtl/pipe_id_ex.v` | 140 | 150 | +10 | -0 | 52 |
| 7 | `rtl/hazard_unit.v` | 70 | 88 | +21 | -3 | 71 |
| 8 | `rtl/rv32i_core.v` | 639 | 686 | +74 | -27 | 316 |
| 9 | `rtl/rv32i_soc_top.v` | 205 | 220 | +18 | -3 | 58 |
| 10 | `rtl/pipe_ex_mem.v` | 112 | 121 | +10 | -1 | 50 |
| 11 | `rtl/pipe_mem_wb.v` | 100 | 108 | +8 | -0 | 38 |
| 12 | `rtl/decoder.v` | 213 | 222 | +9 | -0 | 23 |
| 13 | `rtl/rv32i_defs.vh` | 71 | 72 | +1 | -0 | 10 |
| 14 | `tb/tb_traps.v` | 285 | 427 | +192 | -50 | 353 |
| 15 | `tb/tb_datapath.v` | 189 | 298 | +169 | -60 | 337 |

## Other RTL & TB Files (Sanity Check)

| File | Pre-fix Lines | Current Lines | +Added | -Removed | Unified Diff Lines |
|------|---------------|---------------|--------|----------|--------------------|
| `rtl/alu.v` | 30 | 30 | +0 | -0 | 0 (identical) |
| `rtl/regfile.v` | 41 | 41 | +0 | -0 | 0 (identical) |
| `rtl/imm_gen.v` | 52 | 52 | +0 | -0 | 0 (identical) |
| `rtl/branch_unit.v` | 23 | 23 | +0 | -0 | 0 (identical) |
| `rtl/forwarding_unit.v` | 42 | 42 | +0 | -0 | 0 (identical) |
| `rtl/csr_file.v` | 127 | 127 | +0 | -0 | 0 (identical) |
| `rtl/load_store_unit.v` | 114 | 114 | +0 | -0 | 0 (identical) |
| `tb/tb_alu.v` | 95 | 96 | +1 | -0 | 10 |
| `tb/tb_regfile.v` | 104 | 105 | +1 | -0 | 10 |
| `tb/tb_memory.v` | 205 | 254 | +56 | -7 | 120 |

---

## Full Unified Diffs (15 Target Files)

### 1. `rtl/sram_openram_1kb.v`

Pre-fix: 45 lines | Current: 52 lines | +20 / -13 | Total diff lines: 59

```diff
--- pre_fix_snapshot/rtl/sram_openram_1kb.v
+++ current/rtl/sram_openram_1kb.v
@@ -8,13 +8,13 @@
     input  wire [3:0]  wmask0,     // byte write masks
     input  wire [7:0]  addr0,      // 256 words
     input  wire [31:0] din0,
-    output wire [31:0] dout0,
+    output reg  [31:0] dout0,
 
     // Port 1: Read-only (Instruction SRAM)
     input  wire        clk1,
     input  wire        csb1,       // active low chip select
     input  wire [7:0]  addr1,
-    output wire [31:0] dout1
+    output reg  [31:0] dout1
 );
 
     reg [31:0] mem [0:255];
@@ -24,22 +24,29 @@
         for (i = 0; i < 256; i = i + 1) begin
             mem[i] = 32'd0;
         end
+        dout0 = 32'd0;
+        dout1 = 32'h00000013;
     end
 
-    // Port 0: Synchronous byte-masked writes
+    // Port 0: Synchronous byte-masked write / 1-cycle synchronous read
     always @(posedge clk0) begin
-        if (!csb0 && !web0) begin
-            if (wmask0[0]) mem[addr0][ 7: 0] <= din0[ 7: 0];
-            if (wmask0[1]) mem[addr0][15: 8] <= din0[15: 8];
-            if (wmask0[2]) mem[addr0][23:16] <= din0[23:16];
-            if (wmask0[3]) mem[addr0][31:24] <= din0[31:24];
+        if (!csb0) begin
+            if (!web0) begin
+                if (wmask0[0]) mem[addr0][ 7: 0] <= din0[ 7: 0];
+                if (wmask0[1]) mem[addr0][15: 8] <= din0[15: 8];
+                if (wmask0[2]) mem[addr0][23:16] <= din0[23:16];
+                if (wmask0[3]) mem[addr0][31:24] <= din0[31:24]; 
+            end else begin
+                dout0 <= mem[addr0];
+            end
         end
     end
 
-    // Port 0: Read output
-    assign dout0 = (!csb0) ? mem[addr0] : 32'd0;
-
-    // Port 1: Read output
-    assign dout1 = (!csb1) ? mem[addr1] : 32'h00000013;
+    // Port 1: 1-cycle synchronous read
+    always @(posedge clk1) begin
+        if (!csb1) begin
+            dout1 <= mem[addr1];
+        end
+    end
 
 endmodule
``` 

### 2. `rtl/wb_sram_adapter.v`

Pre-fix: 46 lines | Current: 53 lines | +10 / -3 | Total diff lines: 31

```diff
--- pre_fix_snapshot/rtl/wb_sram_adapter.v
+++ current/rtl/wb_sram_adapter.v
@@ -12,10 +12,10 @@
     input  wire        wb_stb_i,
     input  wire        wb_cyc_i,
     output wire [31:0] wb_dat_o,
-    output wire        wb_ack_o
+    output reg         wb_ack_o
 );
 
-    wire active = wb_cyc_i && wb_stb_i;
+    wire active = wb_rst_n_i && wb_cyc_i && wb_stb_i && !wb_ack_o;
 
     // OpenRAM Port 0 interface
     wire        csb0   = ~active;
@@ -40,7 +40,14 @@
         .dout1()
     );
  
+    always @(posedge wb_clk_i or negedge wb_rst_n_i) begin
+        if (!wb_rst_n_i) begin
+            wb_ack_o <= 1'b0;
+        end else begin
+            wb_ack_o <= active;
+        end
+    end
+
     assign wb_dat_o = dout0;
-    assign wb_ack_o = active;
 
 endmodule
```

### 3. `rtl/wb_intercon.v`

**0 diff lines** — file is byte-for-byte identical (after newline normalization) to the pre-fix snapshot.

### 4. `rtl/clint.v`

Pre-fix: 78 lines | Current: 79 lines | +44 / -43 | Total diff lines: 114

```diff
--- pre_fix_snapshot/rtl/clint.v
+++ current/rtl/clint.v
@@ -12,7 +12,7 @@
     input  wire        wb_stb_i,
     input  wire        wb_cyc_i,
     output reg  [31:0] wb_dat_o,
-    output wire        wb_ack_o,
+    output reg         wb_ack_o,
 
     output wire        timer_irq_o
 );
@@ -20,59 +20,60 @@
     reg [63:0] mtime;
     reg [63:0] mtimecmp;
 
-    wire active = wb_cyc_i && wb_stb_i;
+    wire active = rst_n && wb_cyc_i && wb_stb_i && !wb_ack_o;
 
-    // Free-running timer & Wishbone memory-mapped writes
+    // Free-running timer & Wishbone synchronous read/write
     always @(posedge clk or negedge rst_n) begin
         if (!rst_n) begin
             mtime    <= 64'd0;
             mtimecmp <= 64'hFFFF_FFFF_FFFF_FFFF;
+            wb_dat_o <= 32'd0;
+            wb_ack_o <= 1'b0;
         end else begin
-            mtime <= mtime + 64'd1;
+            mtime    <= mtime + 64'd1;
+            wb_ack_o <= active;
 
-            if (active && wb_we_i) begin
-                case (wb_adr_i[3:2])
-                    2'b00: begin // mtime [31:0]
-                        if (wb_sel_i[0]) mtime[ 7: 0] <= wb_dat_i[ 7: 0];
-                        if (wb_sel_i[1]) mtime[15: 8] <= wb_dat_i[15: 8];
-                        if (wb_sel_i[2]) mtime[23:16] <= wb_dat_i[23:16];
-                        if (wb_sel_i[3]) mtime[31:24] <= wb_dat_i[31:24];
-                    end
-                    2'b01: begin // mtime [63:32]
-                        if (wb_sel_i[0]) mtime[39:32] <= wb_dat_i[ 7: 0];
-                        if (wb_sel_i[1]) mtime[47:40] <= wb_dat_i[15: 8];
-                        if (wb_sel_i[2]) mtime[55:48] <= wb_dat_i[23:16];
-                        if (wb_sel_i[3]) mtime[63:56] <= wb_dat_i[31:24];
-                    end
-                    2'b10: begin // mtimecmp [31:0]
-                        if (wb_sel_i[0]) mtimecmp[ 7: 0] <= wb_dat_i[ 7: 0];
-                        if (wb_sel_i[1]) mtimecmp[15: 8] <= wb_dat_i[15: 8];
-                        if (wb_sel_i[2]) mtimecmp[23:16] <= wb_dat_i[23:16];
-                        if (wb_sel_i[3]) mtimecmp[31:24] <= wb_dat_i[31:24];
-                    end
-                    2'b11: begin // mtimecmp [63:32]
-                        if (wb_sel_i[0]) mtimecmp[39:32] <= wb_dat_i[ 7: 0];
-                        if (wb_sel_i[1]) mtimecmp[47:40] <= wb_dat_i[15: 8];
-                        if (wb_sel_i[2]) mtimecmp[55:48] <= wb_dat_i[23:16];
-                        if (wb_sel_i[3]) mtimecmp[63:56] <= wb_dat_i[31:24];
-                    end
-                endcase
+            if (active) begin
+                if (wb_we_i) begin
+                    case (wb_adr_i[3:2])
+                        2'b00: begin // mtime [31:0]
+                            if (wb_sel_i[0]) mtime[ 7: 0] <= wb_dat_i[ 7: 0];
+                            if (wb_sel_i[1]) mtime[15: 8] <= wb_dat_i[15: 8];
+                            if (wb_sel_i[2]) mtime[23:16] <= wb_dat_i[23:16];
+                            if (wb_sel_i[3]) mtime[31:24] <= wb_dat_i[31:24];
+                        end
+                        2'b01: begin // mtime [63:32]
+                            if (wb_sel_i[0]) mtime[39:32] <= wb_dat_i[ 7: 0];
+                            if (wb_sel_i[1]) mtime[47:40] <= wb_dat_i[15: 8];
+                            if (wb_sel_i[2]) mtime[55:48] <= wb_dat_i[23:16];
+                            if (wb_sel_i[3]) mtime[63:56] <= wb_dat_i[31:24];
+                        end
+                        2'b10: begin // mtimecmp [31:0]
+                            if (wb_sel_i[0]) mtimecmp[ 7: 0] <= wb_dat_i[ 7: 0];
+                            if (wb_sel_i[1]) mtimecmp[15: 8] <= wb_dat_i[15: 8];
+                            if (wb_sel_i[2]) mtimecmp[23:16] <= wb_dat_i[23:16];
+                            if (wb_sel_i[3]) mtimecmp[31:24] <= wb_dat_i[31:24];
+                        end
+                        2'b11: begin // mtimecmp [63:32]
+                            if (wb_sel_i[0]) mtimecmp[39:32] <= wb_dat_i[ 7: 0];
+                            if (wb_sel_i[1]) mtimecmp[47:40] <= wb_dat_i[15: 8];
+                            if (wb_sel_i[2]) mtimecmp[55:48] <= wb_dat_i[23:16];
+                            if (wb_sel_i[3]) mtimecmp[63:56] <= wb_dat_i[31:24];
+                        end
+                    endcase
+                end else begin
+                    case (wb_adr_i[3:2])
+                        2'b00:   wb_dat_o <= mtime[31:0];
+                        2'b01:   wb_dat_o <= mtime[63:32];
+                        2'b10:   wb_dat_o <= mtimecmp[31:0];
+                        2'b11:   wb_dat_o <= mtimecmp[63:32];
+                        default: wb_dat_o <= 32'd0;
+                    endcase
+                end
             end
         end
     end
 
-    // Wishbone Reads
-    always @(*) begin
-        case (wb_adr_i[3:2])
-            2'b00:   wb_dat_o = mtime[31:0];
-            2'b01:   wb_dat_o = mtime[63:32];
-            2'b10:   wb_dat_o = mtimecmp[31:0];
-            2'b11:   wb_dat_o = mtimecmp[63:32];
-            default: wb_dat_o = 32'd0;
-        endcase
-    end
-
-    assign wb_ack_o    = active;
     assign timer_irq_o = (mtime >= mtimecmp);
 
 endmodule
```

### 5. `rtl/pipe_if_id.v`

Pre-fix: 35 lines | Current: 47 lines | +23 / -11 | Total diff lines: 52

```diff
--- pre_fix_snapshot/rtl/pipe_if_id.v
+++ current/rtl/pipe_if_id.v
@@ -10,26 +10,38 @@
     input  wire [31:0] inst_i,
 
     output reg  [31:0] pc_o,
-    output reg  [31:0] inst_o,
+    output wire [31:0] inst_o,
     output reg         valid_o
 );
 
     localparam [31:0] NOP = 32'h00000013; // addi x0, x0, 0
 
+    reg        hold_valid;
+    reg [31:0] hold_inst;
+
     always @(posedge clk or negedge rst_n) begin
         if (!rst_n) begin
-            pc_o    <= 32'd0;
-            inst_o  <= NOP;
-            valid_o <= 1'b0;
+            pc_o       <= 32'd0;
+            valid_o    <= 1'b0;
+            hold_valid <= 1'b0;
+            hold_inst  <= NOP;
         end else if (flush_i) begin
-            pc_o    <= 32'd0;
-            inst_o  <= NOP;
-            valid_o <= 1'b0;
-        end else if (!stall_i) begin
-            pc_o    <= pc_i;
-            inst_o  <= inst_i;
-            valid_o <= 1'b1;
+            pc_o       <= 32'd0;
+            valid_o    <= 1'b0;
+            hold_valid <= 1'b0;
+            hold_inst  <= NOP;
+        end else if (stall_i) begin
+            if (!hold_valid) begin
+                hold_valid <= 1'b1;
+                hold_inst  <= inst_i;
+            end
+        end else begin
+            pc_o       <= pc_i;
+            valid_o    <= 1'b1;
+            hold_valid <= 1'b0;
         end
     end
 
+    assign inst_o = (!valid_o) ? NOP : (hold_valid ? hold_inst : inst_i);
+
 endmodule
```

### 6. `rtl/pipe_id_ex.v` 

Pre-fix: 140 lines | Current: 150 lines | +10 / -0 | Total diff lines: 52

```diff
--- pre_fix_snapshot/rtl/pipe_id_ex.v
+++ current/rtl/pipe_id_ex.v
@@ -4,6 +4,7 @@
 module pipe_id_ex (
     input  wire        clk,
     input  wire        rst_n,
+    input  wire        stall_i,
     input  wire        flush_i,
 
     // Instruction valid flag
@@ -11,8 +12,11 @@
 
     // Data signals
     input  wire [31:0] pc_i,
+    input  wire [31:0] inst_i,
     input  wire [31:0] rs1_data_i,
     input  wire [31:0] rs2_data_i,
+    input  wire [31:0] fwd_rs1_data_i,
+    input  wire [31:0] fwd_rs2_data_i,
     input  wire [31:0] imm_i,
     input  wire [4:0]  rs1_addr_i,
     input  wire [4:0]  rs2_addr_i,
@@ -44,6 +48,7 @@
     // Registered outputs
     output reg         valid_o,
     output reg  [31:0] pc_o,
+    output reg  [31:0] inst_o,
     output reg  [31:0] rs1_data_o,
     output reg  [31:0] rs2_data_o,
     output reg  [31:0] imm_o,
@@ -77,6 +82,7 @@
         if (!rst_n || flush_i) begin
             valid_o      <= 1'b0;
             pc_o         <= 32'd0;
+            inst_o       <= 32'h00000013;
             rs1_data_o   <= 32'd0;
             rs2_data_o   <= 32'd0;
             imm_o        <= 32'd0;
@@ -104,9 +110,13 @@
             trap_cause_o <= 31'd0;
             trap_pc_o    <= 32'd0;
             mret_o       <= 1'b0;
+        end else if (stall_i) begin
+            rs1_data_o   <= fwd_rs1_data_i;
+            rs2_data_o   <= fwd_rs2_data_i;
         end else begin
             valid_o      <= valid_i;
             pc_o         <= pc_i;
+            inst_o       <= inst_i;
             rs1_data_o   <= rs1_data_i;
             rs2_data_o   <= rs2_data_i;
             imm_o        <= imm_i;
```

### 7. `rtl/hazard_unit.v`

Pre-fix: 70 lines | Current: 88 lines | +21 / -3 | Total diff lines: 71

```diff
--- pre_fix_snapshot/rtl/hazard_unit.v
+++ current/rtl/hazard_unit.v
@@ -2,6 +2,7 @@
 
 module hazard_unit (
     // ID stage source registers & usage flags
+    input  wire        if_id_valid_i,
     input  wire        if_id_rs1_used_i,
     input  wire        if_id_rs2_used_i,
     input  wire [4:0]  if_id_rs1_i,
@@ -21,40 +22,57 @@
     input  wire        jal_i,
     input  wire        jalr_i,
 
+    // Memory bus wait-state stall in MEM
+    input  wire        mem_stall_i,
+
     // Trap or mret commit flush from WB
     input  wire        trap_flush_i,
 
     // Pipeline control outputs
     output reg         stall_pc_o,
     output reg         stall_if_id_o,
+    output reg         stall_id_ex_o,
+    output reg         stall_ex_mem_o,
     output reg         flush_if_id_o,
     output reg         flush_id_ex_o,
-    output reg         flush_ex_mem_o
+    output reg         flush_ex_mem_o,
+    output reg         flush_mem_wb_o
 );
 
     wire match_rs1 = if_id_rs1_used_i && (id_ex_rd_i == if_id_rs1_i);
     wire match_rs2 = if_id_rs2_used_i && (id_ex_rd_i == if_id_rs2_i);
 
-    wire load_use_hazard = id_ex_mem_read_i && (id_ex_rd_i != 5'd0) &&
+    wire load_use_hazard = if_id_valid_i && id_ex_mem_read_i && (id_ex_rd_i != 5'd0) &&
                            (match_rs1 || match_rs2);
 
     // Rule F1: Stall ID if reading a CSR while a CSR write is in flight
-    wire csr_hazard = if_id_csr_en_i && (id_ex_csr_we_i || ex_mem_csr_we_i);
+    wire csr_hazard = if_id_valid_i && if_id_csr_en_i && (id_ex_csr_we_i || ex_mem_csr_we_i);
 
     wire redirect = branch_taken_i || jal_i || jalr_i;
 
     always @(*) begin
         stall_pc_o     = 1'b0;
         stall_if_id_o  = 1'b0;
+        stall_id_ex_o  = 1'b0;
+        stall_ex_mem_o = 1'b0;
         flush_if_id_o  = 1'b0;
         flush_id_ex_o  = 1'b0;
         flush_ex_mem_o = 1'b0;
+        flush_mem_wb_o = 1'b0;
 
         if (trap_flush_i) begin
             // Trap commit / mret: flush all in-flight pipeline stages
             flush_if_id_o  = 1'b1;
             flush_id_ex_o  = 1'b1;
             flush_ex_mem_o = 1'b1;
+            flush_mem_wb_o = 1'b1;
+        end else if (mem_stall_i) begin
+            // Wishbone wait-state: freeze IF..MEM and bubble WB
+            stall_pc_o     = 1'b1;
+            stall_if_id_o  = 1'b1;
+            stall_id_ex_o  = 1'b1;
+            stall_ex_mem_o = 1'b1;
+            flush_mem_wb_o = 1'b1;
         end else if (redirect) begin
             // Control hazard: flush mispredicted / trailing instructions
             flush_if_id_o  = 1'b1;
```
 
### 8. `rtl/rv32i_core.v`

Pre-fix: 639 lines | Current: 686 lines | +74 / -27 | Total diff lines: 316

```diff
--- pre_fix_snapshot/rtl/rv32i_core.v
+++ current/rtl/rv32i_core.v
@@ -18,6 +18,7 @@
     output wire [2:0]  dmem_funct3_o,
     output wire        dmem_misaligned_o,
     input  wire [31:0] dmem_rdata_i,
+    input  wire        dmem_ack_i,
 
     // External Interrupt Inputs
     input  wire        timer_irq_i,
@@ -25,7 +26,9 @@
 
     // Instruction retirement probe for verification
     output wire        retire_valid_o,
+    output wire        retire_reg_write_o,
     output wire [31:0] retire_pc_o,
+    output wire [31:0] retire_inst_o,
     output wire [4:0]  retire_rd_o,
     output wire [31:0] retire_wdata_o
 );
@@ -33,9 +36,13 @@
     // Hazard control wires
     wire stall_pc;
     wire stall_if_id;
+    wire stall_id_ex;
+    wire stall_ex_mem;
     wire flush_if_id;
     wire flush_id_ex;
     wire flush_ex_mem;
+    wire flush_mem_wb;
+    wire mem_stall;
 
     // IF stage wires
     reg  [31:0] pc_reg;
@@ -78,14 +85,19 @@
     wire [30:0] id_trap_cause = (id_illegal_inst) ? `TRAP_ILLEGAL_INST : `TRAP_ECALL_MMODE;
     wire [31:0] id_trap_pc    = id_pc;
 
-    wire id_safe_reg_write = id_reg_write && !id_trap_valid;
-    wire id_safe_mem_read  = id_mem_read  && !id_trap_valid;
-    wire id_safe_mem_write = id_mem_write && !id_trap_valid;
-    wire id_safe_csr_en    = id_csr_en    && !id_trap_valid;
+    wire id_safe_reg_write = id_valid && id_reg_write && !id_trap_valid;
+    wire id_safe_mem_read  = id_valid && id_mem_read  && !id_trap_valid;
+    wire id_safe_mem_write = id_valid && id_mem_write && !id_trap_valid;
+    wire id_safe_csr_en    = id_valid && id_csr_en    && !id_trap_valid;
+    wire id_safe_branch    = id_valid && id_branch    && !id_trap_valid;
+    wire id_safe_jal       = id_valid && id_jal       && !id_trap_valid;
+    wire id_safe_jalr      = id_valid && id_jalr      && !id_trap_valid;
+    wire id_safe_mret      = id_valid && id_mret      && !id_trap_valid;
 
     // EX stage wires
     wire        ex_valid;
     wire [31:0] ex_pc;
+    wire [31:0] ex_inst;
     wire [31:0] ex_rs1_data;
     wire [31:0] ex_rs2_data;
     wire [31:0] ex_imm;
@@ -118,6 +130,7 @@
     wire [1:0]  forward_b;
     reg  [31:0] fwd_rs1_data;
     reg  [31:0] fwd_rs2_data;
+    wire [31:0] mem_fwd_data;
     reg  [31:0] alu_in_a;
     wire [31:0] alu_in_b;
     wire [31:0] ex_alu_result;
@@ -130,15 +143,18 @@
 
     wire [31:0] jump_target = (ex_jalr) ? ex_jalr_target : ex_branch_target;
     wire jump_taken = (ex_branch_taken || ex_jal || ex_jalr);
-    wire ex_inst_misaligned = jump_taken && (jump_target[1:0] != 2'b00);
-
-    wire ex_trap_valid_out = ex_trap_valid || (ex_valid && ex_inst_misaligned);
+    wire ex_inst_misaligned = ex_valid && jump_taken && (jump_target[1:0] != 2'b00);
+
+    wire ex_trap_valid_out = ex_trap_valid || ex_inst_misaligned;
     wire [30:0] ex_trap_cause_out = (ex_trap_valid) ? ex_trap_cause : `TRAP_INST_ADDR_MISALIGNED;
     wire [31:0] ex_trap_pc_out    = (ex_trap_valid) ? ex_trap_pc : ex_pc;
 
     wire safe_branch_taken = ex_branch_taken && !ex_trap_valid_out;
     wire safe_jal          = ex_jal && !ex_trap_valid_out;
     wire safe_jalr         = ex_jalr && !ex_trap_valid_out;
+    wire [31:0] ex_next_pc = (safe_branch_taken || safe_jal) ? ex_branch_target :
+                             (safe_jalr)                     ? ex_jalr_target   :
+                                                               ex_pc_plus_4;
 
     // CSR Execute Unit
     wire [31:0] csr_rdata;
@@ -171,6 +187,8 @@
     // MEM stage wires
     wire        mem_valid;
     wire [31:0] mem_pc;
+    wire [31:0] mem_inst;
+    wire [31:0] mem_next_pc;
     wire [31:0] mem_alu_result;
     wire [31:0] mem_rs2_data;
     wire [4:0]  mem_rd_addr;
@@ -203,6 +221,8 @@
     // WB stage wires
     wire        wb_valid;
     wire [31:0] wb_pc;
+    wire [31:0] wb_inst;
+    wire [31:0] wb_next_pc;
     wire [31:0] wb_alu_result;
     wire [31:0] wb_mem_rdata;
     wire [31:0] wb_pc_plus_4;
@@ -250,15 +270,16 @@
             commit_trap_pc           = wb_trap_pc;
         end else if (wb_valid && wb_mret) begin
             commit_mret_valid        = 1'b1;
-        end else if (wb_valid && timer_interrupt_pending) begin
+        end else if (wb_valid && timer_interrupt_pending && !wb_csr_we) begin
             commit_trap_valid        = 1'b1;
             commit_trap_is_interrupt = 1'b1;
             commit_trap_cause        = `TRAP_TIMER_IRQ;
-            commit_trap_pc           = wb_pc;
+            commit_trap_pc           = wb_next_pc;
         end
     end
 
-    wire trap_flush_all = commit_trap_valid || commit_mret_valid;
+    wire commit_sync_trap = wb_valid && wb_trap_valid;
+    wire trap_flush_all   = commit_trap_valid || commit_mret_valid;
 
     // =========================================================================
     // 1. IF Stage (Instruction Fetch & PC Redirect)
@@ -336,7 +357,7 @@
         .rs1_data_o(id_rs1_data),
         .rs2_addr_i(id_rs2_addr),
         .rs2_data_o(id_rs2_data),
-        .reg_write_i(wb_reg_write && !commit_trap_valid),
+        .reg_write_i(wb_reg_write && !commit_sync_trap),
         .rd_addr_i(wb_rd_addr),
         .rd_data_i(wb_data)
     );
@@ -347,11 +368,12 @@
     );
 
     hazard_unit u_hazard_unit (
+        .if_id_valid_i(id_valid),
         .if_id_rs1_used_i(id_rs1_used),
         .if_id_rs2_used_i(id_rs2_used),
         .if_id_rs1_i(id_rs1_addr),
         .if_id_rs2_i(id_rs2_addr),
-        .if_id_csr_en_i(id_csr_en),
+        .if_id_csr_en_i(id_safe_csr_en),
         .id_ex_mem_read_i(ex_mem_read),
         .id_ex_rd_i(ex_rd_addr),
         .id_ex_csr_we_i(ex_csr_we),
@@ -359,22 +381,30 @@
         .branch_taken_i(safe_branch_taken),
         .jal_i(safe_jal),
         .jalr_i(safe_jalr),
+        .mem_stall_i(mem_stall),
         .trap_flush_i(trap_flush_all),
         .stall_pc_o(stall_pc),
         .stall_if_id_o(stall_if_id),
+        .stall_id_ex_o(stall_id_ex),
+        .stall_ex_mem_o(stall_ex_mem),
         .flush_if_id_o(flush_if_id),
         .flush_id_ex_o(flush_id_ex),
-        .flush_ex_mem_o(flush_ex_mem)
+        .flush_ex_mem_o(flush_ex_mem),
+        .flush_mem_wb_o(flush_mem_wb)
     );
 
     pipe_id_ex u_pipe_id_ex (
         .clk(clk),
         .rst_n(rst_n),
+        .stall_i(stall_id_ex),
         .flush_i(flush_id_ex),
         .valid_i(id_valid),
         .pc_i(id_pc),
+        .inst_i(id_inst),
         .rs1_data_i(id_rs1_data),
         .rs2_data_i(id_rs2_data),
+        .fwd_rs1_data_i(fwd_rs1_data),
+        .fwd_rs2_data_i(fwd_rs2_data),
         .imm_i(id_imm),
         .rs1_addr_i(id_rs1_addr),
         .rs2_addr_i(id_rs2_addr),
@@ -387,9 +417,9 @@
         .mem_read_i(id_safe_mem_read),
         .mem_write_i(id_safe_mem_write),
         .wb_src_i(id_wb_src),
-        .branch_i(id_branch),
-        .jal_i(id_jal),
-        .jalr_i(id_jalr),
+        .branch_i(id_safe_branch),
+        .jal_i(id_safe_jal),
+        .jalr_i(id_safe_jalr),
         .csr_en_i(id_safe_csr_en),
         .csr_op_i(id_csr_op),
         .csr_addr_i(id_csr_addr),
@@ -397,10 +427,11 @@
         .trap_valid_i(id_trap_valid),
         .trap_cause_i(id_trap_cause),
         .trap_pc_i(id_trap_pc),
-        .mret_i(id_mret),
+        .mret_i(id_safe_mret),
 
         .valid_o(ex_valid),
         .pc_o(ex_pc),
+        .inst_o(ex_inst),
         .rs1_data_o(ex_rs1_data),
         .rs2_data_o(ex_rs2_data),
         .imm_o(ex_imm),
@@ -443,9 +474,13 @@
         .forward_b_o(forward_b)
     );
 
+    assign mem_fwd_data = (mem_wb_src == `WB_SRC_CSR) ? mem_csr_rdata :
+                          (mem_wb_src == `WB_SRC_PC4) ? mem_pc_plus_4 :
+                                                        mem_alu_result;
+
     always @(*) begin
         case (forward_a)
-            `FWD_EX:  fwd_rs1_data = mem_alu_result;
+            `FWD_EX:  fwd_rs1_data = mem_fwd_data;
             `FWD_MEM: fwd_rs1_data = wb_data;
             default:  fwd_rs1_data = ex_rs1_data;
         endcase
@@ -453,7 +488,7 @@
 
     always @(*) begin
         case (forward_b)
-            `FWD_EX:  fwd_rs2_data = mem_alu_result;
+            `FWD_EX:  fwd_rs2_data = mem_fwd_data;
             `FWD_MEM: fwd_rs2_data = wb_data;
             default:  fwd_rs2_data = ex_rs2_data;
         endcase
@@ -487,9 +522,12 @@
     pipe_ex_mem u_pipe_ex_mem (
         .clk(clk),
         .rst_n(rst_n),
+        .stall_i(stall_ex_mem),
         .flush_i(flush_ex_mem),
         .valid_i(ex_valid),
         .pc_i(ex_pc),
+        .inst_i(ex_inst),
+        .next_pc_i(ex_next_pc),
         .alu_result_i(ex_alu_result),
         .rs2_data_i(fwd_rs2_data),
         .rd_addr_i(ex_rd_addr),
@@ -511,6 +549,8 @@
 
         .valid_o(mem_valid),
         .pc_o(mem_pc),
+        .inst_o(mem_inst),
+        .next_pc_o(mem_next_pc),
         .alu_result_o(mem_alu_result),
         .rs2_data_o(mem_rs2_data),
         .rd_addr_o(mem_rd_addr),
@@ -539,8 +579,8 @@
         .funct3_i(mem_funct3),
         .addr_i(mem_alu_result),
         .wdata_i(mem_rs2_data),
-        .mem_read_i(mem_mem_read && !mem_trap_valid),
-        .mem_write_i(mem_mem_write && !mem_trap_valid),
+        .mem_read_i(mem_valid && mem_mem_read && !mem_trap_valid && !trap_flush_all),
+        .mem_write_i(mem_valid && mem_mem_write && !mem_trap_valid && !trap_flush_all),
         .rdata_raw_i(dmem_rdata_i),
 
         .dmem_addr_o(dmem_addr_o),
@@ -553,13 +593,16 @@
     );
 
     assign dmem_funct3_o = mem_funct3;
+    assign mem_stall     = (dmem_re_o || dmem_we_o) && !dmem_ack_i;
 
     pipe_mem_wb u_pipe_mem_wb (
         .clk(clk),
         .rst_n(rst_n),
-        .flush_i(trap_flush_all),
+        .flush_i(flush_mem_wb),
         .valid_i(mem_valid),
         .pc_i(mem_pc),
+        .inst_i(mem_inst),
+        .next_pc_i(mem_next_pc),
         .alu_result_i(mem_alu_result),
         .mem_rdata_i(mem_rdata_formatted), 
         .pc_plus_4_i(mem_pc_plus_4),
@@ -578,6 +621,8 @@
 
         .valid_o(wb_valid),
         .pc_o(wb_pc),
+        .inst_o(wb_inst),
+        .next_pc_o(wb_next_pc),
         .alu_result_o(wb_alu_result),
         .mem_rdata_o(wb_mem_rdata),
         .pc_plus_4_o(wb_pc_plus_4),
@@ -604,7 +649,7 @@
         .rst_n(rst_n),
         .raddr_i(ex_csr_addr),
         .rdata_o(csr_rdata),
-        .we_i(wb_csr_we && !commit_trap_valid),
+        .we_i(wb_csr_we && !commit_sync_trap),
         .waddr_i(wb_csr_addr),
         .wdata_i(wb_csr_wdata),
         .trap_valid_i(commit_trap_valid),
@@ -631,9 +676,11 @@
     end
 
     // Instruction Retirement Probe for Verification
-    assign retire_valid_o = wb_valid && wb_reg_write && (wb_rd_addr != 5'd0) && !commit_trap_valid;
-    assign retire_pc_o    = wb_pc;
-    assign retire_rd_o    = wb_rd_addr;
-    assign retire_wdata_o = wb_data;
+    assign retire_valid_o     = wb_valid && !wb_trap_valid;
+    assign retire_reg_write_o = wb_valid && !wb_trap_valid && wb_reg_write && (wb_rd_addr != 5'd0);
+    assign retire_pc_o        = wb_pc;
+    assign retire_inst_o      = wb_inst;
+    assign retire_rd_o        = (wb_reg_write && !wb_trap_valid) ? wb_rd_addr : 5'd0;
+    assign retire_wdata_o     = (wb_reg_write && !wb_trap_valid && (wb_rd_addr != 5'd0)) ? wb_data : 32'd0;
 
 endmodule
```

### 9. `rtl/rv32i_soc_top.v`

Pre-fix: 205 lines | Current: 220 lines | +18 / -3 | Total diff lines: 58

```diff
--- pre_fix_snapshot/rtl/rv32i_soc_top.v
+++ current/rtl/rv32i_soc_top.v
@@ -21,7 +21,9 @@
 
     // Instruction retirement probe for verification
     output wire        retire_valid_o,
+    output wire        retire_reg_write_o,
     output wire [31:0] retire_pc_o,
+    output wire [31:0] retire_inst_o,
     output wire [4:0]  retire_rd_o,
     output wire [31:0] retire_wdata_o
 );
@@ -54,7 +56,17 @@
     wire        s0_stb;
     wire        s0_cyc;
     wire [31:0] s0_dat_r;
-    wire        s0_ack = s0_stb && s0_cyc;
+    reg         s0_ack_reg;
+    wire        s0_active = rst_n && s0_cyc && s0_stb && !s0_ack_reg;
+    wire        s0_ack    = s0_ack_reg;
+
+    always @(posedge clk or negedge rst_n) begin
+        if (!rst_n) begin
+            s0_ack_reg <= 1'b0;
+        end else begin
+            s0_ack_reg <= s0_active;
+        end
+    end
 
     // Wishbone Slave 1 (D-SRAM)
     wire [31:0] s1_adr;
@@ -101,12 +113,15 @@
         .dmem_funct3_o(dmem_funct3),
         .dmem_misaligned_o(dmem_misaligned),
         .dmem_rdata_i(dmem_rdata),
+        .dmem_ack_i(wb_m_ack),
 
         .timer_irq_i(clint_timer_irq),
         .ext_irq_i(ext_irq_i),
 
         .retire_valid_o(retire_valid_o),
+        .retire_reg_write_o(retire_reg_write_o),
         .retire_pc_o(retire_pc_o),
+        .retire_inst_o(retire_inst_o),
         .retire_rd_o(retire_rd_o),
         .retire_wdata_o(retire_wdata_o)
     );
@@ -159,8 +174,8 @@
     sram_openram_1kb u_imem_sram (
         // Port 0: Bus programming / read
         .clk0(clk),
-        .csb0(~(s0_cyc && s0_stb)),
-        .web0(~(s0_cyc && s0_stb && s0_we)),
+        .csb0(~s0_active),
+        .web0(~(s0_active && s0_we)),
         .wmask0(s0_sel),
         .addr0(s0_adr[9:2]),
         .din0(s0_dat_w),
```

### 10. `rtl/pipe_ex_mem.v`

Pre-fix: 112 lines | Current: 121 lines | +10 / -1 | Total diff lines: 50

```diff
--- pre_fix_snapshot/rtl/pipe_ex_mem.v
+++ current/rtl/pipe_ex_mem.v
@@ -4,6 +4,7 @@
 module pipe_ex_mem (
     input  wire        clk,
     input  wire        rst_n,
+    input  wire        stall_i,
     input  wire        flush_i,
 
     // Instruction valid flag
@@ -11,6 +12,8 @@
 
     // Data signals
     input  wire [31:0] pc_i,
+    input  wire [31:0] inst_i,
+    input  wire [31:0] next_pc_i,
     input  wire [31:0] alu_result_i,
     input  wire [31:0] rs2_data_i,
     input  wire [4:0]  rd_addr_i,
@@ -37,6 +40,8 @@
     // Registered outputs
     output reg         valid_o,
     output reg  [31:0] pc_o,
+    output reg  [31:0] inst_o,
+    output reg  [31:0] next_pc_o,
     output reg  [31:0] alu_result_o,
     output reg  [31:0] rs2_data_o,
     output reg  [4:0]  rd_addr_o,
@@ -63,6 +68,8 @@
         if (!rst_n || flush_i) begin
             valid_o      <= 1'b0;
             pc_o         <= 32'd0;
+            inst_o       <= 32'h00000013;
+            next_pc_o    <= 32'd0;
             alu_result_o <= 32'd0;
             rs2_data_o   <= 32'd0;
             rd_addr_o    <= 5'd0;
@@ -83,9 +90,11 @@
             trap_cause_o <= 31'd0;
             trap_pc_o    <= 32'd0;
             mret_o       <= 1'b0;
-        end else begin
+        end else if (!stall_i) begin
             valid_o      <= valid_i;
             pc_o         <= pc_i;
+            inst_o       <= inst_i;
+            next_pc_o    <= next_pc_i;
             alu_result_o <= alu_result_i;
             rs2_data_o   <= rs2_data_i;
             rd_addr_o    <= rd_addr_i;
```

### 11. `rtl/pipe_mem_wb.v`

Pre-fix: 100 lines | Current: 108 lines | +8 / -0 | Total diff lines: 38

```diff
--- pre_fix_snapshot/rtl/pipe_mem_wb.v
+++ current/rtl/pipe_mem_wb.v
@@ -11,6 +11,8 @@
 
     // Data signals
     input  wire [31:0] pc_i,
+    input  wire [31:0] inst_i,
+    input  wire [31:0] next_pc_i,
     input  wire [31:0] alu_result_i,
     input  wire [31:0] mem_rdata_i,
     input  wire [31:0] pc_plus_4_i,
@@ -34,6 +36,8 @@
     // Registered outputs
     output reg         valid_o,
     output reg  [31:0] pc_o,
+    output reg  [31:0] inst_o,
+    output reg  [31:0] next_pc_o,
     output reg  [31:0] alu_result_o,
     output reg  [31:0] mem_rdata_o,
     output reg  [31:0] pc_plus_4_o,
@@ -57,6 +61,8 @@
         if (!rst_n || flush_i) begin
             valid_o      <= 1'b0;
             pc_o         <= 32'd0;
+            inst_o       <= 32'h00000013;
+            next_pc_o    <= 32'd0;
             alu_result_o <= 32'd0;
             mem_rdata_o  <= 32'd0;
             pc_plus_4_o  <= 32'd0;
@@ -77,6 +83,8 @@
         end else begin
             valid_o      <= valid_i;
             pc_o         <= pc_i;
+            inst_o       <= inst_i;
+            next_pc_o    <= next_pc_i;
             alu_result_o <= alu_result_i;
             mem_rdata_o  <= mem_rdata_i;
             pc_plus_4_o  <= pc_plus_4_i;
```

### 12. `rtl/decoder.v`

Pre-fix: 213 lines | Current: 222 lines | +9 / -0 | Total diff lines: 23

```diff
--- pre_fix_snapshot/rtl/decoder.v
+++ current/rtl/decoder.v
@@ -160,11 +160,20 @@
                 rs2_used_o  = 1'b1;
             end
 
+            `OPCODE_MISC_MEM: begin
+                // FENCE executes as a non-trapping NOP
+                rs1_used_o = 1'b0;
+                rs2_used_o = 1'b0;
+            end
+
             `OPCODE_SYSTEM: begin
                 if (funct3 == 3'b000) begin
                     case (funct12)
                         12'h000: begin
                             ecall_o = 1'b1;
+                        end
+                        12'h105: begin
+                            // WFI executes as a non-trapping NOP
                         end
                         12'h302: begin
                             mret_o = 1'b1;
```

### 13. `rtl/rv32i_defs.vh`

Pre-fix: 71 lines | Current: 72 lines | +1 / -0 | Total diff lines: 10

```diff
--- pre_fix_snapshot/rtl/rv32i_defs.vh
+++ current/rtl/rv32i_defs.vh
@@ -11,6 +11,7 @@
 `define OPCODE_JALR     7'b1100111 // Indirect jump
 `define OPCODE_LUI      7'b0110111 // Load upper immediate
 `define OPCODE_AUIPC    7'b0010111 // Add upper immediate to PC
+`define OPCODE_MISC_MEM 7'b0001111 // FENCE
 `define OPCODE_SYSTEM   7'b1110011 // CSR / Environment
 
 // ALU Control Operations (4-bit)
```

### 14. `tb/tb_traps.v`

Pre-fix: 285 lines | Current: 427 lines | +192 / -50 | Total diff lines: 353

```diff
--- pre_fix_snapshot/tb/tb_traps.v
+++ current/tb/tb_traps.v
@@ -16,12 +16,28 @@
     reg         ext_wb_ack;
 
     wire        retire_valid;
+    wire        retire_reg_write;
     wire [31:0] retire_pc;
+    wire [31:0] retire_inst;
     wire [4:0]  retire_rd;
     wire [31:0] retire_wdata;
 
     integer errors = 0;
     integer cycles = 0;
+
+    integer trap_cnt        = 0;
+    reg         trap_is_irq [0:15];
+    reg  [30:0] trap_cause  [0:15];
+    reg  [31:0] trap_pc     [0:15];
+
+    integer mret_retire_cnt  = 0;
+    integer fence_retire_cnt = 0;
+    integer wfi_retire_cnt   = 0;
+    integer rule_f2_ok_cnt   = 0;
+
+    reg [31:0] snap_ecall_mepc;
+    reg [31:0] snap_timer_mepc;
+    reg        snap_post_timer_seen = 1'b0;
 
     rv32i_soc_top dut (
         .clk(clk),
@@ -37,7 +53,9 @@
         .ext_wb_dat_i(ext_wb_dat_r),
         .ext_wb_ack_i(ext_wb_ack),
         .retire_valid_o(retire_valid),
+        .retire_reg_write_o(retire_reg_write),
         .retire_pc_o(retire_pc),
+        .retire_inst_o(retire_inst),
         .retire_rd_o(retire_rd),
         .retire_wdata_o(retire_wdata)
     );
@@ -45,9 +63,70 @@
     always #5 clk = ~clk;
 
     always @(posedge clk) begin
-        if (rst_n && retire_valid) begin
-            $display("[RETIRE] Cycle %0d | PC: 0x%08h | x%0d <= 0x%08h",
-                     cycles, retire_pc, retire_rd, retire_wdata);
+        if (rst_n) begin
+            if (dut.u_core.commit_trap_valid) begin
+                if (trap_cnt < 16) begin
+                    trap_is_irq[trap_cnt] <= dut.u_core.commit_trap_is_interrupt;
+                    trap_cause[trap_cnt]  <= dut.u_core.commit_trap_cause;
+                    trap_pc[trap_cnt]     <= dut.u_core.commit_trap_pc;
+                end
+                trap_cnt <= trap_cnt + 1;
+            end
+
+            if (retire_valid) begin
+                $display("[RETIRE] Cycle %0d | PC: 0x%08h | inst: 0x%08h | we=%0b x%0d <= 0x%08h",
+                         cycles, retire_pc, retire_inst, retire_reg_write, retire_rd, retire_wdata);
+
+                if (retire_pc == 32'h00000014 || retire_pc == 32'h0000001C ||
+                    retire_pc == 32'h00000028 || retire_pc == 32'h00000040 ||
+                    retire_pc == 32'h000000AC) begin
+                    $display("[FAIL] Trapping instruction asserted retire_valid_o at PC 0x%08h", retire_pc);
+                    errors = errors + 1;
+                end
+
+                if (retire_inst == 32'h30200073) begin
+                    if (retire_reg_write || retire_rd != 5'd0) begin
+                        $display("[FAIL] MRET retire asserted reg_write or rd!=0");
+                        errors = errors + 1;
+                    end
+                    mret_retire_cnt = mret_retire_cnt + 1;
+                end
+
+                if (retire_pc == 32'h00000074 && retire_inst == 32'h0FF0000F) begin
+                    if (retire_reg_write || retire_rd != 5'd0) begin
+                        $display("[FAIL] FENCE retire asserted reg_write or rd!=0");
+                        errors = errors + 1;
+                    end
+                    fence_retire_cnt = fence_retire_cnt + 1;
+                end
+
+                if (retire_pc == 32'h00000078 && retire_inst == 32'h10500073) begin
+                    if (retire_reg_write || retire_rd != 5'd0) begin
+                        $display("[FAIL] WFI retire asserted reg_write or rd!=0");
+                        errors = errors + 1;
+                    end
+                    wfi_retire_cnt = wfi_retire_cnt + 1;
+                end
+
+                // Rule F2: rs1=x0 / uimm=0 CSR read-only ops must suppress CSR write enable
+                if (retire_pc == 32'h00000008 || retire_pc == 32'h00000010 ||
+                    retire_pc == 32'h00000090 || retire_pc == 32'h00000094 ||
+                    retire_pc == 32'h00000098) begin
+                    if (dut.u_core.u_csr_file.we_i !== 1'b0) begin
+                        $display("[FAIL] Rule F2 violation: CSR write enabled at PC 0x%08h", retire_pc);
+                        errors = errors + 1;
+                    end else begin
+                        rule_f2_ok_cnt = rule_f2_ok_cnt + 1;
+                    end
+                end
+
+                // Snapshot first ECALL x7 and hardware-captured timer mepc x29 before later traps
+                if (retire_pc == 32'h00000070 && !snap_post_timer_seen) begin
+                    snap_post_timer_seen <= 1'b1;
+                    snap_ecall_mepc      <= dut.u_core.u_regfile.rf[7];
+                    snap_timer_mepc      <= dut.u_core.u_regfile.rf[29];
+                end
+            end
         end
         cycles <= cycles + 1;
     end
@@ -57,35 +136,36 @@
         $dumpfile("tb_traps.vcd");
         $dumpvars(0, tb_traps);
 
-        clk        = 0;
-        rst_n      = 0;
-        ext_wb_dat_r = 32'd0;
-        ext_wb_ack   = 1'b0;
-
-        // Initialize I-SRAM with NOPs
+        clk             = 0;
+        rst_n           = 0;
+        ext_wb_dat_r    = 32'd0;
+        ext_wb_ack      = 1'b0;
+        snap_ecall_mepc = 32'd0;
+        snap_timer_mepc = 32'd0;
+
         for (k = 0; k < 256; k = k + 1) begin
             dut.u_imem_sram.mem[k] = 32'h00000013;
         end
 
-        // Load Phase 3 Trap & CSR Verification Program
+        // Phase 3 Trap, CSR & CLINT Timer Program
         dut.u_imem_sram.mem[ 0] = 32'h10000093; // 0x00: ADDI x1, x0, 0x100
         dut.u_imem_sram.mem[ 1] = 32'h30509073; // 0x04: CSRRW x0, mtvec, x1
-        dut.u_imem_sram.mem[ 2] = 32'h30502173; // 0x08: CSRRS x2, mtvec, x0
+        dut.u_imem_sram.mem[ 2] = 32'h30502173; // 0x08: CSRRS x2, mtvec, x0 (Rule F2)
         dut.u_imem_sram.mem[ 3] = 32'h30509073; // 0x0C: CSRRW x0, mtvec, x1
-        dut.u_imem_sram.mem[ 4] = 32'h30502273; // 0x10: CSRRS x4, mtvec, x0
+        dut.u_imem_sram.mem[ 4] = 32'h30502273; // 0x10: CSRRS x4, mtvec, x0 (Rule F1 + F2)
         dut.u_imem_sram.mem[ 5] = 32'h00000073; // 0x14: ECALL
-        dut.u_imem_sram.mem[ 6] = 32'h0de00493; // 0x18: ADDI x9, x0, 222 (Post-ECALL)
+        dut.u_imem_sram.mem[ 6] = 32'h0de00493; // 0x18: ADDI x9, x0, 222
         dut.u_imem_sram.mem[ 7] = 32'hffffffff; // 0x1C: ILLEGAL
-        dut.u_imem_sram.mem[ 8] = 32'h1bc00513; // 0x20: ADDI x10, x0, 444 (Post-Illegal)
-        dut.u_imem_sram.mem[ 9] = 32'h000105b7; // 0x24: LUI x11, 0x10 (0x00010000)
+        dut.u_imem_sram.mem[ 8] = 32'h1bc00513; // 0x20: ADDI x10, x0, 444
+        dut.u_imem_sram.mem[ 9] = 32'h000105b7; // 0x24: LUI x11, 0x10
         dut.u_imem_sram.mem[10] = 32'h0015a783; // 0x28: LW x15, 1(x11) (Misaligned Load)
-        dut.u_imem_sram.mem[11] = 32'h22b00593; // 0x2C: ADDI x11, x0, 555 (Post-Load-Mis)
+        dut.u_imem_sram.mem[11] = 32'h22b00593; // 0x2C: ADDI x11, x0, 555
         dut.u_imem_sram.mem[12] = 32'h000101b7; // 0x30: LUI x3, 0x10
         dut.u_imem_sram.mem[13] = 32'hcafec2b7; // 0x34: LUI x5, 0xCAFEC
         dut.u_imem_sram.mem[14] = 32'habe28293; // 0x38: ADDI x5, x5, -1346 (0xCAFEBABE)
         dut.u_imem_sram.mem[15] = 32'h0051a023; // 0x3C: SW x5, 0(x3)
         dut.u_imem_sram.mem[16] = 32'h0051a123; // 0x40: SW x5, 2(x3) (Misaligned Store)
-        dut.u_imem_sram.mem[17] = 32'h0001a983; // 0x44: LW x19, 0(x3) (Verify intact)
+        dut.u_imem_sram.mem[17] = 32'h0001a983; // 0x44: LW x19, 0(x3)
         dut.u_imem_sram.mem[18] = 32'hf0000a37; // 0x48: LUI x20, 0xF0000
         dut.u_imem_sram.mem[19] = 32'h000a2a83; // 0x4C: LW x21, 0(x20)
         dut.u_imem_sram.mem[20] = 32'h019a8b13; // 0x50: ADDI x22, x21, 25
@@ -95,9 +175,28 @@
         dut.u_imem_sram.mem[24] = 32'h304ba073; // 0x60: CSRRS x0, mie, x23 (MTIE=1)
         dut.u_imem_sram.mem[25] = 32'h30046073; // 0x64: CSRRSI x0, mstatus, 8 (MIE=1)
         dut.u_imem_sram.mem[26] = 32'h001c0c13; // 0x68: ADDI x24, x24, 1
-        dut.u_imem_sram.mem[27] = 32'hfe0c1ee3; // 0x6C: BNE x24, x0, -4
+        dut.u_imem_sram.mem[27] = 32'hfe0c8ee3; // 0x6C: BEQ x25, x0, -4 (wait loop)
         dut.u_imem_sram.mem[28] = 32'h37800d13; // 0x70: ADDI x26, x0, 888 (Post-Interrupt)
-        dut.u_imem_sram.mem[29] = 32'h00000063; // 0x74: BEQ x0, x0, 0 (Halt loop)
+
+        // FENCE/WFI NOPs, CSR variants (CSRRWI/CSRRSI/CSRRCI/CSRRC), Rule F2, IRQ vs Exc priority
+        dut.u_imem_sram.mem[29] = 32'h0ff0000f; // 0x74: FENCE
+        dut.u_imem_sram.mem[30] = 32'h10500073; // 0x78: WFI
+        dut.u_imem_sram.mem[31] = 32'h342ad1f3; // 0x7C: CSRRWI x3, mcause, 0x15
+        dut.u_imem_sram.mem[32] = 32'h342562f3; // 0x80: CSRRSI x5, mcause, 0x0A
+        dut.u_imem_sram.mem[33] = 32'h3422f7f3; // 0x84: CSRRCI x15, mcause, 0x05
+        dut.u_imem_sram.mem[34] = 32'h00800893; // 0x88: ADDI x17, x0, 0x08
+        dut.u_imem_sram.mem[35] = 32'h3428ba73; // 0x8C: CSRRC x20, mcause, x17
+        dut.u_imem_sram.mem[36] = 32'h34203af3; // 0x90: CSRRC x21, mcause, x0 (Rule F2)
+        dut.u_imem_sram.mem[37] = 32'h34206b73; // 0x94: CSRRSI x22, mcause, 0 (Rule F2)
+        dut.u_imem_sram.mem[38] = 32'h34207bf3; // 0x98: CSRRCI x23, mcause, 0 (Rule F2)
+        dut.u_imem_sram.mem[39] = 32'h30047073; // 0x9C: CSRRCI x0, mstatus, 8 (MIE=0)
+        dut.u_imem_sram.mem[40] = 32'hf00000b7; // 0xA0: LUI x1, 0xF0000
+        dut.u_imem_sram.mem[41] = 32'h0000a423; // 0xA4: SW x0, 8(x1) (arm timer_irq=1)
+        dut.u_imem_sram.mem[42] = 32'h30046073; // 0xA8: CSRRSI x0, mstatus, 8 (MIE=1)
+        dut.u_imem_sram.mem[43] = 32'h00000073; // 0xAC: ECALL (priority > timer_irq)
+        dut.u_imem_sram.mem[44] = 32'h22b00d93; // 0xB0: ADDI x27, x0, 555 (timer IRQ fires here)
+        dut.u_imem_sram.mem[45] = 32'h3e700093; // 0xB4: ADDI x1, x0, 999
+        dut.u_imem_sram.mem[46] = 32'h00000063; // 0xB8: BEQ x0, x0, 0 (Halt loop)
 
         // Common Trap Handler at 0x00000100 (Word 64)
         dut.u_imem_sram.mem[64] = 32'h34202e73; // 0x100: CSRRS x28, mcause, x0
@@ -110,43 +209,39 @@
         dut.u_imem_sram.mem[71] = 32'h0240006f; // 0x11C: JAL x0, check_misaligned
 
         // ECALL handler
-        dut.u_imem_sram.mem[72] = 32'h000e0313; // 0x120: ADDI x6, x28, 0 (x6 = mcause)
-        dut.u_imem_sram.mem[73] = 32'h000e8393; // 0x124: ADDI x7, x29, 0 (x7 = mepc)
+        dut.u_imem_sram.mem[72] = 32'h000e0313; // 0x120: ADDI x6, x28, 0
+        dut.u_imem_sram.mem[73] = 32'h000e8393; // 0x124: ADDI x7, x29, 0
         dut.u_imem_sram.mem[74] = 32'h06f00413; // 0x128: ADDI x8, x0, 111
-        dut.u_imem_sram.mem[75] = 32'h0480006f; // 0x12C: JAL x0, advance_mepc_and_mret
+        dut.u_imem_sram.mem[75] = 32'h0400006f; // 0x12C: JAL x0, advance_mepc_and_mret
 
         // Illegal instruction handler
-        dut.u_imem_sram.mem[76] = 32'h000e0613; // 0x130: ADDI x12, x28, 0 (x12 = mcause)
-        dut.u_imem_sram.mem[77] = 32'h000e8693; // 0x134: ADDI x13, x29, 0 (x13 = mepc)
+        dut.u_imem_sram.mem[76] = 32'h000e0613; // 0x130: ADDI x12, x28, 0
+        dut.u_imem_sram.mem[77] = 32'h000e8693; // 0x134: ADDI x13, x29, 0
         dut.u_imem_sram.mem[78] = 32'h14d00713; // 0x138: ADDI x14, x0, 333
-        dut.u_imem_sram.mem[79] = 32'h0380006f; // 0x13C: JAL x0, advance_mepc_and_mret
+        dut.u_imem_sram.mem[79] = 32'h0300006f; // 0x13C: JAL x0, advance_mepc_and_mret
 
         // Misaligned load/store handler
         dut.u_imem_sram.mem[80] = 32'h00400f13; // 0x140: ADDI x30, x0, 4
         dut.u_imem_sram.mem[81] = 32'h01ee0663; // 0x144: BEQ x28, x30, handle_load_mis
-        dut.u_imem_sram.mem[82] = 32'h29a00913; // 0x148: ADDI x18, x0, 666 (Store misaligned)
-        dut.u_imem_sram.mem[83] = 32'h0280006f; // 0x14C: JAL x0, advance_mepc_and_mret
-        dut.u_imem_sram.mem[84] = 32'h1bc00813; // 0x150: ADDI x16, x0, 444 (Load misaligned)
-        dut.u_imem_sram.mem[85] = 32'h0200006f; // 0x154: JAL x0, advance_mepc_and_mret
-
-        // Timer Interrupt handler
+        dut.u_imem_sram.mem[82] = 32'h29a00913; // 0x148: ADDI x18, x0, 666
+        dut.u_imem_sram.mem[83] = 32'h0200006f; // 0x14C: JAL x0, advance_mepc_and_mret
+        dut.u_imem_sram.mem[84] = 32'h1bc00813; // 0x150: ADDI x16, x0, 444
+        dut.u_imem_sram.mem[85] = 32'h0180006f; // 0x154: JAL x0, advance_mepc_and_mret
+
+        // Timer Interrupt handler (returns directly via hardware-captured mepc)
         dut.u_imem_sram.mem[86] = 32'h30900c93; // 0x158: ADDI x25, x0, 777
         dut.u_imem_sram.mem[87] = 32'hf0000f37; // 0x15C: LUI x30, 0xF0000
         dut.u_imem_sram.mem[88] = 32'hfff00f93; // 0x160: ADDI x31, x0, -1
         dut.u_imem_sram.mem[89] = 32'h01ff2423; // 0x164: SW x31, 8(x30) (Clear timer)
-        dut.u_imem_sram.mem[90] = 32'h07000e93; // 0x168: ADDI x29, x0, 28*4 (0x70)
-        dut.u_imem_sram.mem[91] = 32'h341e9073; // 0x16C: CSRRW x0, mepc, x29
-        dut.u_imem_sram.mem[92] = 32'h30200073; // 0x170: MRET
+        dut.u_imem_sram.mem[90] = 32'h30200073; // 0x168: MRET
 
         // Advance mepc by 4 and MRET for synchronous exceptions
-        dut.u_imem_sram.mem[93] = 32'h004e8e93; // 0x174: ADDI x29, x29, 4
-        dut.u_imem_sram.mem[94] = 32'h341e9073; // 0x178: CSRRW x0, mepc, x29
-        dut.u_imem_sram.mem[95] = 32'h30200073; // 0x17C: MRET
+        dut.u_imem_sram.mem[91] = 32'h004e8e93; // 0x16C: ADDI x29, x29, 4
+        dut.u_imem_sram.mem[92] = 32'h341e9073; // 0x170: CSRRW x0, mepc, x29
+        dut.u_imem_sram.mem[93] = 32'h30200073; // 0x174: MRET
 
         #15 rst_n = 1;
-
-        // Run simulation until all tests complete
-        #3500;
+        #4500;
 
         $display("------------------------------------------------------------");
         $display("VERIFYING PHASE 3 MACHINE-MODE CSRS, TRAPS & CLINT TIMER");
@@ -176,10 +271,10 @@
             errors = errors + 1;
         end
 
-        if (dut.u_core.u_regfile.rf[7] === 32'h00000014)
-            $display("[PASS] ECALL mepc: x7 = 0x%08h", dut.u_core.u_regfile.rf[7]);
-        else begin
-            $display("[FAIL] x7 mismatch: Got 0x%08h, Expected 0x00000014", dut.u_core.u_regfile.rf[7]);
+        if (snap_ecall_mepc === 32'h00000014)
+            $display("[PASS] ECALL mepc: x7 = 0x%08h", snap_ecall_mepc);
+        else begin
+            $display("[FAIL] ECALL mepc mismatch: Got 0x%08h, Expected 0x00000014", snap_ecall_mepc);
             errors = errors + 1;
         end
 
@@ -256,7 +351,7 @@
             errors = errors + 1;
         end
 
-        // 7. CLINT Timer Interrupt (cause = 0x80000007)
+        // 7. CLINT Timer Interrupt with Hardware mepc Loop Resume
         if (dut.u_core.u_regfile.rf[25] === 32'd777)
             $display("[PASS] CLINT Timer Interrupt handled: x25 = %0d", dut.u_core.u_regfile.rf[25]);
         else begin
@@ -264,18 +359,65 @@
             errors = errors + 1;
         end
 
-        if (dut.u_core.u_regfile.rf[26] === 32'd888)
-            $display("[PASS] Timer ISR MRET returned: x26 = %0d", dut.u_core.u_regfile.rf[26]);
-        else begin
-            $display("[FAIL] x26 mismatch: Got %0d, Expected 888", dut.u_core.u_regfile.rf[26]);
+        if (snap_post_timer_seen &&
+            (snap_timer_mepc === 32'h00000068 || snap_timer_mepc === 32'h0000006C) &&
+            dut.u_core.u_regfile.rf[24] >= 32'd1 &&
+            dut.u_core.u_regfile.rf[26] === 32'd888) begin
+            $display("[PASS] Timer IRQ hardware mepc (0x%08h) resumed loop and reached x26 = 888", snap_timer_mepc);
+        end else begin
+            $display("[FAIL] Timer IRQ hardware mepc/resume mismatch: seen=%0b mepc=0x%08h x24=%0d x26=%0d",
+                     snap_post_timer_seen, snap_timer_mepc, dut.u_core.u_regfile.rf[24], dut.u_core.u_regfile.rf[26]);
+            errors = errors + 1;
+        end
+
+        // 8. FENCE and WFI NOPs + MRET retirement
+        if (fence_retire_cnt === 1 && wfi_retire_cnt === 1 && mret_retire_cnt === 7) begin
+            $display("[PASS] FENCE, WFI, and MRET (7x) retired cleanly without trapping");
+        end else begin
+            $display("[FAIL] FENCE/WFI/MRET retire mismatch: fence=%0d wfi=%0d mret=%0d",
+                     fence_retire_cnt, wfi_retire_cnt, mret_retire_cnt);
+            errors = errors + 1;
+        end
+
+        // 9. Untested CSR variants (CSRRWI, CSRRSI, CSRRCI, CSRRC) & Rule F2 write suppression
+        if (dut.u_core.u_regfile.rf[3]  === 32'h80000007 &&
+            dut.u_core.u_regfile.rf[5]  === 32'h00000015 &&
+            dut.u_core.u_regfile.rf[15] === 32'h0000001F &&
+            dut.u_core.u_regfile.rf[20] === 32'h0000001A &&
+            dut.u_core.u_regfile.rf[21] === 32'h00000012 &&
+            dut.u_core.u_regfile.rf[22] === 32'h00000012 &&
+            dut.u_core.u_regfile.rf[23] === 32'h00000012 &&
+            rule_f2_ok_cnt === 5) begin
+            $display("[PASS] CSRRWI/CSRRSI/CSRRCI/CSRRC & Rule F2 write suppression (5/5)");
+        end else begin
+            $display("[FAIL] CSR variants mismatch: x3=0x%08h x5=0x%08h x15=0x%08h x20=0x%08h x21=0x%08h x22=0x%08h x23=0x%08h f2=%0d",
+                     dut.u_core.u_regfile.rf[3], dut.u_core.u_regfile.rf[5], dut.u_core.u_regfile.rf[15],
+                     dut.u_core.u_regfile.rf[20], dut.u_core.u_regfile.rf[21], dut.u_core.u_regfile.rf[22],
+                     dut.u_core.u_regfile.rf[23], rule_f2_ok_cnt);
+            errors = errors + 1;
+        end
+
+        // 10. Interrupt vs Synchronous Exception Priority (ECALL beats pending Timer IRQ)
+        if (trap_cnt === 7 &&
+            trap_is_irq[5] === 1'b0 && trap_cause[5] === 31'd11 && trap_pc[5] === 32'h000000AC &&
+            trap_is_irq[6] === 1'b1 && trap_cause[6] === 31'd7  && trap_pc[6] === 32'h000000B4 &&
+            dut.u_core.u_regfile.rf[27] === 32'd555 &&
+            dut.u_core.u_regfile.rf[1]  === 32'd999) begin
+            $display("[PASS] Exception > Interrupt priority (ECALL@0xAC before TimerIRQ@0xB4)");
+        end else begin
+            $display("[FAIL] Priority check failed: trap_cnt=%0d t5=(%0b,%0d,0x%08h) t6=(%0b,%0d,0x%08h) x27=%0d x1=%0d",
+                     trap_cnt, trap_is_irq[5], trap_cause[5], trap_pc[5],
+                     trap_is_irq[6], trap_cause[6], trap_pc[6],
+                     dut.u_core.u_regfile.rf[27], dut.u_core.u_regfile.rf[1]);
             errors = errors + 1;
         end
 
         $display("------------------------------------------------------------");
         if (errors == 0) begin
-            $display("[PHASE 3 TRAP & CSR VERIFICATION PASSED] All 16 checks clean. 0 errors.");
+            $display("[PHASE 3 TRAP & CSR VERIFICATION PASSED] All 20 checks clean. 0 errors.");
         end else begin
             $display("[PHASE 3 TRAP & CSR VERIFICATION FAILED] %0d error(s) found.", errors);
+            $fatal(1);
         end
         $display("------------------------------------------------------------");
 
```

### 15. `tb/tb_datapath.v`

Pre-fix: 189 lines | Current: 298 lines | +169 / -60 | Total diff lines: 337

```diff
--- pre_fix_snapshot/tb/tb_datapath.v
+++ current/tb/tb_datapath.v
@@ -5,30 +5,62 @@
     reg         clk;
     reg         rst_n;
 
-    // Instruction memory array (64 words = 256 bytes)
-    reg [31:0]  imem [0:63];
+    // 1-cycle synchronous instruction and data memories
+    reg  [31:0] imem [0:63];
     wire [31:0] imem_addr;
-    wire [31:0] imem_inst;
-
-    // Data memory stubs
+    reg  [31:0] imem_inst;
+
+    reg  [31:0] dmem [0:63];
     wire [31:0] dmem_addr;
     wire [31:0] dmem_wdata;
+    wire [3:0]  dmem_sel;
     wire        dmem_we;
     wire        dmem_re;
     wire [2:0]  dmem_funct3;
     reg  [31:0] dmem_rdata;
+    reg         dmem_ack;
 
     // Retirement probe
     wire        retire_valid;
+    wire        retire_reg_write;
     wire [31:0] retire_pc;
+    wire [31:0] retire_inst;
     wire [4:0]  retire_rd;
     wire [31:0] retire_wdata;
 
     integer errors = 0;
     integer cycles = 0;
 
-    // Asynchronous instruction fetch from local imem
-    assign imem_inst = (imem_addr[31:2] < 64) ? imem[imem_addr[31:2]] : 32'h00000013;
+    integer retire_gpr_cnt    = 0;
+    integer retire_branch_cnt = 0;
+    integer retire_store_cnt  = 0;
+    integer retire_x0_cnt     = 0;
+    integer retire_fence_cnt  = 0;
+    integer retire_wfi_cnt    = 0;
+
+    always @(posedge clk) begin
+        imem_inst <= (imem_addr[31:2] < 64) ? imem[imem_addr[31:2]] : 32'h00000013;
+    end
+
+    always @(posedge clk or negedge rst_n) begin
+        if (!rst_n) begin
+            dmem_rdata <= 32'd0;
+            dmem_ack   <= 1'b0;
+        end else begin
+            dmem_ack <= 1'b0;
+            if ((dmem_re || dmem_we) && !dmem_ack) begin
+                if (dmem_we) begin
+                    if (dmem_sel[0]) dmem[dmem_addr[7:2]][ 7: 0] <= dmem_wdata[ 7: 0];
+                    if (dmem_sel[1]) dmem[dmem_addr[7:2]][15: 8] <= dmem_wdata[15: 8];
+                    if (dmem_sel[2]) dmem[dmem_addr[7:2]][23:16] <= dmem_wdata[23:16];
+                    if (dmem_sel[3]) dmem[dmem_addr[7:2]][31:24] <= dmem_wdata[31:24];
+                end else begin
+                    dmem_rdata <= dmem[dmem_addr[7:2]];
+                end
+                dmem_ack <= 1'b1;
+            end
+        end
+    end
 
     rv32i_core dut (
         .clk(clk),
@@ -37,26 +69,66 @@
         .imem_inst_i(imem_inst),
         .dmem_addr_o(dmem_addr),
         .dmem_wdata_o(dmem_wdata),
+        .dmem_sel_o(dmem_sel),
         .dmem_we_o(dmem_we),
         .dmem_re_o(dmem_re),
         .dmem_funct3_o(dmem_funct3),
         .dmem_misaligned_o(),
         .dmem_rdata_i(dmem_rdata),
+        .dmem_ack_i(dmem_ack),
         .timer_irq_i(1'b0),
         .ext_irq_i(1'b0),
         .retire_valid_o(retire_valid),
+        .retire_reg_write_o(retire_reg_write),
         .retire_pc_o(retire_pc),
+        .retire_inst_o(retire_inst),
         .retire_rd_o(retire_rd),
         .retire_wdata_o(retire_wdata)
     );
 
     always #5 clk = ~clk;
 
-    // Instruction retirement logging
     always @(posedge clk) begin
         if (rst_n && retire_valid) begin
-            $display("[RETIRE] Cycle %0d | PC: 0x%08h | x%0d <= 0x%08h (%0d)",
-                     cycles, retire_pc, retire_rd, retire_wdata, $signed(retire_wdata));
+            $display("[RETIRE] Cycle %0d | PC: 0x%08h | inst: 0x%08h | we=%0b x%0d <= 0x%08h (%0d)",
+                     cycles, retire_pc, retire_inst, retire_reg_write, retire_rd, retire_wdata, $signed(retire_wdata));
+
+            if (retire_pc == 32'h00000038 || retire_pc == 32'h0000003C ||
+                retire_pc == 32'h00000050 || retire_pc == 32'h00000054 ||
+                retire_pc == 32'h0000006C || retire_pc == 32'h00000084 ||
+                retire_pc == 32'h00000088) begin
+                $display("[FAIL] Flushed instruction retired at PC 0x%08h", retire_pc);
+                errors = errors + 1;
+            end
+
+            if (retire_reg_write) begin
+                if (retire_rd == 5'd0) begin
+                    $display("[FAIL] retire_reg_write asserted with rd=x0 at PC 0x%08h", retire_pc);
+                    errors = errors + 1;
+                end
+                retire_gpr_cnt = retire_gpr_cnt + 1;
+            end else begin
+                if (retire_rd != 5'd0 || retire_wdata != 32'd0) begin
+                    $display("[FAIL] Non-write retire had nonzero rd/wdata at PC 0x%08h", retire_pc);
+                    errors = errors + 1;
+                end
+            end
+
+            if (retire_pc == 32'h00000034 || retire_pc == 32'h00000044 || retire_pc == 32'h00000080) begin
+                if (!retire_reg_write) retire_branch_cnt = retire_branch_cnt + 1;
+            end
+            if (retire_pc == 32'h00000074) begin
+                if (!retire_reg_write) retire_store_cnt = retire_store_cnt + 1;
+            end
+            if (retire_pc == 32'h00000064 || retire_pc == 32'h00000068) begin
+                if (!retire_reg_write) retire_x0_cnt = retire_x0_cnt + 1;
+            end
+            if (retire_pc == 32'h0000005C && retire_inst == 32'h0FF0000F && !retire_reg_write) begin
+                retire_fence_cnt = retire_fence_cnt + 1;
+            end
+            if (retire_pc == 32'h00000060 && retire_inst == 32'h10500073 && !retire_reg_write) begin
+                retire_wfi_cnt = retire_wfi_cnt + 1;
+            end
         end
         cycles <= cycles + 1;
     end
@@ -66,50 +138,65 @@
         $dumpfile("tb_datapath.vcd");
         $dumpvars(0, tb_datapath);
 
-        clk = 0;
-        rst_n = 0;
+        clk        = 0;
+        rst_n      = 0;
+        imem_inst  = 32'h00000013;
         dmem_rdata = 32'd0;
-
-        // Initialize imem with NOPs
+        dmem_ack   = 1'b0;
+
         for (k = 0; k < 64; k = k + 1) begin
-            imem[k] = 32'h00000013; // addi x0, x0, 0
-        end
-
-        // Load targeted test sequence
-        imem[0]  = 32'h00A00093; // 0x00: ADDI x1, 10
-        imem[1]  = 32'h01400113; // 0x04: ADDI x2, 20
+            imem[k] = 32'h00000013;
+            dmem[k] = 32'd0;
+        end
+
+        // Core datapath & forwarding sequence
+        imem[0]  = 32'h00A00093; // 0x00: ADDI x1, x0, 10
+        imem[1]  = 32'h01400113; // 0x04: ADDI x2, x0, 20
         imem[2]  = 32'h002081B3; // 0x08: ADD x3, x1, x2  (30)
-        imem[3]  = 32'h00118233; // 0x0C: ADD x4, x3, x1  (40, EX forward of x3)
-        imem[4]  = 32'h00500293; // 0x10: ADDI x5, 5
+        imem[3]  = 32'h00118233; // 0x0C: ADD x4, x3, x1  (40, EX forward)
+        imem[4]  = 32'h00500293; // 0x10: ADDI x5, x0, 5
         imem[5]  = 32'h00000013; // 0x14: NOP
-        imem[6]  = 32'h00128333; // 0x18: ADD x6, x5, x1  (15, MEM forward of x5)
-        imem[7]  = 32'h06400393; // 0x1C: ADDI x7, 100
-        imem[8]  = 32'h0C800393; // 0x20: ADDI x7, 200
-        imem[9]  = 32'h00038433; // 0x24: ADD x8, x7, x0  (200, Priority EX over MEM)
-        imem[10] = 32'h00F0C493; // 0x28: XORI x9, 15     (10 ^ 15 = 5)
-        imem[11] = 32'h00209513; // 0x2C: SLLI x10, 2     (10 << 2 = 40)
-        imem[12] = 32'h123455B7; // 0x30: LUI x11, 0x12345 (0x12345000)
-        imem[13] = 32'h00108663; // 0x34: BEQ x1, x1, +12 (Taken -> jumps to 0x40)
-        imem[14] = 32'h3E700693; // 0x38: ADDI x13, 999   (Must be flushed!)
-        imem[15] = 32'h37800693; // 0x3C: ADDI x13, 888   (Must be flushed!)
-        imem[16] = 32'h04D00693; // 0x40: ADDI x13, 77    (Branch target)
-        imem[17] = 32'h00109663; // 0x44: BNE x1, x1, +12 (Not taken)
-        imem[18] = 32'h05800713; // 0x48: ADDI x14, 88    (Sequential fallthrough)
-        imem[19] = 32'h00C007EF; // 0x4C: JAL x15, +12    (Jumps to 0x58, saves 0x50 in x15)
-        imem[20] = 32'h30900813; // 0x50: ADDI x16, 777   (Must be flushed!)
-        imem[21] = 32'h29A00813; // 0x54: ADDI x16, 666   (Must be flushed!)
-        imem[22] = 32'h03700813; // 0x58: ADDI x16, 55    (JAL target)
+        imem[6]  = 32'h00128333; // 0x18: ADD x6, x5, x1  (15, MEM forward)
+        imem[7]  = 32'h06400393; // 0x1C: ADDI x7, x0, 100
+        imem[8]  = 32'h0C800393; // 0x20: ADDI x7, x0, 200
+        imem[9]  = 32'h00038433; // 0x24: ADD x8, x7, x0  (200, EX > MEM priority)
+        imem[10] = 32'h00F0C493; // 0x28: XORI x9, x1, 15 (5)
+        imem[11] = 32'h00209513; // 0x2C: SLLI x10, x1, 2 (40)
+        imem[12] = 32'h123455B7; // 0x30: LUI x11, 0x12345
+        imem[13] = 32'h00108663; // 0x34: BEQ x1, x1, +12 (-> 0x40)
+        imem[14] = 32'h3E700693; // 0x38: ADDI x13, x0, 999 (flushed)
+        imem[15] = 32'h37800693; // 0x3C: ADDI x13, x0, 888 (flushed)
+        imem[16] = 32'h04D00693; // 0x40: ADDI x13, x0, 77
+        imem[17] = 32'h00109663; // 0x44: BNE x1, x1, +12 (not taken)
+        imem[18] = 32'h05800713; // 0x48: ADDI x14, x0, 88
+        imem[19] = 32'h00C007EF; // 0x4C: JAL x15, +12 (-> 0x58, x15=0x50)
+        imem[20] = 32'h30900813; // 0x50: ADDI x16, x0, 777 (flushed)
+        imem[21] = 32'h29A00813; // 0x54: ADDI x16, x0, 666 (flushed)
+        imem[22] = 32'h03700813; // 0x58: ADDI x16, x0, 55
+
+        // FENCE, WFI, rd=x0 retire, and load-use + branch flush under sync SRAM
+        imem[23] = 32'h0FF0000F; // 0x5C: FENCE
+        imem[24] = 32'h10500073; // 0x60: WFI
+        imem[25] = 32'h00508013; // 0x64: ADDI x0, x1, 5
+        imem[26] = 32'h0080006F; // 0x68: JAL x0, +8 (-> 0x70)
+        imem[27] = 32'h3E700893; // 0x6C: ADDI x17, x0, 999 (flushed)
+        imem[28] = 32'h07B00893; // 0x70: ADDI x17, x0, 123
+        imem[29] = 32'h01102023; // 0x74: SW x17, 0(x0)
+        imem[30] = 32'h07B00913; // 0x78: ADDI x18, x0, 123
+        imem[31] = 32'h00002983; // 0x7C: LW x19, 0(x0)
+        imem[32] = 32'h01298663; // 0x80: BEQ x19, x18, +12 (load-use -> 0x8C)
+        imem[33] = 32'h3E700A13; // 0x84: ADDI x20, x0, 999 (flushed)
+        imem[34] = 32'h37800A13; // 0x88: ADDI x20, x0, 888 (flushed)
+        imem[35] = 32'h02A00A13; // 0x8C: ADDI x20, x0, 42
+        imem[36] = 32'h00798A93; // 0x90: ADDI x21, x19, 7 (130)
 
         #15 rst_n = 1;
-
-        // Run until sequence finishes (50 clock cycles)
-        #500;
-
-        $display("------------------------------------------------------------");
-        $display("VERIFYING FINAL REGISTER FILE STATE (PHASE 1 DATAPATH)");
-        $display("------------------------------------------------------------");
-
-        // Helper check macro
+        #1000;
+
+        $display("------------------------------------------------------------");
+        $display("VERIFYING FINAL REGISTER FILE & RETIREMENT (PHASE 1 DATAPATH)");
+        $display("------------------------------------------------------------");
+
         if (dut.u_regfile.rf[1] !== 32'd10) begin
             $display("[FAIL] x1 != 10 (Got: %0d)", dut.u_regfile.rf[1]);
             errors = errors + 1;
@@ -128,12 +215,12 @@
         if (dut.u_regfile.rf[4] !== 32'd40) begin
             $display("[FAIL] x4 != 40 (Got: %0d)", dut.u_regfile.rf[4]);
             errors = errors + 1;
-        end else $display("[PASS] x4 = 40 (EX-to-EX Forwarding on consecutive instructions)");
+        end else $display("[PASS] x4 = 40 (EX-to-EX Forwarding)");
 
         if (dut.u_regfile.rf[6] !== 32'd15) begin
             $display("[FAIL] x6 != 15 (Got: %0d)", dut.u_regfile.rf[6]);
             errors = errors + 1;
-        end else $display("[PASS] x6 = 15 (MEM-to-EX Forwarding across 1-cycle bubble)");
+        end else $display("[PASS] x6 = 15 (MEM-to-EX Forwarding)");
 
         if (dut.u_regfile.rf[8] !== 32'd200) begin
             $display("[FAIL] x8 != 200 (Got: %0d)", dut.u_regfile.rf[8]);
@@ -143,43 +230,65 @@
         if (dut.u_regfile.rf[9] !== 32'd5) begin
             $display("[FAIL] x9 != 5 (Got: %0d)", dut.u_regfile.rf[9]);
             errors = errors + 1;
-        end else $display("[PASS] x9 = 5 (XORI logic)");
+        end else $display("[PASS] x9 = 5 (XORI)");
 
         if (dut.u_regfile.rf[10] !== 32'd40) begin
             $display("[FAIL] x10 != 40 (Got: %0d)", dut.u_regfile.rf[10]);
             errors = errors + 1;
-        end else $display("[PASS] x10 = 40 (SLLI shift)");
+        end else $display("[PASS] x10 = 40 (SLLI)");
 
         if (dut.u_regfile.rf[11] !== 32'h12345000) begin
             $display("[FAIL] x11 != 0x12345000 (Got: 0x%08h)", dut.u_regfile.rf[11]);
             errors = errors + 1;
-        end else $display("[PASS] x11 = 0x12345000 (LUI Upper Immediate)");
+        end else $display("[PASS] x11 = 0x12345000 (LUI)");
 
         if (dut.u_regfile.rf[13] !== 32'd77) begin
-            $display("[FAIL] x13 != 77 (Got: %0d) -> Branch flush failed or target incorrect!", dut.u_regfile.rf[13]);
-            errors = errors + 1;
-        end else $display("[PASS] x13 = 77 (Branch Taken + 2-stage Pipeline Flush)");
+            $display("[FAIL] x13 != 77 (Got: %0d)", dut.u_regfile.rf[13]);
+            errors = errors + 1;
+        end else $display("[PASS] x13 = 77 (BEQ Taken + Pipeline Flush)");
 
         if (dut.u_regfile.rf[14] !== 32'd88) begin
             $display("[FAIL] x14 != 88 (Got: %0d)", dut.u_regfile.rf[14]);
             errors = errors + 1;
-        end else $display("[PASS] x14 = 88 (Branch Not Taken sequential continuation)");
+        end else $display("[PASS] x14 = 88 (BNE Not Taken)");
 
         if (dut.u_regfile.rf[15] !== 32'h00000050) begin
             $display("[FAIL] x15 != 0x50 (Got: 0x%08h)", dut.u_regfile.rf[15]);
             errors = errors + 1;
-        end else $display("[PASS] x15 = 0x00000050 (JAL Link Register save)");
+        end else $display("[PASS] x15 = 0x00000050 (JAL Link Register)");
 
         if (dut.u_regfile.rf[16] !== 32'd55) begin
-            $display("[FAIL] x16 != 55 (Got: %0d) -> JAL flush failed!", dut.u_regfile.rf[16]);
+            $display("[FAIL] x16 != 55 (Got: %0d)", dut.u_regfile.rf[16]);
             errors = errors + 1;
         end else $display("[PASS] x16 = 55 (JAL Jump + Pipeline Flush)");
 
+        if (dut.u_regfile.rf[17] !== 32'd123) begin
+            $display("[FAIL] x17 != 123 (Got: %0d)", dut.u_regfile.rf[17]);
+            errors = errors + 1;
+        end else $display("[PASS] x17 = 123 (JAL x0 + Flush)");
+
+        if (dut.u_regfile.rf[20] !== 32'd42 || dut.u_regfile.rf[21] !== 32'd130) begin
+            $display("[FAIL] Load-Use + Branch Flush failed: x20=%0d x21=%0d", dut.u_regfile.rf[20], dut.u_regfile.rf[21]);
+            errors = errors + 1;
+        end else $display("[PASS] Load-Use Stall + Branch Flush (x20=42, x21=130)");
+
+        if (retire_fence_cnt !== 1 || retire_wfi_cnt !== 1) begin
+            $display("[FAIL] FENCE/WFI retire count mismatch: fence=%0d wfi=%0d", retire_fence_cnt, retire_wfi_cnt);
+            errors = errors + 1;
+        end else $display("[PASS] FENCE and WFI retired as non-trapping NOPs");
+
+        if (retire_branch_cnt !== 3 || retire_store_cnt !== 1 || retire_x0_cnt !== 2 || retire_gpr_cnt < 18) begin
+            $display("[FAIL] Retire counts mismatch: branch=%0d store=%0d x0=%0d gpr=%0d",
+                     retire_branch_cnt, retire_store_cnt, retire_x0_cnt, retire_gpr_cnt);
+            errors = errors + 1;
+        end else $display("[PASS] retire_valid_o fired on branches (3), store (1), rd=x0 (2), GPR writes (%0d)", retire_gpr_cnt);
+
         $display("------------------------------------------------------------");
         if (errors == 0) begin
-            $display("[PHASE 1 DATAPATH VERIFICATION PASSED] All 12 checks clean. 0 errors.");
+            $display("[PHASE 1 DATAPATH VERIFICATION PASSED] All 17 checks clean. 0 errors.");
         end else begin
             $display("[PHASE 1 DATAPATH VERIFICATION FAILED] Total errors: %0d", errors);
+            $fatal(1);
         end
         $display("------------------------------------------------------------");
 
```
