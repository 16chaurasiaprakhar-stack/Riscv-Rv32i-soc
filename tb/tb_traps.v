`timescale 1ns / 1ps

module tb_traps;

    reg clk;
    reg rst_n;

    wire        timer_irq;
    wire [31:0] ext_wb_adr;
    wire [31:0] ext_wb_dat_w;
    wire [3:0]  ext_wb_sel;
    wire        ext_wb_we;
    wire        ext_wb_stb;
    wire        ext_wb_cyc;
    reg  [31:0] ext_wb_dat_r;
    reg         ext_wb_ack;

    wire        retire_valid;
    wire        retire_reg_write;
    wire [31:0] retire_pc;
    wire [31:0] retire_inst;
    wire [4:0]  retire_rd;
    wire [31:0] retire_wdata;

    integer errors = 0;
    integer cycles = 0;

    integer trap_cnt        = 0;
    reg         trap_is_irq [0:15];
    reg  [30:0] trap_cause  [0:15];
    reg  [31:0] trap_pc     [0:15];
    reg  [31:0] trap_val    [0:15];

    reg         phase4_active = 1'b0;

    integer mret_retire_cnt  = 0;
    integer fence_retire_cnt = 0;
    integer wfi_retire_cnt   = 0;
    integer rule_f2_ok_cnt   = 0;

    reg [31:0] snap_ecall_mepc;
    reg [31:0] snap_timer_mepc;
    reg        snap_post_timer_seen = 1'b0;

    rv32i_soc_top dut (
        .clk(clk),
        .rst_n(rst_n),
        .ext_irq_i(1'b0),
        .timer_irq_o(timer_irq),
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
        if (rst_n) begin
            if (dut.u_core.commit_trap_valid) begin
                if (trap_cnt < 16) begin
                    trap_is_irq[trap_cnt] <= dut.u_core.commit_trap_is_interrupt;
                    trap_cause[trap_cnt]  <= dut.u_core.commit_trap_cause;
                    trap_pc[trap_cnt]     <= dut.u_core.commit_trap_pc;
                    trap_val[trap_cnt]    <= dut.u_core.commit_trap_val;
                end
                trap_cnt <= trap_cnt + 1;
            end

            if (retire_valid && !phase4_active) begin
                $display("[RETIRE] Cycle %0d | PC: 0x%08h | inst: 0x%08h | we=%0b x%0d <= 0x%08h",
                         cycles, retire_pc, retire_inst, retire_reg_write, retire_rd, retire_wdata);

                if (retire_pc == 32'h00000014 || retire_pc == 32'h0000001C ||
                    retire_pc == 32'h00000028 || retire_pc == 32'h00000040 ||
                    retire_pc == 32'h000000AC) begin
                    $display("[FAIL] Trapping instruction asserted retire_valid_o at PC 0x%08h", retire_pc);
                    errors = errors + 1;
                end

                if (retire_inst == 32'h30200073) begin
                    if (retire_reg_write || retire_rd != 5'd0) begin
                        $display("[FAIL] MRET retire asserted reg_write or rd!=0");
                        errors = errors + 1;
                    end
                    mret_retire_cnt = mret_retire_cnt + 1;
                end

                if (retire_pc == 32'h00000074 && retire_inst == 32'h0FF0000F) begin
                    if (retire_reg_write || retire_rd != 5'd0) begin
                        $display("[FAIL] FENCE retire asserted reg_write or rd!=0");
                        errors = errors + 1;
                    end
                    fence_retire_cnt = fence_retire_cnt + 1;
                end

                if (retire_pc == 32'h00000078 && retire_inst == 32'h10500073) begin
                    if (retire_reg_write || retire_rd != 5'd0) begin
                        $display("[FAIL] WFI retire asserted reg_write or rd!=0");
                        errors = errors + 1;
                    end
                    wfi_retire_cnt = wfi_retire_cnt + 1;
                end

                // Rule F2: rs1=x0 / uimm=0 CSR read-only ops must suppress CSR write enable
                if (retire_pc == 32'h00000008 || retire_pc == 32'h00000010 ||
                    retire_pc == 32'h00000090 || retire_pc == 32'h00000094 ||
                    retire_pc == 32'h00000098) begin
                    if (dut.u_core.u_csr_file.we_i !== 1'b0) begin
                        $display("[FAIL] Rule F2 violation: CSR write enabled at PC 0x%08h", retire_pc);
                        errors = errors + 1;
                    end else begin
                        rule_f2_ok_cnt = rule_f2_ok_cnt + 1;
                    end
                end

                // Snapshot first ECALL x7 and hardware-captured timer mepc x29 before later traps
                if (retire_pc == 32'h00000070 && !snap_post_timer_seen) begin
                    snap_post_timer_seen <= 1'b1;
                    snap_ecall_mepc      <= dut.u_core.u_regfile.rf[7];
                    snap_timer_mepc      <= dut.u_core.u_regfile.rf[29];
                end
            end
        end
        cycles <= cycles + 1;
    end

    integer k;
    initial begin
        $dumpfile("tb_traps.vcd");
        $dumpvars(0, tb_traps);

        clk             = 0;
        rst_n           = 0;
        ext_wb_dat_r    = 32'd0;
        ext_wb_ack      = 1'b0;
        snap_ecall_mepc = 32'd0;
        snap_timer_mepc = 32'd0;

        for (k = 0; k < 256; k = k + 1) begin
            dut.u_imem_sram.mem[k] = 32'h00000013;
        end

        // Phase 3 Trap, CSR & CLINT Timer Program
        dut.u_imem_sram.mem[ 0] = 32'h10000093; // 0x00: ADDI x1, x0, 0x100
        dut.u_imem_sram.mem[ 1] = 32'h30509073; // 0x04: CSRRW x0, mtvec, x1
        dut.u_imem_sram.mem[ 2] = 32'h30502173; // 0x08: CSRRS x2, mtvec, x0 (Rule F2)
        dut.u_imem_sram.mem[ 3] = 32'h30509073; // 0x0C: CSRRW x0, mtvec, x1
        dut.u_imem_sram.mem[ 4] = 32'h30502273; // 0x10: CSRRS x4, mtvec, x0 (Rule F1 + F2)
        dut.u_imem_sram.mem[ 5] = 32'h00000073; // 0x14: ECALL
        dut.u_imem_sram.mem[ 6] = 32'h0de00493; // 0x18: ADDI x9, x0, 222
        dut.u_imem_sram.mem[ 7] = 32'hffffffff; // 0x1C: ILLEGAL
        dut.u_imem_sram.mem[ 8] = 32'h1bc00513; // 0x20: ADDI x10, x0, 444
        dut.u_imem_sram.mem[ 9] = 32'h000105b7; // 0x24: LUI x11, 0x10
        dut.u_imem_sram.mem[10] = 32'h0015a783; // 0x28: LW x15, 1(x11) (Misaligned Load)
        dut.u_imem_sram.mem[11] = 32'h22b00593; // 0x2C: ADDI x11, x0, 555
        dut.u_imem_sram.mem[12] = 32'h000101b7; // 0x30: LUI x3, 0x10
        dut.u_imem_sram.mem[13] = 32'hcafec2b7; // 0x34: LUI x5, 0xCAFEC
        dut.u_imem_sram.mem[14] = 32'habe28293; // 0x38: ADDI x5, x5, -1346 (0xCAFEBABE)
        dut.u_imem_sram.mem[15] = 32'h0051a023; // 0x3C: SW x5, 0(x3)
        dut.u_imem_sram.mem[16] = 32'h0051a123; // 0x40: SW x5, 2(x3) (Misaligned Store)
        dut.u_imem_sram.mem[17] = 32'h0001a983; // 0x44: LW x19, 0(x3)
        dut.u_imem_sram.mem[18] = 32'hf0000a37; // 0x48: LUI x20, 0xF0000
        dut.u_imem_sram.mem[19] = 32'h000a2a83; // 0x4C: LW x21, 0(x20)
        dut.u_imem_sram.mem[20] = 32'h019a8b13; // 0x50: ADDI x22, x21, 25
        dut.u_imem_sram.mem[21] = 32'h016a2423; // 0x54: SW x22, 8(x20)
        dut.u_imem_sram.mem[22] = 32'h000a2623; // 0x58: SW x0, 12(x20)
        dut.u_imem_sram.mem[23] = 32'h08000b93; // 0x5C: ADDI x23, x0, 0x80
        dut.u_imem_sram.mem[24] = 32'h304ba073; // 0x60: CSRRS x0, mie, x23 (MTIE=1)
        dut.u_imem_sram.mem[25] = 32'h30046073; // 0x64: CSRRSI x0, mstatus, 8 (MIE=1)
        dut.u_imem_sram.mem[26] = 32'h001c0c13; // 0x68: ADDI x24, x24, 1
        dut.u_imem_sram.mem[27] = 32'hfe0c8ee3; // 0x6C: BEQ x25, x0, -4 (wait loop)
        dut.u_imem_sram.mem[28] = 32'h37800d13; // 0x70: ADDI x26, x0, 888 (Post-Interrupt)

        // FENCE/WFI NOPs, CSR variants (CSRRWI/CSRRSI/CSRRCI/CSRRC), Rule F2, IRQ vs Exc priority
        dut.u_imem_sram.mem[29] = 32'h0ff0000f; // 0x74: FENCE
        dut.u_imem_sram.mem[30] = 32'h10500073; // 0x78: WFI
        dut.u_imem_sram.mem[31] = 32'h342ad1f3; // 0x7C: CSRRWI x3, mcause, 0x15
        dut.u_imem_sram.mem[32] = 32'h342562f3; // 0x80: CSRRSI x5, mcause, 0x0A
        dut.u_imem_sram.mem[33] = 32'h3422f7f3; // 0x84: CSRRCI x15, mcause, 0x05
        dut.u_imem_sram.mem[34] = 32'h00800893; // 0x88: ADDI x17, x0, 0x08
        dut.u_imem_sram.mem[35] = 32'h3428ba73; // 0x8C: CSRRC x20, mcause, x17
        dut.u_imem_sram.mem[36] = 32'h34203af3; // 0x90: CSRRC x21, mcause, x0 (Rule F2)
        dut.u_imem_sram.mem[37] = 32'h34206b73; // 0x94: CSRRSI x22, mcause, 0 (Rule F2)
        dut.u_imem_sram.mem[38] = 32'h34207bf3; // 0x98: CSRRCI x23, mcause, 0 (Rule F2)
        dut.u_imem_sram.mem[39] = 32'h30047073; // 0x9C: CSRRCI x0, mstatus, 8 (MIE=0)
        dut.u_imem_sram.mem[40] = 32'hf00000b7; // 0xA0: LUI x1, 0xF0000
        dut.u_imem_sram.mem[41] = 32'h0000a423; // 0xA4: SW x0, 8(x1) (arm timer_irq=1)
        dut.u_imem_sram.mem[42] = 32'h30046073; // 0xA8: CSRRSI x0, mstatus, 8 (MIE=1)
        dut.u_imem_sram.mem[43] = 32'h00000073; // 0xAC: ECALL (priority > timer_irq)
        dut.u_imem_sram.mem[44] = 32'h22b00d93; // 0xB0: ADDI x27, x0, 555 (timer IRQ fires here)
        dut.u_imem_sram.mem[45] = 32'h3e700093; // 0xB4: ADDI x1, x0, 999
        dut.u_imem_sram.mem[46] = 32'h00000063; // 0xB8: BEQ x0, x0, 0 (Halt loop)

        // Common Trap Handler at 0x00000100 (Word 64)
        dut.u_imem_sram.mem[64] = 32'h34202e73; // 0x100: CSRRS x28, mcause, x0
        dut.u_imem_sram.mem[65] = 32'h34102ef3; // 0x104: CSRRS x29, mepc, x0
        dut.u_imem_sram.mem[66] = 32'h040e4863; // 0x108: BLT x28, x0, is_timer
        dut.u_imem_sram.mem[67] = 32'h00b00f13; // 0x10C: ADDI x30, x0, 11
        dut.u_imem_sram.mem[68] = 32'h01ee0863; // 0x110: BEQ x28, x30, handle_ecall
        dut.u_imem_sram.mem[69] = 32'h00200f13; // 0x114: ADDI x30, x0, 2
        dut.u_imem_sram.mem[70] = 32'h01ee0c63; // 0x118: BEQ x28, x30, handle_illegal
        dut.u_imem_sram.mem[71] = 32'h0240006f; // 0x11C: JAL x0, check_misaligned

        // ECALL handler
        dut.u_imem_sram.mem[72] = 32'h000e0313; // 0x120: ADDI x6, x28, 0
        dut.u_imem_sram.mem[73] = 32'h000e8393; // 0x124: ADDI x7, x29, 0
        dut.u_imem_sram.mem[74] = 32'h06f00413; // 0x128: ADDI x8, x0, 111
        dut.u_imem_sram.mem[75] = 32'h0400006f; // 0x12C: JAL x0, advance_mepc_and_mret

        // Illegal instruction handler
        dut.u_imem_sram.mem[76] = 32'h000e0613; // 0x130: ADDI x12, x28, 0
        dut.u_imem_sram.mem[77] = 32'h000e8693; // 0x134: ADDI x13, x29, 0
        dut.u_imem_sram.mem[78] = 32'h14d00713; // 0x138: ADDI x14, x0, 333
        dut.u_imem_sram.mem[79] = 32'h0300006f; // 0x13C: JAL x0, advance_mepc_and_mret

        // Misaligned load/store handler
        dut.u_imem_sram.mem[80] = 32'h00400f13; // 0x140: ADDI x30, x0, 4
        dut.u_imem_sram.mem[81] = 32'h01ee0663; // 0x144: BEQ x28, x30, handle_load_mis
        dut.u_imem_sram.mem[82] = 32'h29a00913; // 0x148: ADDI x18, x0, 666
        dut.u_imem_sram.mem[83] = 32'h0200006f; // 0x14C: JAL x0, advance_mepc_and_mret
        dut.u_imem_sram.mem[84] = 32'h1bc00813; // 0x150: ADDI x16, x0, 444
        dut.u_imem_sram.mem[85] = 32'h0180006f; // 0x154: JAL x0, advance_mepc_and_mret

        // Timer Interrupt handler (returns directly via hardware-captured mepc)
        dut.u_imem_sram.mem[86] = 32'h30900c93; // 0x158: ADDI x25, x0, 777
        dut.u_imem_sram.mem[87] = 32'hf0000f37; // 0x15C: LUI x30, 0xF0000
        dut.u_imem_sram.mem[88] = 32'hfff00f93; // 0x160: ADDI x31, x0, -1
        dut.u_imem_sram.mem[89] = 32'h01ff2423; // 0x164: SW x31, 8(x30) (Clear timer)
        dut.u_imem_sram.mem[90] = 32'h30200073; // 0x168: MRET

        // Advance mepc by 4 and MRET for synchronous exceptions
        dut.u_imem_sram.mem[91] = 32'h004e8e93; // 0x16C: ADDI x29, x29, 4
        dut.u_imem_sram.mem[92] = 32'h341e9073; // 0x170: CSRRW x0, mepc, x29
        dut.u_imem_sram.mem[93] = 32'h30200073; // 0x174: MRET

        #15 rst_n = 1;
        #4500;

        $display("------------------------------------------------------------");
        $display("VERIFYING PHASE 3 MACHINE-MODE CSRS, TRAPS & CLINT TIMER");
        $display("------------------------------------------------------------");

        // 1. Basic CSRRW & CSRRS
        if (dut.u_core.u_regfile.rf[2] === 32'h00000100)
            $display("[PASS] CSRRS read mtvec: x2 = 0x%08h", dut.u_core.u_regfile.rf[2]);
        else begin
            $display("[FAIL] x2 mismatch: Got 0x%08h, Expected 0x00000100", dut.u_core.u_regfile.rf[2]);
            errors = errors + 1;
        end

        // 2. Rule F1: CSR-to-CSR RAW Hazard Stall
        if (dut.u_core.u_regfile.rf[4] === 32'h00000100)
            $display("[PASS] Rule F1 CSR Hazard Interlock: x4 = 0x%08h", dut.u_core.u_regfile.rf[4]);
        else begin
            $display("[FAIL] x4 mismatch: Got 0x%08h, Expected 0x00000100", dut.u_core.u_regfile.rf[4]);
            errors = errors + 1;
        end

        // 3. ECALL Exception (cause = 11, mepc = 0x14)
        if (dut.u_core.u_regfile.rf[6] === 32'd11)
            $display("[PASS] ECALL mcause: x6 = %0d", dut.u_core.u_regfile.rf[6]);
        else begin
            $display("[FAIL] x6 mismatch: Got %0d, Expected 11", dut.u_core.u_regfile.rf[6]);
            errors = errors + 1;
        end

        if (snap_ecall_mepc === 32'h00000014)
            $display("[PASS] ECALL mepc: x7 = 0x%08h", snap_ecall_mepc);
        else begin
            $display("[FAIL] ECALL mepc mismatch: Got 0x%08h, Expected 0x00000014", snap_ecall_mepc);
            errors = errors + 1;
        end

        if (dut.u_core.u_regfile.rf[8] === 32'd111)
            $display("[PASS] ECALL ISR executed: x8 = %0d", dut.u_core.u_regfile.rf[8]);
        else begin
            $display("[FAIL] x8 mismatch: Got %0d, Expected 111", dut.u_core.u_regfile.rf[8]);
            errors = errors + 1;
        end

        if (dut.u_core.u_regfile.rf[9] === 32'd222)
            $display("[PASS] ECALL MRET returned: x9 = %0d", dut.u_core.u_regfile.rf[9]);
        else begin
            $display("[FAIL] x9 mismatch: Got %0d, Expected 222", dut.u_core.u_regfile.rf[9]);
            errors = errors + 1;
        end

        // 4. Illegal Instruction Exception (cause = 2, mepc = 0x1C)
        if (dut.u_core.u_regfile.rf[12] === 32'd2)
            $display("[PASS] Illegal Instruction mcause: x12 = %0d", dut.u_core.u_regfile.rf[12]);
        else begin
            $display("[FAIL] x12 mismatch: Got %0d, Expected 2", dut.u_core.u_regfile.rf[12]);
            errors = errors + 1;
        end

        if (dut.u_core.u_regfile.rf[13] === 32'h0000001C)
            $display("[PASS] Illegal Instruction mepc: x13 = 0x%08h", dut.u_core.u_regfile.rf[13]);
        else begin
            $display("[FAIL] x13 mismatch: Got 0x%08h, Expected 0x0000001C", dut.u_core.u_regfile.rf[13]);
            errors = errors + 1;
        end

        if (dut.u_core.u_regfile.rf[14] === 32'd333)
            $display("[PASS] Illegal Instruction ISR executed: x14 = %0d", dut.u_core.u_regfile.rf[14]);
        else begin
            $display("[FAIL] x14 mismatch: Got %0d, Expected 333", dut.u_core.u_regfile.rf[14]);
            errors = errors + 1;
        end

        if (dut.u_core.u_regfile.rf[10] === 32'd444)
            $display("[PASS] Illegal Instruction MRET returned: x10 = %0d", dut.u_core.u_regfile.rf[10]);
        else begin
            $display("[FAIL] x10 mismatch: Got %0d, Expected 444", dut.u_core.u_regfile.rf[10]);
            errors = errors + 1;
        end

        // 5. Misaligned Load Exception (cause = 4)
        if (dut.u_core.u_regfile.rf[16] === 32'd444)
            $display("[PASS] Misaligned Load Trap handled: x16 = %0d", dut.u_core.u_regfile.rf[16]);
        else begin
            $display("[FAIL] x16 mismatch: Got %0d, Expected 444", dut.u_core.u_regfile.rf[16]);
            errors = errors + 1;
        end

        if (dut.u_core.u_regfile.rf[11] === 32'd555)
            $display("[PASS] Misaligned Load MRET returned: x11 = %0d", dut.u_core.u_regfile.rf[11]);
        else begin
            $display("[FAIL] x11 mismatch: Got %0d, Expected 555", dut.u_core.u_regfile.rf[11]);
            errors = errors + 1;
        end

        // 6. Misaligned Store Exception (cause = 6) & Memory Protection (Rule F3)
        if (dut.u_core.u_regfile.rf[18] === 32'd666)
            $display("[PASS] Misaligned Store Trap handled: x18 = %0d", dut.u_core.u_regfile.rf[18]);
        else begin
            $display("[FAIL] x18 mismatch: Got %0d, Expected 666", dut.u_core.u_regfile.rf[18]);
            errors = errors + 1;
        end

        if (dut.u_core.u_regfile.rf[19] === 32'hCAFEBABE)
            $display("[PASS] Rule F3 Memory Protection (SRAM Intact): x19 = 0x%08h", dut.u_core.u_regfile.rf[19]);
        else begin
            $display("[FAIL] x19 mismatch: Got 0x%08h, Expected 0xCAFEBABE", dut.u_core.u_regfile.rf[19]);
            errors = errors + 1;
        end

        // 7. CLINT Timer Interrupt with Hardware mepc Loop Resume
        if (dut.u_core.u_regfile.rf[25] === 32'd777)
            $display("[PASS] CLINT Timer Interrupt handled: x25 = %0d", dut.u_core.u_regfile.rf[25]);
        else begin
            $display("[FAIL] x25 mismatch: Got %0d, Expected 777", dut.u_core.u_regfile.rf[25]);
            errors = errors + 1;
        end

        if (snap_post_timer_seen &&
            (snap_timer_mepc === 32'h00000068 || snap_timer_mepc === 32'h0000006C) &&
            dut.u_core.u_regfile.rf[24] >= 32'd1 &&
            dut.u_core.u_regfile.rf[26] === 32'd888) begin
            $display("[PASS] Timer IRQ hardware mepc (0x%08h) resumed loop and reached x26 = 888", snap_timer_mepc);
        end else begin
            $display("[FAIL] Timer IRQ hardware mepc/resume mismatch: seen=%0b mepc=0x%08h x24=%0d x26=%0d",
                     snap_post_timer_seen, snap_timer_mepc, dut.u_core.u_regfile.rf[24], dut.u_core.u_regfile.rf[26]);
            errors = errors + 1;
        end

        // 8. FENCE and WFI NOPs + MRET retirement
        if (fence_retire_cnt === 1 && wfi_retire_cnt === 1 && mret_retire_cnt === 7) begin
            $display("[PASS] FENCE, WFI, and MRET (7x) retired cleanly without trapping");
        end else begin
            $display("[FAIL] FENCE/WFI/MRET retire mismatch: fence=%0d wfi=%0d mret=%0d",
                     fence_retire_cnt, wfi_retire_cnt, mret_retire_cnt);
            errors = errors + 1;
        end

        // 9. Untested CSR variants (CSRRWI, CSRRSI, CSRRCI, CSRRC) & Rule F2 write suppression
        if (dut.u_core.u_regfile.rf[3]  === 32'h80000007 &&
            dut.u_core.u_regfile.rf[5]  === 32'h00000015 &&
            dut.u_core.u_regfile.rf[15] === 32'h0000001F &&
            dut.u_core.u_regfile.rf[20] === 32'h0000001A &&
            dut.u_core.u_regfile.rf[21] === 32'h00000012 &&
            dut.u_core.u_regfile.rf[22] === 32'h00000012 &&
            dut.u_core.u_regfile.rf[23] === 32'h00000012 &&
            rule_f2_ok_cnt === 5) begin
            $display("[PASS] CSRRWI/CSRRSI/CSRRCI/CSRRC & Rule F2 write suppression (5/5)");
        end else begin
            $display("[FAIL] CSR variants mismatch: x3=0x%08h x5=0x%08h x15=0x%08h x20=0x%08h x21=0x%08h x22=0x%08h x23=0x%08h f2=%0d",
                     dut.u_core.u_regfile.rf[3], dut.u_core.u_regfile.rf[5], dut.u_core.u_regfile.rf[15],
                     dut.u_core.u_regfile.rf[20], dut.u_core.u_regfile.rf[21], dut.u_core.u_regfile.rf[22],
                     dut.u_core.u_regfile.rf[23], rule_f2_ok_cnt);
            errors = errors + 1;
        end

        // 10. Interrupt vs Synchronous Exception Priority (ECALL beats pending Timer IRQ)
        if (trap_cnt === 7 &&
            trap_is_irq[5] === 1'b0 && trap_cause[5] === 31'd11 && trap_pc[5] === 32'h000000AC &&
            trap_is_irq[6] === 1'b1 && trap_cause[6] === 31'd7  && trap_pc[6] === 32'h000000B4 &&
            dut.u_core.u_regfile.rf[27] === 32'd555 &&
            dut.u_core.u_regfile.rf[1]  === 32'd999) begin
            $display("[PASS] Exception > Interrupt priority (ECALL@0xAC before TimerIRQ@0xB4)");
        end else begin
            $display("[FAIL] Priority check failed: trap_cnt=%0d t5=(%0b,%0d,0x%08h) t6=(%0b,%0d,0x%08h) x27=%0d x1=%0d",
                     trap_cnt, trap_is_irq[5], trap_cause[5], trap_pc[5],
                     trap_is_irq[6], trap_cause[6], trap_pc[6],
                     dut.u_core.u_regfile.rf[27], dut.u_core.u_regfile.rf[1]);
            errors = errors + 1;
        end

        // 11. mtval capture on Phase 3 illegal inst & misaligned load/store
        if (trap_val[1] === 32'hFFFFFFFF &&
            trap_val[2] === 32'h00010001 &&
            trap_val[3] === 32'h00010002 &&
            trap_val[4] === 32'd0) begin
            $display("[PASS] Phase 3 mtval exact: illegal=0x%08h, misalign_ld=0x%08h, misalign_st=0x%08h, irq=0x%08h",
                     trap_val[1], trap_val[2], trap_val[3], trap_val[4]);
        end else begin
            $display("[FAIL] Phase 3 mtval mismatch: t1=0x%08h t2=0x%08h t3=0x%08h t4=0x%08h",
                     trap_val[1], trap_val[2], trap_val[3], trap_val[4]);
            errors = errors + 1;
        end

        // ====================================================================
        // Phase 4 Directed Checks: mscratch, ebreak, mtval, illegal funct7/funct3
        // ====================================================================
        phase4_active = 1'b1;
        rst_n = 1'b0;
        trap_cnt = 0;
        for (k = 0; k < 256; k = k + 1) begin
            dut.u_imem_sram.mem[k] = 32'h00000013;
        end

        dut.u_imem_sram.mem[ 0] = 32'h10000093; // 0x00: ADDI x1, x0, 0x100
        dut.u_imem_sram.mem[ 1] = 32'h30509073; // 0x04: CSRRW x0, mtvec, x1
        dut.u_imem_sram.mem[ 2] = 32'h12345137; // 0x08: LUI x2, 0x12345
        dut.u_imem_sram.mem[ 3] = 32'h67810113; // 0x0C: ADDI x2, x2, 0x678 (x2 = 0x12345678)
        dut.u_imem_sram.mem[ 4] = 32'h34011073; // 0x10: CSRRW x0, mscratch, x2
        dut.u_imem_sram.mem[ 5] = 32'h340021f3; // 0x14: CSRRS x3, mscratch, x0 (bypass/interlock)
        dut.u_imem_sram.mem[ 6] = 32'h340fd273; // 0x18: CSRRWI x4, mscratch, 0x1F
        dut.u_imem_sram.mem[ 7] = 32'h340022f3; // 0x1C: CSRRS x5, mscratch, x0
        dut.u_imem_sram.mem[ 8] = 32'h00100073; // 0x20: EBREAK
        dut.u_imem_sram.mem[ 9] = 32'h02310333; // 0x24: MUL x6, x2, x3 (invalid funct7=0000001)
        dut.u_imem_sram.mem[10] = 32'h02111313; // 0x28: SLLI x6, x2, 1 with funct7=0000001 (illegal)
        dut.u_imem_sram.mem[11] = 32'h0000b303; // 0x2C: LD x6, 0(x1) (invalid load funct3=011)
        dut.u_imem_sram.mem[12] = 32'h0060b023; // 0x30: SD x6, 0(x1) (invalid store funct3=011)
        dut.u_imem_sram.mem[13] = 32'h30900513; // 0x34: ADDI x10, x0, 777
        dut.u_imem_sram.mem[14] = 32'h301023f3; // 0x38: CSRRS x7, misa, x0
        dut.u_imem_sram.mem[15] = 32'h30111473; // 0x3C: CSRRW x8, misa, x2 (RO WARL write ignored)
        dut.u_imem_sram.mem[16] = 32'h301024f3; // 0x40: CSRRS x9, misa, x0
        dut.u_imem_sram.mem[17] = 32'h34311073; // 0x44: CSRRW x0, mtval, x2 (SW write)
        dut.u_imem_sram.mem[18] = 32'h343025f3; // 0x48: CSRRS x11, mtval, x0
        dut.u_imem_sram.mem[19] = 32'hf0000637; // 0x4C: LUI x12, 0xF0000
        dut.u_imem_sram.mem[20] = 32'h123456b7; // 0x50: LUI x13, 0x12345
        dut.u_imem_sram.mem[21] = 32'h67868693; // 0x54: ADDI x13, x13, 0x678
        dut.u_imem_sram.mem[22] = 32'h00d62423; // 0x58: SW x13, 8(x12)  (mtimecmp_lo)
        dut.u_imem_sram.mem[23] = 32'h00162623; // 0x5C: SW x1,  12(x12) (mtimecmp_hi)
        dut.u_imem_sram.mem[24] = 32'h00862703; // 0x60: LW x14, 8(x12)  (read mtimecmp_lo)
        dut.u_imem_sram.mem[25] = 32'h00c62783; // 0x64: LW x15, 12(x12) (read mtimecmp_hi)
        dut.u_imem_sram.mem[26] = 32'hfff00813; // 0x68: ADDI x16, x0, -1
        dut.u_imem_sram.mem[27] = 32'h01062423; // 0x6C: SW x16, 8(x12)
        dut.u_imem_sram.mem[28] = 32'h01062623; // 0x70: SW x16, 12(x12)
        dut.u_imem_sram.mem[29] = 32'h00062883; // 0x74: LW x17, 0(x12)  (save mtime_lo)
        dut.u_imem_sram.mem[30] = 32'h00d62023; // 0x78: SW x13, 0(x12)  (write mtime_lo)
        dut.u_imem_sram.mem[31] = 32'h00162223; // 0x7C: SW x1,  4(x12)  (write mtime_hi)
        dut.u_imem_sram.mem[32] = 32'h00462903; // 0x80: LW x18, 4(x12)  (read mtime_hi)
        dut.u_imem_sram.mem[33] = 32'h00062223; // 0x84: SW x0,  4(x12)  (restore mtime_hi)
        dut.u_imem_sram.mem[34] = 32'h01162023; // 0x88: SW x17, 0(x12)  (restore mtime_lo)
        dut.u_imem_sram.mem[35] = 32'h00000063; // 0x8C: BEQ x0, x0, 0 (Halt loop)

        // Phase 4 Trap Handler at 0x100 (Word 64)
        dut.u_imem_sram.mem[64] = 32'h34202e73; // 0x100: CSRRS x28, mcause, x0
        dut.u_imem_sram.mem[65] = 32'h34102ef3; // 0x104: CSRRS x29, mepc, x0
        dut.u_imem_sram.mem[66] = 32'h34302f73; // 0x108: CSRRS x30, mtval, x0
        dut.u_imem_sram.mem[67] = 32'h004e8e93; // 0x10C: ADDI x29, x29, 4
        dut.u_imem_sram.mem[68] = 32'h341e9073; // 0x110: CSRRW x0, mepc, x29
        dut.u_imem_sram.mem[69] = 32'h30200073; // 0x114: MRET

        #15 rst_n = 1'b1;
        #2500;

        if (dut.u_core.u_regfile.rf[3] === 32'h12345678 &&
            dut.u_core.u_regfile.rf[4] === 32'h12345678 &&
            dut.u_core.u_regfile.rf[5] === 32'h0000001F) begin
            $display("[PASS] mscratch RW/bypass exact: x3=0x%08h x4=0x%08h x5=0x%08h",
                     dut.u_core.u_regfile.rf[3], dut.u_core.u_regfile.rf[4], dut.u_core.u_regfile.rf[5]);
        end else begin
            $display("[FAIL] mscratch mismatch: x3=0x%08h x4=0x%08h x5=0x%08h",
                     dut.u_core.u_regfile.rf[3], dut.u_core.u_regfile.rf[4], dut.u_core.u_regfile.rf[5]);
            errors = errors + 1;
        end

        if (trap_cnt === 5 &&
            trap_cause[0] === 31'd3 && trap_pc[0] === 32'h00000020 && trap_val[0] === 32'h00000020 &&
            trap_cause[1] === 31'd2 && trap_pc[1] === 32'h00000024 && trap_val[1] === 32'h02310333 &&
            trap_cause[2] === 31'd2 && trap_pc[2] === 32'h00000028 && trap_val[2] === 32'h02111313 &&
            trap_cause[3] === 31'd2 && trap_pc[3] === 32'h0000002C && trap_val[3] === 32'h0000B303 &&
            trap_cause[4] === 31'd2 && trap_pc[4] === 32'h00000030 && trap_val[4] === 32'h0060B023 &&
            dut.u_core.u_regfile.rf[10] === 32'd777 &&
            dut.u_core.u_regfile.rf[7]  === 32'h40000100 &&
            dut.u_core.u_regfile.rf[8]  === 32'h40000100 &&
            dut.u_core.u_regfile.rf[9]  === 32'h40000100 &&
            dut.u_core.u_regfile.rf[28] === 32'd2 &&
            dut.u_core.u_regfile.rf[30] === 32'h0060B023) begin
            $display("[PASS] EBREAK (mcause=3, mepc/mtval=0x20), misa RO (0x40000100), & illegal funct7/funct3 exact");
        end else begin
            $display("[FAIL] Phase 4 traps mismatch: cnt=%0d t0=(%0d,0x%08h,0x%08h) t1=(%0d,0x%08h,0x%08h) t2=(%0d,0x%08h,0x%08h) t3=(%0d,0x%08h,0x%08h) t4=(%0d,0x%08h,0x%08h) x10=%0d x28=%0d x30=0x%08h",
                     trap_cnt,
                     trap_cause[0], trap_pc[0], trap_val[0],
                     trap_cause[1], trap_pc[1], trap_val[1],
                     trap_cause[2], trap_pc[2], trap_val[2],
                     trap_cause[3], trap_pc[3], trap_val[3],
                     trap_cause[4], trap_pc[4], trap_val[4],
                     dut.u_core.u_regfile.rf[10], dut.u_core.u_regfile.rf[28], dut.u_core.u_regfile.rf[30]);
            errors = errors + 1;
        end

        if (dut.u_core.u_regfile.rf[11] === 32'h12345678 &&
            dut.u_core.u_regfile.rf[14] === 32'h12345678 &&
            dut.u_core.u_regfile.rf[15] === 32'h00000100 &&
            dut.u_core.u_regfile.rf[18] === 32'h00000100) begin
            $display("[PASS] mtval SW RW & CLINT mtime write / mtimecmp readback exact: x11=0x%08h x14=0x%08h x15=0x%08h x18=0x%08h",
                     dut.u_core.u_regfile.rf[11], dut.u_core.u_regfile.rf[14],
                     dut.u_core.u_regfile.rf[15], dut.u_core.u_regfile.rf[18]);
        end else begin
            $display("[FAIL] mtval/CLINT RW mismatch: x11=0x%08h x14=0x%08h x15=0x%08h x18=0x%08h",
                     dut.u_core.u_regfile.rf[11], dut.u_core.u_regfile.rf[14],
                     dut.u_core.u_regfile.rf[15], dut.u_core.u_regfile.rf[18]);
            errors = errors + 1;
        end

        $display("------------------------------------------------------------");
        if (errors == 0) begin
            $display("[PHASE 3 TRAP & CSR VERIFICATION PASSED] All 20 checks clean. 0 errors.");
        end else begin
            $display("[PHASE 3 TRAP & CSR VERIFICATION FAILED] %0d error(s) found.", errors);
            $fatal(1);
        end
        $display("------------------------------------------------------------");

        $finish;
    end

endmodule
