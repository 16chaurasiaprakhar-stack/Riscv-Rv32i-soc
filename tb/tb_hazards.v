`timescale 1ns / 1ps
`include "rv32i_defs.vh"

module tb_hazards;

    reg         clk;
    reg         rst_n;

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
    integer active_test = 0;

    // Test 1 monitors
    integer t1_simul_stall_branch_cnt = 0;
    integer t1_flushed_retire_cnt     = 0;
    reg         t1_prev_retire_valid;
    reg  [31:0] t1_prev_retire_pc;

    // Test 2 Wishbone cycle-by-cycle monitors
    reg         t2_mon_en;
    integer     t2_mon_win; // 1: indep 2x LW, 2: dep 2x LW, 3: 3x LW
    integer     t2_ack_cnt_w1;
    integer     t2_ack_cnt_w2;
    integer     t2_ack_cnt_w3;
    integer     t2_req_start_cnt;
    integer     t2_ack_total_cnt;
    reg  [31:0] t2_ack_addrs [0:15];
    reg         t2_prev_req;
    reg         t2_prev_ack;
    reg  [31:0] t2_req_addr_hold;
    integer     t2_pending_acks;
    reg         t2_prev_retire_valid;
    reg  [31:0] t2_prev_retire_pc;

    // Test 3 timer interrupt monitors
    reg         prev_timer_irq;
    integer     t3_irq_trap_cnt;
    reg  [31:0] t3_trap_wb_pc   [0:7];
    reg  [31:0] t3_trap_wb_inst [0:7];
    reg  [31:0] t3_trap_mepc    [0:7];
    reg  [30:0] t3_trap_cause   [0:7];
    reg         t3_irq_rose_on_trap [0:7];
    integer     t3_flushed_retire_cnt = 0;

    // Test 4 CSR FWD_EX monitors
    integer     t4_flushed_retire_cnt = 0;
    reg         t4_saw_x8;
    reg  [31:0] t4_first_x8;
    reg         t4_saw_x3;
    reg  [31:0] t4_first_x3;

    // Test 5 Unmapped Wishbone bus-error monitors
    integer     t5_trap_cnt;
    reg         t5_trap_is_irq [0:7];
    reg  [30:0] t5_trap_cause  [0:7];
    reg  [31:0] t5_trap_pc     [0:7];
    integer     t5_err_slave_sel_err;
    integer     t5_trap_retire_err;

    // Test 6 FWD_MEM & regfile WB bypass monitors
    integer     t6_flushed_retire_cnt = 0;

    // Test 7 Boundary-adjacent & straddling access monitors
    integer     t7_trap_cnt;
    reg         t7_trap_is_irq [0:15];
    reg  [30:0] t7_trap_cause  [0:15];
    reg  [31:0] t7_trap_pc     [0:15];
    integer     t7_err_slave_sel_err;
    integer     t7_trap_retire_err;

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

    task reset_and_clear_mem;
        integer idx;
        begin
            rst_n = 1'b0;
            t2_mon_en            = 1'b0;
            t2_mon_win           = 0;
            t2_prev_req          = 1'b0;
            t2_prev_ack          = 1'b0;
            t2_pending_acks      = 0;
            t1_prev_retire_valid = 1'b0;
            t1_prev_retire_pc    = 32'd0;
            t2_prev_retire_valid = 1'b0;
            t2_prev_retire_pc    = 32'd0;
            prev_timer_irq       = 1'b0;
            t4_saw_x8            = 1'b0;
            t4_first_x8          = 32'd0;
            t4_saw_x3            = 1'b0;
            t4_first_x3          = 32'd0;
            t5_trap_cnt          = 0;
            t5_err_slave_sel_err = 0;
            t5_trap_retire_err   = 0;
            t7_trap_cnt          = 0;
            t7_err_slave_sel_err = 0;
            t7_trap_retire_err   = 0;
            for (idx = 0; idx < 256; idx = idx + 1) begin
                dut.u_imem_sram.mem[idx]        = 32'h00000013;
                dut.u_dmem_sram.u_sram.mem[idx] = 32'd0;
            end
            @(negedge clk);
        end
    endtask

    task release_reset;
        begin
            @(posedge clk);
            @(posedge clk);
            @(negedge clk);
            rst_n = 1'b1;
        end
    endtask

    // Cycle-by-cycle adversarial monitors
    always @(posedge clk) begin
        if (rst_n) begin
            // -----------------------------------------------------------------
            // TEST 1 Monitor: Simultaneous mem_stall + EX branch/jump resolution
            // -----------------------------------------------------------------
            if (active_test == 1) begin
                if (dut.u_core.mem_stall &&
                    (dut.u_core.safe_branch_taken || dut.u_core.safe_jal || dut.u_core.safe_jalr)) begin
                    t1_simul_stall_branch_cnt = t1_simul_stall_branch_cnt + 1;
                    $display("[T1-MON] Cycle %0d | SIMUL mem_stall=1 (mem_pc=0x%08h) + EX redirect=1 (ex_pc=0x%08h -> 0x%08h)",
                             cycles, dut.u_core.mem_pc, dut.u_core.ex_pc, dut.u_core.ex_next_pc);
                end

                if (retire_valid) begin
                    if (t1_prev_retire_valid && (retire_pc == t1_prev_retire_pc) &&
                        (retire_pc != 32'h00000060)) begin
                        $display("[FAIL][T1] Duplicate retirement at PC 0x%08h", retire_pc);
                        errors = errors + 1;
                    end
                    if (retire_pc == 32'h00000014 || retire_pc == 32'h00000018 ||
                        retire_pc == 32'h00000030 || retire_pc == 32'h00000034 ||
                        retire_pc == 32'h0000004C || retire_pc == 32'h00000050) begin
                        $display("[FAIL][T1] Flushed instruction retired at PC 0x%08h (inst=0x%08h)",
                                 retire_pc, retire_inst);
                        t1_flushed_retire_cnt = t1_flushed_retire_cnt + 1;
                        errors = errors + 1;
                    end
                end
                t1_prev_retire_valid <= retire_valid;
                t1_prev_retire_pc    <= retire_pc;
            end

            // -----------------------------------------------------------------
            // TEST 2 Monitor: Cycle-by-cycle Wishbone & dmem_re checks
            // -----------------------------------------------------------------
            if (active_test == 2) begin
                if (retire_valid && t2_prev_retire_valid &&
                    (retire_pc == t2_prev_retire_pc) && (retire_pc != 32'h00000038)) begin
                    $display("[FAIL][T2] Duplicate retirement at PC 0x%08h", retire_pc);
                    errors = errors + 1;
                end
                t2_prev_retire_valid <= retire_valid;
                t2_prev_retire_pc    <= retire_pc;
            end

            if (active_test == 2 && t2_mon_en) begin
                if (dut.wb_m_ack && retire_valid) begin
                    $display("[FAIL][T2] Cycle %0d | retire_valid asserted during mem_stall bubble (wb_ack=1, retire_pc=0x%08h)",
                             cycles, retire_pc);
                    errors = errors + 1;
                end
                // Check wb_cyc / wb_stb / dmem_re consistency
                if (dut.wb_m_cyc !== dut.wb_m_stb) begin
                    $display("[FAIL][T2] Cycle %0d | wb_cyc (%b) != wb_stb (%b)",
                             cycles, dut.wb_m_cyc, dut.wb_m_stb);
                    errors = errors + 1;
                end

                if (dut.wb_m_ack && !(dut.wb_m_cyc && dut.wb_m_stb)) begin
                    $display("[FAIL][T2] Cycle %0d | Spurious wb_ack without wb_cyc && wb_stb!", cycles);
                    errors = errors + 1;
                end

                if (dut.wb_m_ack && t2_prev_ack) begin
                    $display("[FAIL][T2] Cycle %0d | Double/consecutive wb_ack without new request cycle!", cycles);
                    errors = errors + 1;
                end

                // Track request launch (either new assertion or cycle immediately after prior ack)
                if (dut.dmem_re && dut.wb_m_cyc && dut.wb_m_stb && !dut.wb_m_ack) begin
                    if (!t2_prev_req || t2_prev_ack) begin
                        t2_req_start_cnt = t2_req_start_cnt + 1;
                        t2_req_addr_hold = dut.dmem_addr;
                        t2_pending_acks  = t2_pending_acks + 1;
                    end else if (dut.dmem_addr !== t2_req_addr_hold) begin
                        $display("[FAIL][T2] Cycle %0d | dmem_addr changed mid-stall from 0x%08h to 0x%08h!",
                                 cycles, t2_req_addr_hold, dut.dmem_addr);
                        errors = errors + 1;
                    end
                end

                // Track ack completion
                if (dut.wb_m_ack) begin
                    if (t2_ack_total_cnt < 16) begin
                        t2_ack_addrs[t2_ack_total_cnt] = dut.dmem_addr;
                    end
                    t2_ack_total_cnt = t2_ack_total_cnt + 1;
                    t2_pending_acks  = t2_pending_acks - 1;
                    if (t2_pending_acks < 0) begin
                        $display("[FAIL][T2] Cycle %0d | Unexpected wb_ack (pending < 0)!", cycles);
                        errors = errors + 1;
                    end
                    if (t2_mon_win == 1) t2_ack_cnt_w1 = t2_ack_cnt_w1 + 1;
                    if (t2_mon_win == 2) t2_ack_cnt_w2 = t2_ack_cnt_w2 + 1;
                    if (t2_mon_win == 3) t2_ack_cnt_w3 = t2_ack_cnt_w3 + 1;
                    $display("[T2-WB] Cycle %0d | win=%0d ACK addr=0x%08h rdata=0x%08h cyc=%b stb=%b re=%b",
                             cycles, t2_mon_win, dut.dmem_addr, dut.dmem_rdata,
                             dut.wb_m_cyc, dut.wb_m_stb, dut.dmem_re);
                end

                t2_prev_req <= (dut.dmem_re && dut.wb_m_cyc && dut.wb_m_stb);
                t2_prev_ack <= dut.wb_m_ack;
            end

            // -----------------------------------------------------------------
            // TEST 3 Monitor: Exact-cycle timer IRQ on WB taken branch / jump
            // -----------------------------------------------------------------
            if (active_test == 3) begin
                if (dut.u_core.commit_trap_valid && dut.u_core.commit_trap_is_interrupt) begin
                    if (t3_irq_trap_cnt < 8) begin
                        t3_trap_wb_pc[t3_irq_trap_cnt]      <= dut.u_core.wb_pc;
                        t3_trap_wb_inst[t3_irq_trap_cnt]    <= dut.u_core.wb_inst;
                        t3_trap_mepc[t3_irq_trap_cnt]       <= dut.u_core.commit_trap_pc;
                        t3_trap_cause[t3_irq_trap_cnt]      <= dut.u_core.commit_trap_cause;
                        t3_irq_rose_on_trap[t3_irq_trap_cnt]<= (timer_irq && !prev_timer_irq);
                    end
                    $display("[T3-IRQ] Cycle %0d | timer_irq rose=%0b | wb_pc=0x%08h wb_inst=0x%08h | captured mepc=0x%08h",
                             cycles, (timer_irq && !prev_timer_irq), dut.u_core.wb_pc,
                             dut.u_core.wb_inst, dut.u_core.commit_trap_pc);
                    t3_irq_trap_cnt <= t3_irq_trap_cnt + 1;
                end

                if (retire_valid) begin
                    if (retire_pc == 32'h00000038 || retire_pc == 32'h0000003C ||
                        retire_pc == 32'h00000060 || retire_pc == 32'h00000064 ||
                        retire_pc == 32'h00000088 || retire_pc == 32'h0000008C) begin
                        $display("[FAIL][T3] Flushed instruction retired at PC 0x%08h", retire_pc);
                        t3_flushed_retire_cnt = t3_flushed_retire_cnt + 1;
                        errors = errors + 1;
                    end
                end
            end

            prev_timer_irq <= timer_irq;

            // -----------------------------------------------------------------
            // TEST 4 Monitor: CSRRS/CSRRWI -> immediate ADDI/JALR (FWD_EX)
            // -----------------------------------------------------------------
            if (active_test == 4 && retire_valid) begin
                if (retire_pc == 32'h00000018 && !t4_saw_x8) begin
                    t4_saw_x8   <= 1'b1;
                    t4_first_x8 <= retire_wdata;
                end
                if (retire_pc == 32'h00000024 && !t4_saw_x3) begin
                    t4_saw_x3   <= 1'b1;
                    t4_first_x3 <= retire_wdata;
                end
                if (retire_pc == 32'h00000034 || retire_pc == 32'h00000038) begin
                    $display("[FAIL][T4] Flushed instruction retired at PC 0x%08h", retire_pc);
                    t4_flushed_retire_cnt = t4_flushed_retire_cnt + 1;
                    errors = errors + 1;
                end
            end

            // -----------------------------------------------------------------
            // TEST 5 Monitor: Unmapped Wishbone error & trap capture
            // -----------------------------------------------------------------
            if (active_test == 5) begin
                if (dut.wb_m_err && (dut.s0_stb || dut.s1_stb || dut.s2_stb ||
                                     dut.s0_cyc || dut.s1_cyc || dut.s2_cyc)) begin
                    $display("[FAIL][T5] Cycle %0d | Slave stb/cyc asserted during wb_m_err!", cycles);
                    t5_err_slave_sel_err = t5_err_slave_sel_err + 1;
                    errors = errors + 1;
                end
                if (dut.u_core.commit_trap_valid) begin
                    if (t5_trap_cnt < 8) begin
                        t5_trap_is_irq[t5_trap_cnt] <= dut.u_core.commit_trap_is_interrupt;
                        t5_trap_cause[t5_trap_cnt]  <= dut.u_core.commit_trap_cause;
                        t5_trap_pc[t5_trap_cnt]     <= dut.u_core.commit_trap_pc;
                    end
                    $display("[T5-TRAP] Cycle %0d | irq=%0b cause=%0d mepc=0x%08h",
                             cycles, dut.u_core.commit_trap_is_interrupt,
                             dut.u_core.commit_trap_cause, dut.u_core.commit_trap_pc);
                    t5_trap_cnt <= t5_trap_cnt + 1;
                end
                if (retire_valid && (retire_pc == 32'h00000010 || retire_pc == 32'h00000020 ||
                                     retire_pc == 32'h0000002C || retire_pc == 32'h00000034)) begin
                    $display("[FAIL][T5] Faulting instruction retired at PC 0x%08h", retire_pc);
                    t5_trap_retire_err = t5_trap_retire_err + 1;
                    errors = errors + 1;
                end
            end

            // -----------------------------------------------------------------
            // TEST 6 Monitor: Flushed instructions after JAL/JALR
            // -----------------------------------------------------------------
            if (active_test == 6 && retire_valid) begin
                if (retire_pc == 32'h00000034 || retire_pc == 32'h00000038 ||
                    retire_pc == 32'h00000048 || retire_pc == 32'h0000004C) begin
                    $display("[FAIL][T6] Flushed instruction retired at PC 0x%08h", retire_pc);
                    t6_flushed_retire_cnt = t6_flushed_retire_cnt + 1;
                    errors = errors + 1;
                end
            end

            // -----------------------------------------------------------------
            // TEST 7 Monitor: Boundary & straddling access traps
            // -----------------------------------------------------------------
            if (active_test == 7) begin
                if (dut.wb_m_err && (dut.s0_stb || dut.s1_stb || dut.s2_stb ||
                                     dut.s0_cyc || dut.s1_cyc || dut.s2_cyc)) begin
                    $display("[FAIL][T7] Cycle %0d | Slave stb/cyc asserted during wb_m_err!", cycles);
                    t7_err_slave_sel_err = t7_err_slave_sel_err + 1;
                    errors = errors + 1;
                end
                if (dut.u_core.commit_trap_valid) begin
                    if (t7_trap_cnt < 16) begin
                        t7_trap_is_irq[t7_trap_cnt] <= dut.u_core.commit_trap_is_interrupt;
                        t7_trap_cause[t7_trap_cnt]  <= dut.u_core.commit_trap_cause;
                        t7_trap_pc[t7_trap_cnt]     <= dut.u_core.commit_trap_pc;
                    end
                    $display("[T7-TRAP] Cycle %0d | irq=%0b cause=%0d mepc=0x%08h",
                             cycles, dut.u_core.commit_trap_is_interrupt,
                             dut.u_core.commit_trap_cause, dut.u_core.commit_trap_pc);
                    t7_trap_cnt <= t7_trap_cnt + 1;
                end
                if (retire_valid && (retire_pc == 32'h0000002C || retire_pc == 32'h00000030 ||
                                     retire_pc == 32'h00000034 || retire_pc == 32'h00000038 ||
                                     retire_pc == 32'h0000003C || retire_pc == 32'h00000044 ||
                                     retire_pc == 32'h00000048)) begin
                    $display("[FAIL][T7] Faulting boundary/straddling instruction retired at PC 0x%08h", retire_pc);
                    t7_trap_retire_err = t7_trap_retire_err + 1;
                    errors = errors + 1;
                end
            end
        end
        cycles <= cycles + 1;
    end

    // Window tracking for Test 2 based on PC entering MEM stage (enable from EX->MEM boundary)
    always @(posedge clk) begin
        if (rst_n && active_test == 2) begin
            if (dut.u_core.ex_valid && dut.u_core.ex_pc == 32'h00000004) begin
                t2_mon_en  <= 1'b1;
                t2_mon_win <= 1;
            end else if (dut.u_core.mem_valid && dut.u_core.mem_pc == 32'h00000014) begin
                t2_mon_win <= 2;
            end else if (dut.u_core.mem_valid && dut.u_core.mem_pc == 32'h00000024) begin
                t2_mon_win <= 3;
            end else if (dut.u_core.wb_valid && dut.u_core.wb_pc == 32'h00000034) begin
                t2_mon_en  <= 1'b0;
            end
        end
    end

    integer j;
    initial begin
        $dumpfile("tb_hazards.vcd");
        $dumpvars(0, tb_hazards);

        clk          = 1'b0;
        rst_n        = 1'b0;
        ext_wb_dat_r = 32'd0;
        ext_wb_ack   = 1'b0;

        // =====================================================================
        // TORTURE TEST 1: Branch resolves in EX on EXACT same cycle D-SRAM
        //                 access (SW and LW in MEM) causes mem_stall
        // =====================================================================
        $display("============================================================");
        $display("TORTURE TEST 1: EX Branch/JALR + MEM mem_stall Collision");
        $display("============================================================");
        active_test = 1;
        reset_and_clear_mem();

        dut.u_imem_sram.mem[ 0] = 32'h00010537; // 0x000: LUI x10, 0x10
        dut.u_imem_sram.mem[ 1] = 32'h12300093; // 0x004: ADDI x1, x0, 0x123
        dut.u_imem_sram.mem[ 2] = 32'h12300113; // 0x008: ADDI x2, x0, 0x123
        dut.u_imem_sram.mem[ 3] = 32'h00152023; // 0x00C: SW x1, 0(x10)         (mem_stall in MEM)
        dut.u_imem_sram.mem[ 4] = 32'h00208663; // 0x010: BEQ x1, x2, +12      (-> 0x1C in EX during SW mem_stall)
        dut.u_imem_sram.mem[ 5] = 32'h3E700A13; // 0x014: ADDI x20, x0, 999    (flushed)
        dut.u_imem_sram.mem[ 6] = 32'h00152623; // 0x018: SW x1, 12(x10)       (flushed - must NOT write word 3!)
        dut.u_imem_sram.mem[ 7] = 32'h00052183; // 0x01C: LW x3, 0(x10)        (verifies SW data intact)
        dut.u_imem_sram.mem[ 8] = 32'h45600213; // 0x020: ADDI x4, x0, 0x456
        dut.u_imem_sram.mem[ 9] = 32'h00452223; // 0x024: SW x4, 4(x10)
        dut.u_imem_sram.mem[10] = 32'h00052283; // 0x028: LW x5, 0(x10)        (mem_stall in MEM)
        dut.u_imem_sram.mem[11] = 32'h00208663; // 0x02C: BEQ x1, x2, +12      (-> 0x38 in EX during LW mem_stall)
        dut.u_imem_sram.mem[12] = 32'h30900B13; // 0x030: ADDI x22, x0, 777    (flushed)
        dut.u_imem_sram.mem[13] = 32'h29A00B93; // 0x034: ADDI x23, x0, 666    (flushed)
        dut.u_imem_sram.mem[14] = 32'h00452303; // 0x038: LW x6, 4(x10)        (target itself is LW)
        dut.u_imem_sram.mem[15] = 32'h00A28C13; // 0x03C: ADDI x24, x5, 10     (0x123 + 10 = 0x12D)
        dut.u_imem_sram.mem[16] = 32'h05400393; // 0x040: ADDI x7, x0, 0x54
        dut.u_imem_sram.mem[17] = 32'h00452403; // 0x044: LW x8, 4(x10)        (mem_stall in MEM)
        dut.u_imem_sram.mem[18] = 32'h000384E7; // 0x048: JALR x9, 0(x7)       (-> 0x54 in EX during LW mem_stall, x9=0x4C)
        dut.u_imem_sram.mem[19] = 32'h22B00C93; // 0x04C: ADDI x25, x0, 555    (flushed)
        dut.u_imem_sram.mem[20] = 32'h1BC00D13; // 0x050: ADDI x26, x0, 444    (flushed)
        dut.u_imem_sram.mem[21] = 32'h00640DB3; // 0x054: ADD x27, x8, x6      (0x456 + 0x456 = 0x8AC)
        dut.u_imem_sram.mem[22] = 32'h00C52E03; // 0x058: LW x28, 12(x10)      (must read 0 - flushed SW never ran)
        dut.u_imem_sram.mem[23] = 32'h00000013; // 0x05C: NOP
        dut.u_imem_sram.mem[24] = 32'h00000063; // 0x060: BEQ x0, x0, 0        (halt)

        release_reset();
        #800;

        if (t1_simul_stall_branch_cnt !== 3) begin
            $display("[FAIL][T1] Expected 3 simultaneous mem_stall+redirect events, observed %0d",
                     t1_simul_stall_branch_cnt);
            errors = errors + 1;
        end else begin
            $display("[PASS][T1] Observed all 3 simultaneous mem_stall + EX branch/JALR collisions");
        end

        if (dut.u_core.u_regfile.rf[3]  !== 32'h00000123 ||
            dut.u_core.u_regfile.rf[5]  !== 32'h00000123 ||
            dut.u_core.u_regfile.rf[6]  !== 32'h00000456 ||
            dut.u_core.u_regfile.rf[8]  !== 32'h00000456 ||
            dut.u_core.u_regfile.rf[9]  !== 32'h0000004C ||
            dut.u_core.u_regfile.rf[24] !== 32'h0000012D ||
            dut.u_core.u_regfile.rf[27] !== 32'h000008AC) begin
            $display("[FAIL][T1] Register mismatch: x3=0x%h x5=0x%h x6=0x%h x8=0x%h x9=0x%h x24=0x%h x27=0x%h",
                     dut.u_core.u_regfile.rf[3], dut.u_core.u_regfile.rf[5],
                     dut.u_core.u_regfile.rf[6], dut.u_core.u_regfile.rf[8],
                     dut.u_core.u_regfile.rf[9], dut.u_core.u_regfile.rf[24],
                     dut.u_core.u_regfile.rf[27]);
            errors = errors + 1;
        end else begin
            $display("[PASS][T1] Stalled SW/LW data & branch/JALR target state intact (x3,x5,x6,x8,x9,x24,x27)");
        end

        if (dut.u_core.u_regfile.rf[20] !== 32'd0 ||
            dut.u_core.u_regfile.rf[22] !== 32'd0 ||
            dut.u_core.u_regfile.rf[23] !== 32'd0 ||
            dut.u_core.u_regfile.rf[25] !== 32'd0 ||
            dut.u_core.u_regfile.rf[26] !== 32'd0 ||
            dut.u_core.u_regfile.rf[28] !== 32'd0 ||
            dut.u_dmem_sram.u_sram.mem[3] !== 32'd0 ||
            t1_flushed_retire_cnt !== 0) begin
            $display("[FAIL][T1] Flushed side-effect leaked! x20=%0d x22=%0d x23=%0d x25=%0d x26=%0d x28=%0d mem[3]=0x%h retire_flushed=%0d",
                     dut.u_core.u_regfile.rf[20], dut.u_core.u_regfile.rf[22],
                     dut.u_core.u_regfile.rf[23], dut.u_core.u_regfile.rf[25],
                     dut.u_core.u_regfile.rf[26], dut.u_core.u_regfile.rf[28],
                     dut.u_dmem_sram.u_sram.mem[3], t1_flushed_retire_cnt);
            errors = errors + 1;
        end else begin
            $display("[PASS][T1] Zero flushed instructions retired and zero flushed reg/D-SRAM writes");
        end

        // =====================================================================
        // TORTURE TEST 2: Back-to-back LW->LW (independent, dependent, 3x LW)
        //                 with cycle-by-cycle Wishbone handshake verification
        // =====================================================================
        $display("============================================================");
        $display("TORTURE TEST 2: Back-to-Back LW->LW Wishbone & Forwarding");
        $display("============================================================");
        active_test      = 2;
        t2_ack_cnt_w1    = 0;
        t2_ack_cnt_w2    = 0;
        t2_ack_cnt_w3    = 0;
        t2_req_start_cnt = 0;
        t2_ack_total_cnt = 0;
        for (j = 0; j < 16; j = j + 1) t2_ack_addrs[j] = 32'd0;

        reset_and_clear_mem();

        // Preload D-SRAM words
        dut.u_dmem_sram.u_sram.mem[0] = 32'h11112222; // 0x00010000
        dut.u_dmem_sram.u_sram.mem[1] = 32'h33334444; // 0x00010004
        dut.u_dmem_sram.u_sram.mem[2] = 32'h00010010; // 0x00010008 (pointer to word 4)
        dut.u_dmem_sram.u_sram.mem[4] = 32'hCAFE1234; // 0x00010010
        dut.u_dmem_sram.u_sram.mem[5] = 32'h00000100; // 0x00010014
        dut.u_dmem_sram.u_sram.mem[6] = 32'h00000200; // 0x00010018
        dut.u_dmem_sram.u_sram.mem[7] = 32'h00000300; // 0x0001001C

        dut.u_imem_sram.mem[ 0] = 32'h00010537; // 0x000: LUI x10, 0x10
        dut.u_imem_sram.mem[ 1] = 32'h00052583; // 0x004: LW x11, 0(x10)  (indep LW1)
        dut.u_imem_sram.mem[ 2] = 32'h00452603; // 0x008: LW x12, 4(x10)  (indep LW2, no gap)
        dut.u_imem_sram.mem[ 3] = 32'h00C586B3; // 0x00C: ADD x13, x11, x12
        dut.u_imem_sram.mem[ 4] = 32'h00000013; // 0x010: NOP
        dut.u_imem_sram.mem[ 5] = 32'h00852703; // 0x014: LW x14, 8(x10)  (dep LW1 -> ptr 0x10010)
        dut.u_imem_sram.mem[ 6] = 32'h00072783; // 0x018: LW x15, 0(x14)  (dep LW2 -> uses x14)
        dut.u_imem_sram.mem[ 7] = 32'h00178813; // 0x01C: ADDI x16, x15, 1
        dut.u_imem_sram.mem[ 8] = 32'h00000013; // 0x020: NOP
        dut.u_imem_sram.mem[ 9] = 32'h01452883; // 0x024: LW x17, 20(x10) (3x back-to-back LW A)
        dut.u_imem_sram.mem[10] = 32'h01852903; // 0x028: LW x18, 24(x10) (3x back-to-back LW B)
        dut.u_imem_sram.mem[11] = 32'h01C52983; // 0x02C: LW x19, 28(x10) (3x back-to-back LW C)
        dut.u_imem_sram.mem[12] = 32'h01288A33; // 0x030: ADD x20, x17, x18
        dut.u_imem_sram.mem[13] = 32'h013A0AB3; // 0x034: ADD x21, x20, x19
        dut.u_imem_sram.mem[14] = 32'h00000063; // 0x038: BEQ x0, x0, 0

        release_reset();
        #800;

        if (t2_req_start_cnt !== 7 || t2_ack_total_cnt !== 7 || t2_pending_acks !== 0 ||
            t2_ack_cnt_w1 !== 2 || t2_ack_cnt_w2 !== 2 || t2_ack_cnt_w3 !== 3) begin
            $display("[FAIL][T2] Wishbone transaction count mismatch: req=%0d ack=%0d pending=%0d (w1=%0d w2=%0d w3=%0d)",
                     t2_req_start_cnt, t2_ack_total_cnt, t2_pending_acks,
                     t2_ack_cnt_w1, t2_ack_cnt_w2, t2_ack_cnt_w3);
            errors = errors + 1;
        end else begin
            $display("[PASS][T2] Wishbone 1:1 request/ack match: 7/7 LWs (w1=2, w2=2, w3=3), 0 dropped/dup");
        end

        if (t2_ack_addrs[0] !== 32'h00010000 || t2_ack_addrs[1] !== 32'h00010004 ||
            t2_ack_addrs[2] !== 32'h00010008 || t2_ack_addrs[3] !== 32'h00010010 ||
            t2_ack_addrs[4] !== 32'h00010014 || t2_ack_addrs[5] !== 32'h00010018 ||
            t2_ack_addrs[6] !== 32'h0001001C) begin
            $display("[FAIL][T2] Wishbone ack address sequence mismatch: %h %h %h %h %h %h %h",
                     t2_ack_addrs[0], t2_ack_addrs[1], t2_ack_addrs[2], t2_ack_addrs[3],
                     t2_ack_addrs[4], t2_ack_addrs[5], t2_ack_addrs[6]);
            errors = errors + 1;
        end else begin
            $display("[PASS][T2] Wishbone ack address sequence exact (0x10000..0x1001C)");
        end

        if (dut.u_core.u_regfile.rf[11] !== 32'h11112222 ||
            dut.u_core.u_regfile.rf[12] !== 32'h33334444 ||
            dut.u_core.u_regfile.rf[13] !== 32'h44446666 ||
            dut.u_core.u_regfile.rf[14] !== 32'h00010010 ||
            dut.u_core.u_regfile.rf[15] !== 32'hCAFE1234 ||
            dut.u_core.u_regfile.rf[16] !== 32'hCAFE1235 ||
            dut.u_core.u_regfile.rf[17] !== 32'h00000100 ||
            dut.u_core.u_regfile.rf[18] !== 32'h00000200 ||
            dut.u_core.u_regfile.rf[19] !== 32'h00000300 ||
            dut.u_core.u_regfile.rf[21] !== 32'h00000600) begin
            $display("[FAIL][T2] Register data mismatch: x11=0x%h x12=0x%h x13=0x%h x14=0x%h x15=0x%h x16=0x%h x21=0x%h",
                     dut.u_core.u_regfile.rf[11], dut.u_core.u_regfile.rf[12],
                     dut.u_core.u_regfile.rf[13], dut.u_core.u_regfile.rf[14],
                     dut.u_core.u_regfile.rf[15], dut.u_core.u_regfile.rf[16],
                     dut.u_core.u_regfile.rf[21]);
            errors = errors + 1;
        end else begin
            $display("[PASS][T2] Back-to-back independent, dependent, and 3x LW register values exact");
        end

        // =====================================================================
        // TORTURE TEST 3: Timer IRQ becomes pending on EXACT cycle WB-stage
        //                 completing instruction is taken BEQ / JALR / JAL
        // =====================================================================
        $display("============================================================");
        $display("TORTURE TEST 3: Exact-Cycle Timer IRQ on WB Branch/JALR/JAL");
        $display("============================================================");
        active_test     = 3;
        t3_irq_trap_cnt = 0;
        for (j = 0; j < 8; j = j + 1) begin
            t3_trap_wb_pc[j]       = 32'd0;
            t3_trap_wb_inst[j]     = 32'd0;
            t3_trap_mepc[j]        = 32'd0;
            t3_trap_cause[j]       = 31'd0;
            t3_irq_rose_on_trap[j] = 1'b0;
        end

        reset_and_clear_mem();

        dut.u_imem_sram.mem[ 0] = 32'h10000093; // 0x000: ADDI x1, x0, 0x100
        dut.u_imem_sram.mem[ 1] = 32'h30509073; // 0x004: CSRRW x0, mtvec, x1
        dut.u_imem_sram.mem[ 2] = 32'hF0000A37; // 0x008: LUI x20, 0xF0000 (CLINT base)
        dut.u_imem_sram.mem[ 3] = 32'h000A2623; // 0x00C: SW x0, 12(x20) (mtimecmp[63:32]=0)
        dut.u_imem_sram.mem[ 4] = 32'h08000113; // 0x010: ADDI x2, x0, 0x80
        dut.u_imem_sram.mem[ 5] = 32'h30412073; // 0x014: CSRRS x0, mie, x2 (MTIE=1)
        dut.u_imem_sram.mem[ 6] = 32'h30046073; // 0x018: CSRRSI x0, mstatus, 8 (MIE=1)

        // Sub-test 3A: Taken BEQ at 0x034 -> target 0x040
        dut.u_imem_sram.mem[ 7] = 32'h000A2283; // 0x01C: LW x5, 0(x20)
        dut.u_imem_sram.mem[ 8] = 32'h00A28313; // 0x020: ADDI x6, x5, 10
        dut.u_imem_sram.mem[ 9] = 32'h006A2423; // 0x024: SW x6, 8(x20)
        dut.u_imem_sram.mem[10] = 32'h00000013; // 0x028: NOP
        dut.u_imem_sram.mem[11] = 32'h00000013; // 0x02C: NOP
        dut.u_imem_sram.mem[12] = 32'h00100193; // 0x030: ADDI x3, x0, 1
        dut.u_imem_sram.mem[13] = 32'h00318663; // 0x034: BEQ x3, x3, +12 (-> 0x040)
        dut.u_imem_sram.mem[14] = 32'h3E700E13; // 0x038: ADDI x28, x0, 999 (flushed)
        dut.u_imem_sram.mem[15] = 32'h37800E13; // 0x03C: ADDI x28, x0, 888 (flushed)
        dut.u_imem_sram.mem[16] = 32'h06F00D93; // 0x040: ADDI x27, x0, 111 (resumed!)

        // Sub-test 3B: JALR at 0x05C -> target 0x068, link x8 = 0x060
        dut.u_imem_sram.mem[17] = 32'h000A2283; // 0x044: LW x5, 0(x20)
        dut.u_imem_sram.mem[18] = 32'h00A28313; // 0x048: ADDI x6, x5, 10
        dut.u_imem_sram.mem[19] = 32'h006A2423; // 0x04C: SW x6, 8(x20)
        dut.u_imem_sram.mem[20] = 32'h00000013; // 0x050: NOP
        dut.u_imem_sram.mem[21] = 32'h00000013; // 0x054: NOP
        dut.u_imem_sram.mem[22] = 32'h06800393; // 0x058: ADDI x7, x0, 0x68
        dut.u_imem_sram.mem[23] = 32'h00038467; // 0x05C: JALR x8, 0(x7) (-> 0x068, x8=0x060)
        dut.u_imem_sram.mem[24] = 32'h30900E13; // 0x060: ADDI x28, x0, 777 (flushed)
        dut.u_imem_sram.mem[25] = 32'h29A00E13; // 0x064: ADDI x28, x0, 666 (flushed)
        dut.u_imem_sram.mem[26] = 32'h0DE00D13; // 0x068: ADDI x26, x0, 222 (resumed!)

        // Sub-test 3C: JAL at 0x084 -> target 0x090, link x9 = 0x088
        dut.u_imem_sram.mem[27] = 32'h000A2283; // 0x06C: LW x5, 0(x20)
        dut.u_imem_sram.mem[28] = 32'h00A28313; // 0x070: ADDI x6, x5, 10
        dut.u_imem_sram.mem[29] = 32'h006A2423; // 0x074: SW x6, 8(x20)
        dut.u_imem_sram.mem[30] = 32'h00000013; // 0x078: NOP
        dut.u_imem_sram.mem[31] = 32'h00000013; // 0x07C: NOP
        dut.u_imem_sram.mem[32] = 32'h00000013; // 0x080: NOP
        dut.u_imem_sram.mem[33] = 32'h00C004EF; // 0x084: JAL x9, +12 (-> 0x090, x9=0x088)
        dut.u_imem_sram.mem[34] = 32'h22B00E13; // 0x088: ADDI x28, x0, 555 (flushed)
        dut.u_imem_sram.mem[35] = 32'h1BC00E13; // 0x08C: ADDI x28, x0, 444 (flushed)
        dut.u_imem_sram.mem[36] = 32'h14D00C93; // 0x090: ADDI x25, x0, 333 (resumed!)
        dut.u_imem_sram.mem[37] = 32'h00000063; // 0x094: BEQ x0, x0, 0 (halt)

        // ISR at 0x100 (Word 64): clears timer IRQ and executes MRET without editing mepc
        dut.u_imem_sram.mem[64] = 32'h34102EF3; // 0x100: CSRRS x29, mepc, x0
        dut.u_imem_sram.mem[65] = 32'h34202F73; // 0x104: CSRRS x30, mcause, x0
        dut.u_imem_sram.mem[66] = 32'hFFF00F93; // 0x108: ADDI x31, x0, -1
        dut.u_imem_sram.mem[67] = 32'h01FA2423; // 0x10C: SW x31, 8(x20)
        dut.u_imem_sram.mem[68] = 32'h30200073; // 0x110: MRET

        release_reset();
        #2000;

        if (t3_irq_trap_cnt !== 3) begin
            $display("[FAIL][T3] Expected 3 timer IRQ traps, observed %0d", t3_irq_trap_cnt);
            errors = errors + 1;
        end else begin
            // Check 3A: BEQ @ 0x34 -> mepc == 0x40
            if (t3_trap_wb_pc[0] !== 32'h00000034 || !t3_irq_rose_on_trap[0] ||
                t3_trap_mepc[0] !== 32'h00000040 || t3_trap_cause[0] !== `TRAP_TIMER_IRQ) begin
                $display("[FAIL][T3A] Taken BEQ IRQ mismatch: wb_pc=0x%h rose=%0b mepc=0x%h (exp 0x40) cause=%0d",
                         t3_trap_wb_pc[0], t3_irq_rose_on_trap[0], t3_trap_mepc[0], t3_trap_cause[0]);
                errors = errors + 1;
            end else begin
                $display("[PASS][T3A] Taken BEQ@0x34 + exact-cycle timer IRQ captured resolved mepc=0x00000040");
            end

            // Check 3B: JALR @ 0x5C -> mepc == 0x68
            if (t3_trap_wb_pc[1] !== 32'h0000005C || !t3_irq_rose_on_trap[1] ||
                t3_trap_mepc[1] !== 32'h00000068 || t3_trap_cause[1] !== `TRAP_TIMER_IRQ) begin
                $display("[FAIL][T3B] JALR IRQ mismatch: wb_pc=0x%h rose=%0b mepc=0x%h (exp 0x68) cause=%0d",
                         t3_trap_wb_pc[1], t3_irq_rose_on_trap[1], t3_trap_mepc[1], t3_trap_cause[1]);
                errors = errors + 1;
            end else begin
                $display("[PASS][T3B] JALR@0x5C + exact-cycle timer IRQ captured resolved mepc=0x00000068");
            end

            // Check 3C: JAL @ 0x84 -> mepc == 0x90
            if (t3_trap_wb_pc[2] !== 32'h00000084 || !t3_irq_rose_on_trap[2] ||
                t3_trap_mepc[2] !== 32'h00000090 || t3_trap_cause[2] !== `TRAP_TIMER_IRQ) begin
                $display("[FAIL][T3C] JAL IRQ mismatch: wb_pc=0x%h rose=%0b mepc=0x%h (exp 0x90) cause=%0d",
                         t3_trap_wb_pc[2], t3_irq_rose_on_trap[2], t3_trap_mepc[2], t3_trap_cause[2]);
                errors = errors + 1;
            end else begin
                $display("[PASS][T3C] JAL@0x84 + exact-cycle timer IRQ captured resolved mepc=0x00000090");
            end
        end

        if (dut.u_core.u_regfile.rf[8]  !== 32'h00000060 ||
            dut.u_core.u_regfile.rf[9]  !== 32'h00000088 ||
            dut.u_core.u_regfile.rf[27] !== 32'd111 ||
            dut.u_core.u_regfile.rf[26] !== 32'd222 ||
            dut.u_core.u_regfile.rf[25] !== 32'd333 ||
            dut.u_core.u_regfile.rf[28] !== 32'd0 ||
            t3_flushed_retire_cnt !== 0) begin
            $display("[FAIL][T3] Resume/link/flush mismatch: x8=0x%h x9=0x%h x27=%0d x26=%0d x25=%0d x28=%0d flushed=%0d",
                     dut.u_core.u_regfile.rf[8], dut.u_core.u_regfile.rf[9],
                     dut.u_core.u_regfile.rf[27], dut.u_core.u_regfile.rf[26],
                     dut.u_core.u_regfile.rf[25], dut.u_core.u_regfile.rf[28],
                     t3_flushed_retire_cnt);
            errors = errors + 1;
        end else begin
            $display("[PASS][T3] MRET resumed all 3 resolved targets (x27=111, x26=222, x25=333), links intact, 0 flushed");
        end

        // =====================================================================
        // TORTURE TEST 4: FWD_EX when mem_wb_src == WB_SRC_CSR
        //                 (CSRRWI->ADDI, CSRRS->ADDI, CSRRS->JALR)
        // =====================================================================
        $display("============================================================");
        $display("TORTURE TEST 4: CSR Read -> Immediate ADDI/JALR (FWD_EX)");
        $display("============================================================");
        active_test = 4;
        reset_and_clear_mem();

        dut.u_imem_sram.mem[ 0] = 32'h10000093; // 0x000: ADDI x1, x0, 0x100
        dut.u_imem_sram.mem[ 1] = 32'h30509073; // 0x004: CSRRW x0, mtvec, x1
        dut.u_imem_sram.mem[ 2] = 32'h34295073; // 0x008: CSRRWI x0, mcause, 0x12
        dut.u_imem_sram.mem[ 3] = 32'h00000013; // 0x00C: NOP
        dut.u_imem_sram.mem[ 4] = 32'h00000013; // 0x010: NOP
        dut.u_imem_sram.mem[ 5] = 32'h342AD3F3; // 0x014: CSRRWI x7, mcause, 0x15 (x7=0x12)
        dut.u_imem_sram.mem[ 6] = 32'h00A38413; // 0x018: ADDI x8, x7, 10  (FWD_EX -> 0x1C / 28)
        dut.u_imem_sram.mem[ 7] = 32'h00000013; // 0x01C: NOP
        dut.u_imem_sram.mem[ 8] = 32'h30502173; // 0x020: CSRRS x2, mtvec, x0 (x2=0x100)
        dut.u_imem_sram.mem[ 9] = 32'h00510193; // 0x024: ADDI x3, x2, 5   (FWD_EX -> 0x105)
        dut.u_imem_sram.mem[10] = 32'h00000013; // 0x028: NOP
        dut.u_imem_sram.mem[11] = 32'h30502273; // 0x02C: CSRRS x4, mtvec, x0 (x4=0x100)
        dut.u_imem_sram.mem[12] = 32'h000202E7; // 0x030: JALR x5, 0(x4)  (FWD_EX -> 0x100, x5=0x34)
        dut.u_imem_sram.mem[13] = 32'h3E700E13; // 0x034: ADDI x28, x0, 999 (flushed)
        dut.u_imem_sram.mem[14] = 32'h37800E13; // 0x038: ADDI x28, x0, 888 (flushed)
        dut.u_imem_sram.mem[64] = 32'h02A00313; // 0x100: ADDI x6, x0, 42
        dut.u_imem_sram.mem[65] = 32'h00000063; // 0x104: BEQ x0, x0, 0 (halt)

        release_reset();
        #500;

        if (!t4_saw_x8 || t4_first_x8 !== 32'h0000001C) begin
            $display("[FAIL][T4A] CSRRWI->ADDI FWD_EX mismatch: x8=0x%08h (expected 0x0000001C)",
                     t4_first_x8);
            errors = errors + 1;
        end else begin
            $display("[PASS][T4A] CSRRWI->ADDI FWD_EX exact: x8 = 0x0000001C (28)");
        end

        if (!t4_saw_x3 || t4_first_x3 !== 32'h00000105) begin
            $display("[FAIL][T4B] CSRRS->ADDI FWD_EX mismatch: x3=0x%08h (expected 0x00000105)",
                     t4_first_x3);
            errors = errors + 1;
        end else begin
            $display("[PASS][T4B] CSRRS->ADDI FWD_EX exact: x3 = 0x00000105 (261)");
        end

        if (dut.u_core.u_regfile.rf[5] !== 32'h00000034 ||
            dut.u_core.u_regfile.rf[6] !== 32'd42 ||
            dut.u_core.u_regfile.rf[28] !== 32'd0 ||
            t4_flushed_retire_cnt !== 0) begin
            $display("[FAIL][T4C] CSRRS->JALR FWD_EX mismatch: x5=0x%08h (exp 0x34) x6=%0d (exp 42) x28=%0d flushed=%0d",
                     dut.u_core.u_regfile.rf[5], dut.u_core.u_regfile.rf[6],
                     dut.u_core.u_regfile.rf[28], t4_flushed_retire_cnt);
            errors = errors + 1;
        end else begin
            $display("[PASS][T4C] CSRRS->JALR FWD_EX redirected to 0x100 (x6=42, x5=0x34, 0 flushed)");
        end

        // =====================================================================
        // TORTURE TEST 5: Unmapped Wishbone Bus Error -> Load/Store Access Fault
        // =====================================================================
        $display("============================================================");
        $display("TORTURE TEST 5: Unmapped Wishbone Bus Error & MRET Recovery");
        $display("============================================================");
        active_test = 5;
        reset_and_clear_mem();

        dut.u_imem_sram.mem[ 0] = 32'h10000093; // 0x000: ADDI x1, x0, 0x100
        dut.u_imem_sram.mem[ 1] = 32'h30509073; // 0x004: CSRRW x0, mtvec, x1
        dut.u_imem_sram.mem[ 2] = 32'h20000537; // 0x008: LUI x10, 0x20000 (unmapped base)
        dut.u_imem_sram.mem[ 3] = 32'h55500593; // 0x00C: ADDI x11, x0, 0x555 (sentinel)
        dut.u_imem_sram.mem[ 4] = 32'h00052583; // 0x010: LW x11, 0(x10) (unmapped load -> cause 5)
        dut.u_imem_sram.mem[ 5] = 32'h06F00613; // 0x014: ADDI x12, x0, 111 (post-MRET 1)
        dut.u_imem_sram.mem[ 6] = 32'h000106B7; // 0x018: LUI x13, 0x00010
        dut.u_imem_sram.mem[ 7] = 32'h40068693; // 0x01C: ADDI x13, x13, 0x400 (0x00010400 out-of-range D-SRAM)
        dut.u_imem_sram.mem[ 8] = 32'h0006A703; // 0x020: LW x14, 0(x13) (out-of-range D-SRAM load -> cause 5)
        dut.u_imem_sram.mem[ 9] = 32'h0DE00793; // 0x024: ADDI x15, x0, 222 (post-MRET 2)
        dut.u_imem_sram.mem[10] = 32'h07700813; // 0x028: ADDI x16, x0, 0x77
        dut.u_imem_sram.mem[11] = 32'h01052223; // 0x02C: SW x16, 4(x10) (unmapped store -> cause 7)
        dut.u_imem_sram.mem[12] = 32'h14D00893; // 0x030: ADDI x17, x0, 333 (post-MRET 3)
        dut.u_imem_sram.mem[13] = 32'h00152903; // 0x034: LW x18, 1(x10) (unmapped + misaligned -> cause 4 priority)
        dut.u_imem_sram.mem[14] = 32'h1BC00993; // 0x038: ADDI x19, x0, 444 (post-MRET 4)
        dut.u_imem_sram.mem[15] = 32'h00000063; // 0x03C: BEQ x0, x0, 0 (halt)

        // ISR at 0x100 (word 64): advance mepc += 4 and MRET
        dut.u_imem_sram.mem[64] = 32'h34102EF3; // 0x100: CSRRS x29, mepc, x0
        dut.u_imem_sram.mem[65] = 32'h004E8E93; // 0x104: ADDI x29, x29, 4
        dut.u_imem_sram.mem[66] = 32'h341E9073; // 0x108: CSRRW x0, mepc, x29
        dut.u_imem_sram.mem[67] = 32'h30200073; // 0x10C: MRET

        release_reset();
        #1500;

        if (t5_trap_cnt !== 4 ||
            t5_trap_is_irq[0] !== 1'b0 || t5_trap_cause[0] !== `TRAP_LOAD_ACCESS_FAULT  || t5_trap_pc[0] !== 32'h00000010 ||
            t5_trap_is_irq[1] !== 1'b0 || t5_trap_cause[1] !== `TRAP_LOAD_ACCESS_FAULT  || t5_trap_pc[1] !== 32'h00000020 ||
            t5_trap_is_irq[2] !== 1'b0 || t5_trap_cause[2] !== `TRAP_STORE_ACCESS_FAULT || t5_trap_pc[2] !== 32'h0000002C ||
            t5_trap_is_irq[3] !== 1'b0 || t5_trap_cause[3] !== `TRAP_LOAD_ADDR_MISALIGNED || t5_trap_pc[3] !== 32'h00000034) begin
            $display("[FAIL][T5] Trap sequence mismatch: cnt=%0d t0=(%0b,%0d,0x%h) t1=(%0b,%0d,0x%h) t2=(%0b,%0d,0x%h) t3=(%0b,%0d,0x%h)",
                     t5_trap_cnt,
                     t5_trap_is_irq[0], t5_trap_cause[0], t5_trap_pc[0],
                     t5_trap_is_irq[1], t5_trap_cause[1], t5_trap_pc[1],
                     t5_trap_is_irq[2], t5_trap_cause[2], t5_trap_pc[2],
                     t5_trap_is_irq[3], t5_trap_cause[3], t5_trap_pc[3]);
            errors = errors + 1;
        end else begin
            $display("[PASS][T5A] Unmapped/OOB Wishbone traps exact (cause 5@0x10, 5@0x20, 7@0x2C, misaligned-priority 4@0x34)");
        end

        if (dut.u_core.u_regfile.rf[11] !== 32'h00000555 ||
            dut.u_core.u_regfile.rf[14] !== 32'd0 ||
            dut.u_core.u_regfile.rf[18] !== 32'd0 ||
            dut.u_core.u_regfile.rf[12] !== 32'd111 ||
            dut.u_core.u_regfile.rf[15] !== 32'd222 ||
            dut.u_core.u_regfile.rf[17] !== 32'd333 ||
            dut.u_core.u_regfile.rf[19] !== 32'd444 ||
            t5_err_slave_sel_err !== 0 ||
            t5_trap_retire_err !== 0 ||
            dut.u_core.mem_stall !== 1'b0) begin
            $display("[FAIL][T5B] Recovery/suppression mismatch: x11=0x%h x12=%0d x14=%0d x15=%0d x17=%0d x18=%0d x19=%0d slave_err=%0d ret_err=%0d mem_stall=%b",
                     dut.u_core.u_regfile.rf[11], dut.u_core.u_regfile.rf[12],
                     dut.u_core.u_regfile.rf[14], dut.u_core.u_regfile.rf[15],
                     dut.u_core.u_regfile.rf[17], dut.u_core.u_regfile.rf[18],
                     dut.u_core.u_regfile.rf[19], t5_err_slave_sel_err,
                     t5_trap_retire_err, dut.u_core.mem_stall);
            errors = errors + 1;
        end else begin
            $display("[PASS][T5B] MRET recovered all 4 faults (x12=111,x15=222,x17=333,x19=444), no mem_stall deadlock, 0 slave selects");
        end

        // =====================================================================
        // TORTURE TEST 6: FWD_MEM and regfile same-cycle WB bypass on
        //                 WB_SRC_CSR and WB_SRC_PC4
        // =====================================================================
        $display("============================================================");
        $display("TORTURE TEST 6: FWD_MEM & Regfile WB Bypass (CSR / PC+4)");
        $display("============================================================");
        active_test = 6;
        reset_and_clear_mem();

        dut.u_imem_sram.mem[ 0] = 32'h10000093; // 0x000: ADDI x1, x0, 0x100
        dut.u_imem_sram.mem[ 1] = 32'h30509073; // 0x004: CSRRW x0, mtvec, x1
        dut.u_imem_sram.mem[ 2] = 32'h3429D073; // 0x008: CSRRWI x0, mcause, 0x13
        dut.u_imem_sram.mem[ 3] = 32'h00000013; // 0x00C: NOP
        dut.u_imem_sram.mem[ 4] = 32'h00000013; // 0x010: NOP
        dut.u_imem_sram.mem[ 5] = 32'h30502173; // 0x014: CSRRS x2, mtvec, x0 (0x100)
        dut.u_imem_sram.mem[ 6] = 32'h00000013; // 0x018: NOP
        dut.u_imem_sram.mem[ 7] = 32'h00710193; // 0x01C: ADDI x3, x2, 7 (FWD_MEM -> 0x107)
        dut.u_imem_sram.mem[ 8] = 32'h342BD273; // 0x020: CSRRWI x4, mcause, 0x17 (old=0x13)
        dut.u_imem_sram.mem[ 9] = 32'h00000013; // 0x024: NOP
        dut.u_imem_sram.mem[10] = 32'h00000013; // 0x028: NOP
        dut.u_imem_sram.mem[11] = 32'h00920293; // 0x02C: ADDI x5, x4, 9 (regfile WB bypass -> 0x1C)
        dut.u_imem_sram.mem[12] = 32'h00C0036F; // 0x030: JAL x6, +12 (-> 0x03C, x6=0x034)
        dut.u_imem_sram.mem[13] = 32'h3E700E13; // 0x034: ADDI x28, x0, 999 (flushed)
        dut.u_imem_sram.mem[14] = 32'h37800E13; // 0x038: ADDI x28, x0, 888 (flushed)
        dut.u_imem_sram.mem[15] = 32'h01030393; // 0x03C: ADDI x7, x6, 16 (regfile WB bypass on JAL WB_SRC_PC4 -> 0x044)
        dut.u_imem_sram.mem[16] = 32'h05000413; // 0x040: ADDI x8, x0, 0x050
        dut.u_imem_sram.mem[17] = 32'h000404E7; // 0x044: JALR x9, 0(x8) (-> 0x050, x9=0x048)
        dut.u_imem_sram.mem[18] = 32'h30900E13; // 0x048: ADDI x28, x0, 777 (flushed)
        dut.u_imem_sram.mem[19] = 32'h29A00E13; // 0x04C: ADDI x28, x0, 666 (flushed)
        dut.u_imem_sram.mem[20] = 32'h00848513; // 0x050: ADDI x10, x9, 8 (regfile WB bypass on JALR WB_SRC_PC4 -> 0x050)
        dut.u_imem_sram.mem[21] = 32'h00000063; // 0x054: BEQ x0, x0, 0 (halt)

        release_reset();
        #800;

        if (dut.u_core.u_regfile.rf[3]  !== 32'h00000107 ||
            dut.u_core.u_regfile.rf[5]  !== 32'h0000001C ||
            dut.u_core.u_regfile.rf[6]  !== 32'h00000034 ||
            dut.u_core.u_regfile.rf[7]  !== 32'h00000044 ||
            dut.u_core.u_regfile.rf[9]  !== 32'h00000048 ||
            dut.u_core.u_regfile.rf[10] !== 32'h00000050 ||
            dut.u_core.u_regfile.rf[28] !== 32'd0 ||
            t6_flushed_retire_cnt !== 0) begin
            $display("[FAIL][T6] FWD_MEM / WB bypass mismatch: x3=0x%h x5=0x%h x6=0x%h x7=0x%h x9=0x%h x10=0x%h x28=%0d flushed=%0d",
                     dut.u_core.u_regfile.rf[3], dut.u_core.u_regfile.rf[5],
                     dut.u_core.u_regfile.rf[6], dut.u_core.u_regfile.rf[7],
                     dut.u_core.u_regfile.rf[9], dut.u_core.u_regfile.rf[10],
                     dut.u_core.u_regfile.rf[28], t6_flushed_retire_cnt);
            errors = errors + 1;
        end else begin
            $display("[PASS][T6] FWD_MEM (CSRRS->NOP->ADDI) and regfile WB bypass (CSRRWI/JAL/JALR) exact (x3=0x107, x5=0x1C, x7=0x44, x10=0x50)");
        end

        // =====================================================================
        // TORTURE TEST 7: Boundary-Adjacent & Straddling Accesses
        //                 (D-SRAM 0x0001_03FC..0x0001_0400, CLINT 0xF000_000C..0xF000_0010)
        // =====================================================================
        $display("============================================================");
        $display("TORTURE TEST 7: Boundary-Adjacent & Straddling Accesses");
        $display("============================================================");
        active_test = 7;
        reset_and_clear_mem();

        dut.u_dmem_sram.u_sram.mem[0]   = 32'hCAFEBABE; // Alias sentinel for 0x0001_0400
        dut.u_dmem_sram.u_sram.mem[255] = 32'hA5B6C7D8; // Last valid D-SRAM word (0x0001_03FC..0x0001_03FF)

        dut.u_imem_sram.mem[ 0] = 32'h10000093; // 0x000: ADDI x1, x0, 0x100
        dut.u_imem_sram.mem[ 1] = 32'h30509073; // 0x004: CSRRW x0, mtvec, x1
        dut.u_imem_sram.mem[ 2] = 32'h00010537; // 0x008: LUI x10, 0x00010 (D-SRAM base 0x0001_0000)
        dut.u_imem_sram.mem[ 3] = 32'hF0000A37; // 0x00C: LUI x20, 0xF0000 (CLINT base 0xF000_0000)
        // Valid boundary edges (no trap)
        dut.u_imem_sram.mem[ 4] = 32'h3FC52583; // 0x010: LW x11, 0x3FC(x10) (0x0001_03FC)
        dut.u_imem_sram.mem[ 5] = 32'h3FE51603; // 0x014: LH x12, 0x3FE(x10) (0x0001_03FE)
        dut.u_imem_sram.mem[ 6] = 32'h3FF50683; // 0x018: LB x13, 0x3FF(x10) (0x0001_03FF)
        dut.u_imem_sram.mem[ 7] = 32'h12345137; // 0x01C: LUI x2, 0x12345
        dut.u_imem_sram.mem[ 8] = 32'h67810113; // 0x020: ADDI x2, x2, 0x678 (0x12345678)
        dut.u_imem_sram.mem[ 9] = 32'h002A2623; // 0x024: SW x2, 0x00C(x20) (0xF000_000C)
        dut.u_imem_sram.mem[10] = 32'h00CA2703; // 0x028: LW x14, 0x00C(x20) (0xF000_000C)
        // Straddling misaligned edges (mcause=4)
        dut.u_imem_sram.mem[11] = 32'h3FE52783; // 0x02C: LW x15, 0x3FE(x10) (0x0001_03FE)
        dut.u_imem_sram.mem[12] = 32'h3FF51803; // 0x030: LH x16, 0x3FF(x10) (0x0001_03FF)
        dut.u_imem_sram.mem[13] = 32'h00EA2883; // 0x034: LW x17, 0x00E(x20) (0xF000_000E)
        // 1-byte / 1-word past boundary OOB edges (mcause=5 / mcause=7)
        dut.u_imem_sram.mem[14] = 32'h40050903; // 0x038: LB x18, 0x400(x10) (0x0001_0400 -> 5)
        dut.u_imem_sram.mem[15] = 32'h40052983; // 0x03C: LW x19, 0x400(x10) (0x0001_0400 -> 5)
        dut.u_imem_sram.mem[16] = 32'h05500A93; // 0x040: ADDI x21, x0, 0x55
        dut.u_imem_sram.mem[17] = 32'h41550023; // 0x044: SB x21, 0x400(x10) (0x0001_0400 -> 7)
        dut.u_imem_sram.mem[18] = 32'h010A2B03; // 0x048: LW x22, 0x010(x20) (0xF000_0010 -> 5)
        dut.u_imem_sram.mem[19] = 32'h22B00B93; // 0x04C: ADDI x23, x0, 555
        dut.u_imem_sram.mem[20] = 32'h00000063; // 0x050: BEQ x0, x0, 0 (halt)

        // ISR at 0x100 (word 64): mepc += 4, MRET
        dut.u_imem_sram.mem[64] = 32'h34102EF3; // 0x100: CSRRS x29, mepc, x0
        dut.u_imem_sram.mem[65] = 32'h004E8E93; // 0x104: ADDI x29, x29, 4
        dut.u_imem_sram.mem[66] = 32'h341E9073; // 0x108: CSRRW x0, mepc, x29
        dut.u_imem_sram.mem[67] = 32'h30200073; // 0x10C: MRET

        release_reset();
        #2200;

        if (dut.u_core.u_regfile.rf[11] !== 32'hA5B6C7D8 ||
            dut.u_core.u_regfile.rf[12] !== 32'hFFFFA5B6 ||
            dut.u_core.u_regfile.rf[13] !== 32'hFFFFFFA5 ||
            dut.u_core.u_regfile.rf[14] !== 32'h12345678) begin
            $display("[FAIL][T7A] Valid boundary reads mismatch: x11=0x%h x12=0x%h x13=0x%h x14=0x%h",
                     dut.u_core.u_regfile.rf[11], dut.u_core.u_regfile.rf[12],
                     dut.u_core.u_regfile.rf[13], dut.u_core.u_regfile.rf[14]);
            errors = errors + 1;
        end else begin
            $display("[PASS][T7A] Valid boundary reads/writes exact (0x103FC/3FE/3FF, CLINT 0xF000000C)");
        end

        if (t7_trap_cnt !== 7 ||
            t7_trap_is_irq[0] !== 1'b0 || t7_trap_cause[0] !== `TRAP_LOAD_ADDR_MISALIGNED || t7_trap_pc[0] !== 32'h0000002C ||
            t7_trap_is_irq[1] !== 1'b0 || t7_trap_cause[1] !== `TRAP_LOAD_ADDR_MISALIGNED || t7_trap_pc[1] !== 32'h00000030 ||
            t7_trap_is_irq[2] !== 1'b0 || t7_trap_cause[2] !== `TRAP_LOAD_ADDR_MISALIGNED || t7_trap_pc[2] !== 32'h00000034 ||
            t7_trap_is_irq[3] !== 1'b0 || t7_trap_cause[3] !== `TRAP_LOAD_ACCESS_FAULT    || t7_trap_pc[3] !== 32'h00000038 ||
            t7_trap_is_irq[4] !== 1'b0 || t7_trap_cause[4] !== `TRAP_LOAD_ACCESS_FAULT    || t7_trap_pc[4] !== 32'h0000003C ||
            t7_trap_is_irq[5] !== 1'b0 || t7_trap_cause[5] !== `TRAP_STORE_ACCESS_FAULT   || t7_trap_pc[5] !== 32'h00000044 ||
            t7_trap_is_irq[6] !== 1'b0 || t7_trap_cause[6] !== `TRAP_LOAD_ACCESS_FAULT    || t7_trap_pc[6] !== 32'h00000048) begin
            $display("[FAIL][T7B] Straddling/OOB trap sequence mismatch: cnt=%0d causes=(%0d,%0d,%0d,%0d,%0d,%0d,%0d)",
                     t7_trap_cnt,
                     t7_trap_cause[0], t7_trap_cause[1], t7_trap_cause[2], t7_trap_cause[3],
                     t7_trap_cause[4], t7_trap_cause[5], t7_trap_cause[6]);
            errors = errors + 1;
        end else begin
            $display("[PASS][T7B] Straddling (cause 4x3) and OOB boundary (5,5,7,5) traps exact");
        end

        if (dut.u_dmem_sram.u_sram.mem[0] !== 32'hCAFEBABE ||
            dut.u_core.u_regfile.rf[15] !== 32'd0 ||
            dut.u_core.u_regfile.rf[16] !== 32'd0 ||
            dut.u_core.u_regfile.rf[17] !== 32'd0 ||
            dut.u_core.u_regfile.rf[18] !== 32'd0 ||
            dut.u_core.u_regfile.rf[19] !== 32'd0 ||
            dut.u_core.u_regfile.rf[22] !== 32'd0 ||
            dut.u_core.u_regfile.rf[23] !== 32'd555 ||
            t7_err_slave_sel_err !== 0 ||
            t7_trap_retire_err !== 0) begin
            $display("[FAIL][T7C] Boundary recovery/corruption mismatch: mem0=0x%h x23=%0d slave_err=%0d ret_err=%0d",
                     dut.u_dmem_sram.u_sram.mem[0], dut.u_core.u_regfile.rf[23],
                     t7_err_slave_sel_err, t7_trap_retire_err);
            errors = errors + 1;
        end else begin
            $display("[PASS][T7C] MRET recovered (x23=555), mem[0]=0xCAFEBABE intact, 0 slave corruption, 0 trapping retires");
        end

        $display("============================================================");
        if (errors == 0) begin
            $display("[HAZARD TORTURE VERIFICATION PASSED] All 7 torture tests clean. 0 errors.");
        end else begin
            $display("[HAZARD TORTURE VERIFICATION FAILED] Total errors: %0d", errors);
            $fatal(1);
        end
        $display("============================================================");

        $finish;
    end

endmodule
