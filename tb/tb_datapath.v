`timescale 1ns / 1ps

module tb_datapath;

    reg         clk;
    reg         rst_n;

    // 1-cycle synchronous instruction and data memories
    reg  [31:0] imem [0:63];
    wire [31:0] imem_addr;
    reg  [31:0] imem_inst;

    reg  [31:0] dmem [0:63];
    wire [31:0] dmem_addr;
    wire [31:0] dmem_wdata;
    wire [3:0]  dmem_sel;
    wire        dmem_we;
    wire        dmem_re;
    wire [2:0]  dmem_funct3;
    reg  [31:0] dmem_rdata;
    reg         dmem_ack;

    // Retirement probe
    wire        retire_valid;
    wire        retire_reg_write;
    wire [31:0] retire_pc;
    wire [31:0] retire_inst;
    wire [4:0]  retire_rd;
    wire [31:0] retire_wdata;

    integer errors = 0;
    integer cycles = 0;

    integer retire_gpr_cnt    = 0;
    integer retire_branch_cnt = 0;
    integer retire_store_cnt  = 0;
    integer retire_x0_cnt     = 0;
    integer retire_fence_cnt  = 0;
    integer retire_wfi_cnt    = 0;

    always @(posedge clk) begin
        imem_inst <= (imem_addr[31:2] < 64) ? imem[imem_addr[31:2]] : 32'h00000013;
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dmem_rdata <= 32'd0;
            dmem_ack   <= 1'b0;
        end else begin
            dmem_ack <= 1'b0;
            if ((dmem_re || dmem_we) && !dmem_ack) begin
                if (dmem_we) begin
                    if (dmem_sel[0]) dmem[dmem_addr[7:2]][ 7: 0] <= dmem_wdata[ 7: 0];
                    if (dmem_sel[1]) dmem[dmem_addr[7:2]][15: 8] <= dmem_wdata[15: 8];
                    if (dmem_sel[2]) dmem[dmem_addr[7:2]][23:16] <= dmem_wdata[23:16];
                    if (dmem_sel[3]) dmem[dmem_addr[7:2]][31:24] <= dmem_wdata[31:24];
                end else begin
                    dmem_rdata <= dmem[dmem_addr[7:2]];
                end
                dmem_ack <= 1'b1;
            end
        end
    end

    rv32i_core dut (
        .clk(clk),
        .rst_n(rst_n),
        .imem_addr_o(imem_addr),
        .imem_inst_i(imem_inst),
        .dmem_addr_o(dmem_addr),
        .dmem_wdata_o(dmem_wdata),
        .dmem_sel_o(dmem_sel),
        .dmem_we_o(dmem_we),
        .dmem_re_o(dmem_re),
        .dmem_funct3_o(dmem_funct3),
        .dmem_misaligned_o(),
        .dmem_rdata_i(dmem_rdata),
        .dmem_ack_i(dmem_ack),
        .dmem_err_i(1'b0),
        .timer_irq_i(1'b0),
        .ext_irq_i(1'b0),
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
            $display("[RETIRE] Cycle %0d | PC: 0x%08h | inst: 0x%08h | we=%0b x%0d <= 0x%08h (%0d)",
                     cycles, retire_pc, retire_inst, retire_reg_write, retire_rd, retire_wdata, $signed(retire_wdata));

            if (retire_pc == 32'h00000038 || retire_pc == 32'h0000003C ||
                retire_pc == 32'h00000050 || retire_pc == 32'h00000054 ||
                retire_pc == 32'h0000006C || retire_pc == 32'h00000084 ||
                retire_pc == 32'h00000088) begin
                $display("[FAIL] Flushed instruction retired at PC 0x%08h", retire_pc);
                errors = errors + 1;
            end

            if (retire_reg_write) begin
                if (retire_rd == 5'd0) begin
                    $display("[FAIL] retire_reg_write asserted with rd=x0 at PC 0x%08h", retire_pc);
                    errors = errors + 1;
                end
                retire_gpr_cnt = retire_gpr_cnt + 1;
            end else begin
                if (retire_rd != 5'd0 || retire_wdata != 32'd0) begin
                    $display("[FAIL] Non-write retire had nonzero rd/wdata at PC 0x%08h", retire_pc);
                    errors = errors + 1;
                end
            end

            if (retire_pc == 32'h00000034 || retire_pc == 32'h00000044 || retire_pc == 32'h00000080) begin
                if (!retire_reg_write) retire_branch_cnt = retire_branch_cnt + 1;
            end
            if (retire_pc == 32'h00000074) begin
                if (!retire_reg_write) retire_store_cnt = retire_store_cnt + 1;
            end
            if (retire_pc == 32'h00000064 || retire_pc == 32'h00000068) begin
                if (!retire_reg_write) retire_x0_cnt = retire_x0_cnt + 1;
            end
            if (retire_pc == 32'h0000005C && retire_inst == 32'h0FF0000F && !retire_reg_write) begin
                retire_fence_cnt = retire_fence_cnt + 1;
            end
            if (retire_pc == 32'h00000060 && retire_inst == 32'h10500073 && !retire_reg_write) begin
                retire_wfi_cnt = retire_wfi_cnt + 1;
            end
        end
        cycles <= cycles + 1;
    end

    integer k;
    initial begin
        $dumpfile("tb_datapath.vcd");
        $dumpvars(0, tb_datapath);

        clk        = 0;
        rst_n      = 0;
        imem_inst  = 32'h00000013;
        dmem_rdata = 32'd0;
        dmem_ack   = 1'b0;

        for (k = 0; k < 64; k = k + 1) begin
            imem[k] = 32'h00000013;
            dmem[k] = 32'd0;
        end

        // Core datapath & forwarding sequence
        imem[0]  = 32'h00A00093; // 0x00: ADDI x1, x0, 10
        imem[1]  = 32'h01400113; // 0x04: ADDI x2, x0, 20
        imem[2]  = 32'h002081B3; // 0x08: ADD x3, x1, x2  (30)
        imem[3]  = 32'h00118233; // 0x0C: ADD x4, x3, x1  (40, EX forward)
        imem[4]  = 32'h00500293; // 0x10: ADDI x5, x0, 5
        imem[5]  = 32'h00000013; // 0x14: NOP
        imem[6]  = 32'h00128333; // 0x18: ADD x6, x5, x1  (15, MEM forward)
        imem[7]  = 32'h06400393; // 0x1C: ADDI x7, x0, 100
        imem[8]  = 32'h0C800393; // 0x20: ADDI x7, x0, 200
        imem[9]  = 32'h00038433; // 0x24: ADD x8, x7, x0  (200, EX > MEM priority)
        imem[10] = 32'h00F0C493; // 0x28: XORI x9, x1, 15 (5)
        imem[11] = 32'h00209513; // 0x2C: SLLI x10, x1, 2 (40)
        imem[12] = 32'h123455B7; // 0x30: LUI x11, 0x12345
        imem[13] = 32'h00108663; // 0x34: BEQ x1, x1, +12 (-> 0x40)
        imem[14] = 32'h3E700693; // 0x38: ADDI x13, x0, 999 (flushed)
        imem[15] = 32'h37800693; // 0x3C: ADDI x13, x0, 888 (flushed)
        imem[16] = 32'h04D00693; // 0x40: ADDI x13, x0, 77
        imem[17] = 32'h00109663; // 0x44: BNE x1, x1, +12 (not taken)
        imem[18] = 32'h05800713; // 0x48: ADDI x14, x0, 88
        imem[19] = 32'h00C007EF; // 0x4C: JAL x15, +12 (-> 0x58, x15=0x50)
        imem[20] = 32'h30900813; // 0x50: ADDI x16, x0, 777 (flushed)
        imem[21] = 32'h29A00813; // 0x54: ADDI x16, x0, 666 (flushed)
        imem[22] = 32'h03700813; // 0x58: ADDI x16, x0, 55

        // FENCE, WFI, rd=x0 retire, and load-use + branch flush under sync SRAM
        imem[23] = 32'h0FF0000F; // 0x5C: FENCE
        imem[24] = 32'h10500073; // 0x60: WFI
        imem[25] = 32'h00508013; // 0x64: ADDI x0, x1, 5
        imem[26] = 32'h0080006F; // 0x68: JAL x0, +8 (-> 0x70)
        imem[27] = 32'h3E700893; // 0x6C: ADDI x17, x0, 999 (flushed)
        imem[28] = 32'h07B00893; // 0x70: ADDI x17, x0, 123
        imem[29] = 32'h01102023; // 0x74: SW x17, 0(x0)
        imem[30] = 32'h07B00913; // 0x78: ADDI x18, x0, 123
        imem[31] = 32'h00002983; // 0x7C: LW x19, 0(x0)
        imem[32] = 32'h01298663; // 0x80: BEQ x19, x18, +12 (load-use -> 0x8C)
        imem[33] = 32'h3E700A13; // 0x84: ADDI x20, x0, 999 (flushed)
        imem[34] = 32'h37800A13; // 0x88: ADDI x20, x0, 888 (flushed)
        imem[35] = 32'h02A00A13; // 0x8C: ADDI x20, x0, 42
        imem[36] = 32'h00798A93; // 0x90: ADDI x21, x19, 7 (130)

        #15 rst_n = 1;
        #1000;

        $display("------------------------------------------------------------");
        $display("VERIFYING FINAL REGISTER FILE & RETIREMENT (PHASE 1 DATAPATH)");
        $display("------------------------------------------------------------");

        if (dut.u_regfile.rf[1] !== 32'd10) begin
            $display("[FAIL] x1 != 10 (Got: %0d)", dut.u_regfile.rf[1]);
            errors = errors + 1;
        end else $display("[PASS] x1 = 10 (Basic ADDI)");

        if (dut.u_regfile.rf[2] !== 32'd20) begin
            $display("[FAIL] x2 != 20 (Got: %0d)", dut.u_regfile.rf[2]);
            errors = errors + 1;
        end else $display("[PASS] x2 = 20 (Basic ADDI)");

        if (dut.u_regfile.rf[3] !== 32'd30) begin
            $display("[FAIL] x3 != 30 (Got: %0d)", dut.u_regfile.rf[3]);
            errors = errors + 1;
        end else $display("[PASS] x3 = 30 (R-type ADD)");

        if (dut.u_regfile.rf[4] !== 32'd40) begin
            $display("[FAIL] x4 != 40 (Got: %0d)", dut.u_regfile.rf[4]);
            errors = errors + 1;
        end else $display("[PASS] x4 = 40 (EX-to-EX Forwarding)");

        if (dut.u_regfile.rf[6] !== 32'd15) begin
            $display("[FAIL] x6 != 15 (Got: %0d)", dut.u_regfile.rf[6]);
            errors = errors + 1;
        end else $display("[PASS] x6 = 15 (MEM-to-EX Forwarding)");

        if (dut.u_regfile.rf[8] !== 32'd200) begin
            $display("[FAIL] x8 != 200 (Got: %0d)", dut.u_regfile.rf[8]);
            errors = errors + 1;
        end else $display("[PASS] x8 = 200 (EX/MEM > MEM/WB Forwarding Priority)");

        if (dut.u_regfile.rf[9] !== 32'd5) begin
            $display("[FAIL] x9 != 5 (Got: %0d)", dut.u_regfile.rf[9]);
            errors = errors + 1;
        end else $display("[PASS] x9 = 5 (XORI)");

        if (dut.u_regfile.rf[10] !== 32'd40) begin
            $display("[FAIL] x10 != 40 (Got: %0d)", dut.u_regfile.rf[10]);
            errors = errors + 1;
        end else $display("[PASS] x10 = 40 (SLLI)");

        if (dut.u_regfile.rf[11] !== 32'h12345000) begin
            $display("[FAIL] x11 != 0x12345000 (Got: 0x%08h)", dut.u_regfile.rf[11]);
            errors = errors + 1;
        end else $display("[PASS] x11 = 0x12345000 (LUI)");

        if (dut.u_regfile.rf[13] !== 32'd77) begin
            $display("[FAIL] x13 != 77 (Got: %0d)", dut.u_regfile.rf[13]);
            errors = errors + 1;
        end else $display("[PASS] x13 = 77 (BEQ Taken + Pipeline Flush)");

        if (dut.u_regfile.rf[14] !== 32'd88) begin
            $display("[FAIL] x14 != 88 (Got: %0d)", dut.u_regfile.rf[14]);
            errors = errors + 1;
        end else $display("[PASS] x14 = 88 (BNE Not Taken)");

        if (dut.u_regfile.rf[15] !== 32'h00000050) begin
            $display("[FAIL] x15 != 0x50 (Got: 0x%08h)", dut.u_regfile.rf[15]);
            errors = errors + 1;
        end else $display("[PASS] x15 = 0x00000050 (JAL Link Register)");

        if (dut.u_regfile.rf[16] !== 32'd55) begin
            $display("[FAIL] x16 != 55 (Got: %0d)", dut.u_regfile.rf[16]);
            errors = errors + 1;
        end else $display("[PASS] x16 = 55 (JAL Jump + Pipeline Flush)");

        if (dut.u_regfile.rf[17] !== 32'd123) begin
            $display("[FAIL] x17 != 123 (Got: %0d)", dut.u_regfile.rf[17]);
            errors = errors + 1;
        end else $display("[PASS] x17 = 123 (JAL x0 + Flush)");

        if (dut.u_regfile.rf[20] !== 32'd42 || dut.u_regfile.rf[21] !== 32'd130) begin
            $display("[FAIL] Load-Use + Branch Flush failed: x20=%0d x21=%0d", dut.u_regfile.rf[20], dut.u_regfile.rf[21]);
            errors = errors + 1;
        end else $display("[PASS] Load-Use Stall + Branch Flush (x20=42, x21=130)");

        if (retire_fence_cnt !== 1 || retire_wfi_cnt !== 1) begin
            $display("[FAIL] FENCE/WFI retire count mismatch: fence=%0d wfi=%0d", retire_fence_cnt, retire_wfi_cnt);
            errors = errors + 1;
        end else $display("[PASS] FENCE and WFI retired as non-trapping NOPs");

        if (retire_branch_cnt !== 3 || retire_store_cnt !== 1 || retire_x0_cnt !== 2 || retire_gpr_cnt < 18) begin
            $display("[FAIL] Retire counts mismatch: branch=%0d store=%0d x0=%0d gpr=%0d",
                     retire_branch_cnt, retire_store_cnt, retire_x0_cnt, retire_gpr_cnt);
            errors = errors + 1;
        end else $display("[PASS] retire_valid_o fired on branches (3), store (1), rd=x0 (2), GPR writes (%0d)", retire_gpr_cnt);

        $display("------------------------------------------------------------");
        if (errors == 0) begin
            $display("[PHASE 1 DATAPATH VERIFICATION PASSED] All 17 checks clean. 0 errors.");
        end else begin
            $display("[PHASE 1 DATAPATH VERIFICATION FAILED] Total errors: %0d", errors);
            $fatal(1);
        end
        $display("------------------------------------------------------------");

        $finish;
    end

endmodule
