`timescale 1ns / 1ps
`include "rv32i_defs.vh"

module tb_memory;

    reg         clk;
    reg         rst_n;

    // External Wishbone stubs (Slave 2)
    wire [31:0] ext_wb_adr;
    wire [31:0] ext_wb_dat_w;
    wire [3:0]  ext_wb_sel;
    wire        ext_wb_we;
    wire        ext_wb_stb;
    wire        ext_wb_cyc;
    reg  [31:0] ext_wb_dat_r;
    reg         ext_wb_ack;

    // Retirement probe
    wire        retire_valid;
    wire        retire_reg_write;
    wire [31:0] retire_pc;
    wire [31:0] retire_inst;
    wire [4:0]  retire_rd;
    wire [31:0] retire_wdata;

    integer errors = 0;
    integer cycles = 0;
    integer store_retire_cnt  = 0;
    integer load_retire_cnt   = 0;
    integer branch_retire_cnt = 0;

    rv32i_soc_top dut (
        .clk(clk),
        .rst_n(rst_n),
        .ext_irq_i(1'b0),
        .timer_irq_o(),
        .ext_wb_adr_o(ext_wb_adr),
        .ext_wb_dat_o(ext_wb_dat_w),
        .ext_wb_sel_o(ext_wb_sel),
        .ext_wb_we_o(ext_wb_we),
        .ext_wb_stb_o(ext_wb_stb),
        .ext_wb_cyc_o(ext_wb_cyc),
        .ext_wb_dat_i(ext_wb_dat_r),
        .ext_wb_ack_i(ext_wb_ack),
        .retire_valid_o(retire_valid),
        .retire_reg_write_o(retire_reg_write),
        .retire_pc_o(retire_pc),
        .retire_inst_o(retire_inst),
        .retire_rd_o(retire_rd),
        .retire_wdata_o(retire_wdata)
    );

    always #5 clk = ~clk;

    always @(posedge clk) begin
        if (rst_n && retire_valid) begin
            $display("[RETIRE] Cycle %0d | PC: 0x%08h | inst: 0x%08h | we=%0b x%0d <= 0x%08h",
                     cycles, retire_pc, retire_inst, retire_reg_write, retire_rd, retire_wdata);

            if (retire_pc == 32'h000000A8 || retire_pc == 32'h000000AC) begin
                $display("[FAIL] Flushed instruction retired at PC 0x%08h", retire_pc);
                errors = errors + 1;
            end
            if (retire_inst[6:0] == `OPCODE_STORE) begin
                if (retire_reg_write || retire_rd != 5'd0) begin
                    $display("[FAIL] Store retire set reg_write or rd!=0 at PC 0x%08h", retire_pc);
                    errors = errors + 1;
                end
                store_retire_cnt = store_retire_cnt + 1;
            end
            if (retire_inst[6:0] == `OPCODE_LOAD) begin
                if (!retire_reg_write || retire_rd == 5'd0) begin
                    $display("[FAIL] Load retire missing reg_write at PC 0x%08h", retire_pc);
                    errors = errors + 1;
                end
                load_retire_cnt = load_retire_cnt + 1;
            end
            if (retire_inst[6:0] == `OPCODE_BRANCH) begin
                if (retire_reg_write || retire_rd != 5'd0) begin
                    $display("[FAIL] Branch retire set reg_write or rd!=0 at PC 0x%08h", retire_pc);
                    errors = errors + 1;
                end
                branch_retire_cnt = branch_retire_cnt + 1;
            end
        end
        cycles <= cycles + 1;
    end

    integer k;
    initial begin
        $dumpfile("tb_memory.vcd");
        $dumpvars(0, tb_memory);

        clk = 0;
        rst_n = 0;
        ext_wb_dat_r = 32'd0;
        ext_wb_ack = 0;

        for (k = 0; k < 256; k = k + 1) begin
            dut.u_imem_sram.mem[k] = 32'h00000013;
        end

        // Load Phase 2 test sequence into I-SRAM
        dut.u_imem_sram.mem[ 0] = 32'h00010537; // 0x00: LUI x10, 0x10 (x10 = 0x00010000)
        dut.u_imem_sram.mem[ 1] = 32'hDEADC0B7; // 0x04: LUI x1, 0xDEADC
        dut.u_imem_sram.mem[ 2] = 32'hEEF08093; // 0x08: ADDI x1, x1, -273 (0xDEADBEEF)
        dut.u_imem_sram.mem[ 3] = 32'h00152023; // 0x0C: SW x1, 0(x10)
        dut.u_imem_sram.mem[ 4] = 32'h00052583; // 0x10: LW x11, 0(x10)
        dut.u_imem_sram.mem[ 5] = 32'h11223137; // 0x14: LUI x2, 0x11223
        dut.u_imem_sram.mem[ 6] = 32'h34410113; // 0x18: ADDI x2, x2, 0x344 (0x11223344)
        dut.u_imem_sram.mem[ 7] = 32'h00252223; // 0x1C: SW x2, 4(x10)
        dut.u_imem_sram.mem[ 8] = 32'h00452183; // 0x20: LW x3, 4(x10)
        dut.u_imem_sram.mem[ 9] = 32'h00318233; // 0x24: ADD x4, x3, x3 (Load-Use rs1)
        dut.u_imem_sram.mem[10] = 32'h00500293; // 0x28: ADDI x5, x0, 5
        dut.u_imem_sram.mem[11] = 32'h00552423; // 0x2C: SW x5, 8(x10)
        dut.u_imem_sram.mem[12] = 32'h00852303; // 0x30: LW x6, 8(x10)
        dut.u_imem_sram.mem[13] = 32'h406203B3; // 0x34: SUB x7, x4, x6 (Load-Use rs2)
        dut.u_imem_sram.mem[14] = 32'h06400413; // 0x38: ADDI x8, x0, 100
        dut.u_imem_sram.mem[15] = 32'h00852623; // 0x3C: SW x8, 12(x10) (Store data forward)
        dut.u_imem_sram.mem[16] = 32'h00C52483; // 0x40: LW x9, 12(x10)
        dut.u_imem_sram.mem[17] = 32'h08A00613; // 0x44: ADDI x12, x0, 0x8A
        dut.u_imem_sram.mem[18] = 32'h00C50823; // 0x48: SB x12, 16(x10)
        dut.u_imem_sram.mem[19] = 32'h07B00693; // 0x4C: ADDI x13, x0, 0x7B
        dut.u_imem_sram.mem[20] = 32'h00D508A3; // 0x50: SB x13, 17(x10)
        dut.u_imem_sram.mem[21] = 32'hFFE00713; // 0x54: ADDI x14, x0, -2
        dut.u_imem_sram.mem[22] = 32'h00E50923; // 0x58: SB x14, 18(x10)
        dut.u_imem_sram.mem[23] = 32'h03C00793; // 0x5C: ADDI x15, x0, 0x3C
        dut.u_imem_sram.mem[24] = 32'h00F509A3; // 0x60: SB x15, 19(x10)
        dut.u_imem_sram.mem[25] = 32'h01052803; // 0x64: LW x16, 16(x10)
        dut.u_imem_sram.mem[26] = 32'h01050883; // 0x68: LB x17, 16(x10)
        dut.u_imem_sram.mem[27] = 32'h01054903; // 0x6C: LBU x18, 16(x10)
        dut.u_imem_sram.mem[28] = 32'h01150983; // 0x70: LB x19, 17(x10)
        dut.u_imem_sram.mem[29] = 32'h01250A03; // 0x74: LB x20, 18(x10)
        dut.u_imem_sram.mem[30] = 32'h00009AB7; // 0x78: LUI x21, 9
        dut.u_imem_sram.mem[31] = 32'h899A8A93; // 0x7C: ADDI x21, x21, 0x899 (0x00008899)
        dut.u_imem_sram.mem[32] = 32'h01551A23; // 0x80: SH x21, 20(x10)
        dut.u_imem_sram.mem[33] = 32'h00001B37; // 0x84: LUI x22, 1
        dut.u_imem_sram.mem[34] = 32'h122B0B13; // 0x88: ADDI x22, x22, 0x122 (0x00001122)
        dut.u_imem_sram.mem[35] = 32'h01651B23; // 0x8C: SH x22, 22(x10)
        dut.u_imem_sram.mem[36] = 32'h01452B83; // 0x90: LW x23, 20(x10)
        dut.u_imem_sram.mem[37] = 32'h01451C03; // 0x94: LH x24, 20(x10)
        dut.u_imem_sram.mem[38] = 32'h01455C83; // 0x98: LHU x25, 20(x10)
        dut.u_imem_sram.mem[39] = 32'h01651D03; // 0x9C: LH x26, 22(x10)
        dut.u_imem_sram.mem[40] = 32'h00052D83; // 0xA0: LW x27, 0(x10)
        dut.u_imem_sram.mem[41] = 32'h001D8663; // 0xA4: BEQ x27, x1, +12 (Load-Use + Flush -> 0xB0)
        dut.u_imem_sram.mem[42] = 32'h3E700E13; // 0xA8: ADDI x28, x0, 999 (flushed)
        dut.u_imem_sram.mem[43] = 32'h37800E13; // 0xAC: ADDI x28, x0, 888 (flushed)
        dut.u_imem_sram.mem[44] = 32'h04D00E13; // 0xB0: ADDI x28, x0, 77

        #15 rst_n = 1;
        #1000;

        $display("------------------------------------------------------------");
        $display("VERIFYING PHASE 2 MEMORY & LOAD-USE STALL INTERLOCKS");
        $display("------------------------------------------------------------");

        // 1. SW and LW
        if (dut.u_core.u_regfile.rf[11] !== 32'hDEADBEEF) begin
            $display("[FAIL] x11 (LW 0) mismatch: Got 0x%08h, Expected 0xDEADBEEF", dut.u_core.u_regfile.rf[11]);
            errors = errors + 1;
        end else $display("[PASS] SW/LW Word match: x11 = 0xDEADBEEF");

        // 2. Load-Use on rs1
        if (dut.u_core.u_regfile.rf[4] !== 32'h22446688) begin
            $display("[FAIL] x4 (Load-Use rs1) mismatch: Got 0x%08h, Expected 0x22446688", dut.u_core.u_regfile.rf[4]);
            errors = errors + 1;
        end else $display("[PASS] Load-Use Hazard Stall (rs1): x4 = 0x22446688");

        // 3. Load-Use on rs2
        if (dut.u_core.u_regfile.rf[7] !== 32'h22446683) begin
            $display("[FAIL] x7 (Load-Use rs2) mismatch: Got 0x%08h, Expected 0x22446683", dut.u_core.u_regfile.rf[7]);
            errors = errors + 1;
        end else $display("[PASS] Load-Use Hazard Stall (rs2): x7 = 0x22446683");

        // 4. Store data forwarding
        if (dut.u_core.u_regfile.rf[9] !== 32'd100) begin
            $display("[FAIL] x9 (Store forward) mismatch: Got %0d, Expected 100", dut.u_core.u_regfile.rf[9]);
            errors = errors + 1;
        end else $display("[PASS] Store Data Forwarding from EX: x9 = 100");

        // 5. Byte stores & loads
        if (dut.u_core.u_regfile.rf[16] !== 32'h3CFE7B8A) begin
            $display("[FAIL] x16 (Packed 4-byte store) mismatch: Got 0x%08h, Expected 0x3CFE7B8A", dut.u_core.u_regfile.rf[16]);
            errors = errors + 1;
        end else $display("[PASS] Packed 4-Byte SB Writes: x16 = 0x3CFE7B8A");

        if (dut.u_core.u_regfile.rf[17] !== 32'hFFFFFF8A) begin
            $display("[FAIL] x17 (LB offset 0) mismatch: Got 0x%08h, Expected 0xFFFFFF8A", dut.u_core.u_regfile.rf[17]);
            errors = errors + 1;
        end else $display("[PASS] LB Signed Byte (offset 0): x17 = 0xFFFFFF8A");

        if (dut.u_core.u_regfile.rf[18] !== 32'h0000008A) begin
            $display("[FAIL] x18 (LBU offset 0) mismatch: Got 0x%08h, Expected 0x0000008A", dut.u_core.u_regfile.rf[18]);
            errors = errors + 1;
        end else $display("[PASS] LBU Unsigned Byte (offset 0): x18 = 0x0000008A");

        if (dut.u_core.u_regfile.rf[19] !== 32'h0000007B) begin
            $display("[FAIL] x19 (LB offset 1) mismatch: Got 0x%08h, Expected 0x0000007B", dut.u_core.u_regfile.rf[19]);
            errors = errors + 1;
        end else $display("[PASS] LB Signed Byte (offset 1): x19 = 0x0000007B");

        if (dut.u_core.u_regfile.rf[20] !== 32'hFFFFFFFE) begin
            $display("[FAIL] x20 (LB offset 2) mismatch: Got 0x%08h, Expected 0xFFFFFFFE", dut.u_core.u_regfile.rf[20]);
            errors = errors + 1;
        end else $display("[PASS] LB Signed Byte (offset 2): x20 = 0xFFFFFFFE");

        // 6. Halfword stores & loads
        if (dut.u_core.u_regfile.rf[23] !== 32'h11228899) begin
            $display("[FAIL] x23 (Packed 2-halfword store) mismatch: Got 0x%08h, Expected 0x11228899", dut.u_core.u_regfile.rf[23]);
            errors = errors + 1;
        end else $display("[PASS] Packed 2-Halfword SH Writes: x23 = 0x11228899");

        if (dut.u_core.u_regfile.rf[24] !== 32'hFFFF8899) begin
            $display("[FAIL] x24 (LH offset 0) mismatch: Got 0x%08h, Expected 0xFFFF8899", dut.u_core.u_regfile.rf[24]);
            errors = errors + 1;
        end else $display("[PASS] LH Signed Halfword (offset 0): x24 = 0xFFFF8899");

        if (dut.u_core.u_regfile.rf[25] !== 32'h00008899) begin
            $display("[FAIL] x25 (LHU offset 0) mismatch: Got 0x%08h, Expected 0x00008899", dut.u_core.u_regfile.rf[25]);
            errors = errors + 1;
        end else $display("[PASS] LHU Unsigned Halfword (offset 0): x25 = 0x00008899");

        if (dut.u_core.u_regfile.rf[26] !== 32'h00001122) begin
            $display("[FAIL] x26 (LH offset 2) mismatch: Got 0x%08h, Expected 0x00001122", dut.u_core.u_regfile.rf[26]);
            errors = errors + 1;
        end else $display("[PASS] LH Signed Halfword (offset 2): x26 = 0x00001122");

        // 7. Load-Use + Branch Flush under 1-cycle synchronous OpenRAM & Wishbone
        if (dut.u_core.u_regfile.rf[28] !== 32'd77) begin
            $display("[FAIL] x28 (Load-Use + Branch Flush) mismatch: Got %0d, Expected 77", dut.u_core.u_regfile.rf[28]);
            errors = errors + 1;
        end else $display("[PASS] Load-Use + Branch Flush (sync OpenRAM): x28 = 77");

        // 8. Retirement coverage on stores, loads, and branch
        if (store_retire_cnt !== 10 || load_retire_cnt !== 14 || branch_retire_cnt !== 1) begin
            $display("[FAIL] Retire counts mismatch: store=%0d load=%0d branch=%0d",
                     store_retire_cnt, load_retire_cnt, branch_retire_cnt);
            errors = errors + 1;
        end else $display("[PASS] retire_valid_o fired on stores (10), loads (14), and branch (1)");

        $display("------------------------------------------------------------");
        if (errors == 0) begin
            $display("[PHASE 2 MEMORY & LOAD-USE VERIFICATION PASSED] All 15 checks clean. 0 errors.");
        end else begin
            $display("[PHASE 2 MEMORY VERIFICATION FAILED] Errors: %0d", errors);
            $fatal(1);
        end
        $display("------------------------------------------------------------");

        $finish;
    end

endmodule
