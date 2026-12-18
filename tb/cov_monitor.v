`timescale 1ns / 1ps
`include "rv32i_defs.vh"

module cov_monitor (
    input  wire        clk,
    input  wire        rst_n,

    // Pipeline control & stall/flush probes
    input  wire        stall_id_ex_i,
    input  wire        stall_ex_mem_i,
    input  wire        flush_id_ex_i,
    input  wire        flush_ex_mem_i,
    input  wire        flush_mem_wb_i,
    input  wire        mem_stall_i,
    input  wire        trap_flush_all_i,
    input  wire        load_use_hazard_i,

    // ID stage trap probe
    input  wire        id_trap_valid_i,

    // EX stage probes
    input  wire        ex_valid_i,
    input  wire [31:0] ex_inst_i,
    input  wire [1:0]  ex_alu_src_a_i,
    input  wire        ex_branch_i,
    input  wire        ex_jal_i,
    input  wire        ex_jalr_i,
    input  wire        ex_csr_en_i,
    input  wire        ex_csr_is_imm_i,
    input  wire [2:0]  ex_funct3_i,
    input  wire [1:0]  forward_a_i,
    input  wire [1:0]  forward_b_i,
    input  wire        ex_branch_taken_i,
    input  wire        safe_branch_taken_i,
    input  wire        safe_jal_i,
    input  wire        safe_jalr_i,
    input  wire        ex_trap_valid_i,
    input  wire        ex_inst_misaligned_i,

    // MEM stage trap probes
    input  wire        mem_trap_valid_i,
    input  wire        mem_load_misaligned_i,
    input  wire        mem_store_misaligned_i,
    input  wire        mem_load_access_fault_i,
    input  wire        mem_store_access_fault_i,

    // WB / Commit / Retire probes
    input  wire        wb_valid_i,
    input  wire        wb_trap_valid_i,
    input  wire        timer_irq_pending_i,
    input  wire        commit_trap_valid_i,
    input  wire        commit_trap_is_irq_i,
    input  wire [30:0] commit_trap_cause_i,
    input  wire        retire_valid_i,
    input  wire [31:0] retire_inst_i
);

    // -------------------------------------------------------------------------
    // Encoding Constants
    // -------------------------------------------------------------------------
    localparam [2:0] ITYPE_NONE   = 3'd0;
    localparam [2:0] ITYPE_ALU    = 3'd1;
    localparam [2:0] ITYPE_LOAD   = 3'd2;
    localparam [2:0] ITYPE_JAL    = 3'd3;
    localparam [2:0] ITYPE_CSR    = 3'd4;
    localparam [2:0] ITYPE_STORE  = 3'd5;
    localparam [2:0] ITYPE_OTHER  = 3'd6; // branch / mret / fence / wfi

    localparam [1:0] STAGE_ID  = 2'd0;
    localparam [1:0] STAGE_EX  = 2'd1;
    localparam [1:0] STAGE_MEM = 2'd2;
    localparam [1:0] STAGE_WB  = 2'd3;

    // -------------------------------------------------------------------------
    // Coverage Counters
    // -------------------------------------------------------------------------
    // (a) forward_a x forward_b (3x3: 0=NONE, 1=MEM, 2=EX) + L1
    integer fwd_cross [0:2][0:2];
    integer l1_simul_ex_mem_fwd;

    // (b) Branch taken(1)/not-taken(0) x preceding instruction type (0..6)
    integer br_cov [0:1][0:6];

    // (c) Load-use stall x load width (0=LB, 1=LBU, 2=LH, 3=LHU, 4=LW, 5=OTHER)
    integer lu_stall_cnt [0:5];
    integer lu_stall_total;

    // (d) Trap cause (0..7) x detection stage (0=ID, 1=EX, 2=MEM, 3=WB) + L3
    // Cause indices: 0->0, 1->2, 2->4, 3->5, 4->6, 5->7, 6->11, 7->0x80000007
    integer trap_cov [0:7][0:3];
    integer l3_exc_beats_irq_cnt;

    // (e) L4 Branch CPI stats
    integer total_cycles;
    integer retired_insts;
    integer branch_flushes;   // Taken conditional branch redirects
    integer jump_flushes;     // JAL / JALR redirects
    integer total_redirects;  // branch_flushes + jump_flushes

    // -------------------------------------------------------------------------
    // Helper Decode & Tracking State
    // -------------------------------------------------------------------------
    wire [6:0] ex_opcode = ex_inst_i[6:0];
    wire       ex_rs1_used = (ex_alu_src_a_i == 2'b00) || ex_branch_i || ex_jalr_i ||
                             (ex_csr_en_i && !ex_csr_is_imm_i);
    wire       ex_rs2_used = (ex_opcode == `OPCODE_OP) ||
                             (ex_opcode == `OPCODE_BRANCH) ||
                             (ex_opcode == `OPCODE_STORE);

    wire [1:0] eff_fwd_a = ex_rs1_used ? forward_a_i : `FWD_NONE;
    wire [1:0] eff_fwd_b = ex_rs2_used ? forward_b_i : `FWD_NONE;

    function integer fwd_idx;
        input [1:0] fwd_code;
        begin
            case (fwd_code)
                `FWD_MEM: fwd_idx = 1;
                `FWD_EX:  fwd_idx = 2;
                default:  fwd_idx = 0;
            endcase
        end
    endfunction

    function [2:0] classify_inst;
        input [31:0] inst;
        reg [6:0] opc;
        reg [2:0] f3;
        begin
            opc = inst[6:0];
            f3  = inst[14:12];
            case (opc)
                `OPCODE_OP,
                `OPCODE_OP_IMM,
                `OPCODE_LUI,
                `OPCODE_AUIPC:  classify_inst = ITYPE_ALU;
                `OPCODE_LOAD:   classify_inst = ITYPE_LOAD;
                `OPCODE_JAL,
                `OPCODE_JALR:   classify_inst = ITYPE_JAL;
                `OPCODE_STORE:  classify_inst = ITYPE_STORE;
                `OPCODE_SYSTEM: classify_inst = (f3 != 3'b000) ? ITYPE_CSR : ITYPE_OTHER;
                default:        classify_inst = ITYPE_OTHER;
            endcase
        end
    endfunction

    function integer trap_cause_idx;
        input        is_irq;
        input [30:0] cause;
        begin
            if (is_irq && (cause == `TRAP_TIMER_IRQ)) begin
                trap_cause_idx = 7;
            end else begin
                case (cause)
                    `TRAP_INST_ADDR_MISALIGNED: trap_cause_idx = 0;
                    `TRAP_ILLEGAL_INST:         trap_cause_idx = 1;
                    `TRAP_LOAD_ADDR_MISALIGNED: trap_cause_idx = 2;
                    `TRAP_LOAD_ACCESS_FAULT:    trap_cause_idx = 3;
                    `TRAP_STORE_ADDR_MISALIGNED:trap_cause_idx = 4;
                    `TRAP_STORE_ACCESS_FAULT:   trap_cause_idx = 5;
                    `TRAP_ECALL_MMODE:          trap_cause_idx = 6;
                    default:                    trap_cause_idx = -1;
                endcase
            end
        end
    endfunction

    // Pipelined branch-taken flag & trap detection stage
    reg       mem_br_taken;
    reg       wb_br_taken;
    reg [2:0] prev_retire_type;

    reg [1:0] ex_det_stage;
    reg [1:0] mem_det_stage;
    reg [1:0] wb_det_stage;

    wire mem_new_trap = !mem_trap_valid_i &&
                        (mem_load_misaligned_i || mem_store_misaligned_i ||
                         mem_load_access_fault_i || mem_store_access_fault_i);

    integer i, j;

    initial begin
        for (i = 0; i < 3; i = i + 1) begin
            for (j = 0; j < 3; j = j + 1) begin
                fwd_cross[i][j] = 0;
            end
        end
        l1_simul_ex_mem_fwd = 0;

        for (i = 0; i < 2; i = i + 1) begin
            for (j = 0; j < 7; j = j + 1) begin
                br_cov[i][j] = 0;
            end
        end

        for (i = 0; i < 6; i = i + 1) begin
            lu_stall_cnt[i] = 0;
        end
        lu_stall_total = 0;

        for (i = 0; i < 8; i = i + 1) begin
            for (j = 0; j < 4; j = j + 1) begin
                trap_cov[i][j] = 0;
            end
        end
        l3_exc_beats_irq_cnt = 0;

        total_cycles    = 0;
        retired_insts   = 0;
        branch_flushes  = 0;
        jump_flushes    = 0;
        total_redirects = 0;
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_br_taken     <= 1'b0;
            wb_br_taken      <= 1'b0;
            prev_retire_type <= ITYPE_NONE;
            ex_det_stage     <= STAGE_ID;
            mem_det_stage    <= STAGE_ID;
            wb_det_stage     <= STAGE_ID;
        end else begin
            // Total cycles since reset deasserted
            total_cycles <= total_cycles + 1;

            // Track ex_branch_taken aligned with pipe_ex_mem / pipe_mem_wb
            if (flush_ex_mem_i) begin
                mem_br_taken <= 1'b0;
            end else if (!stall_ex_mem_i) begin
                mem_br_taken <= safe_branch_taken_i;
            end

            if (flush_mem_wb_i) begin
                wb_br_taken <= 1'b0;
            end else begin
                wb_br_taken <= mem_br_taken;
            end

            // Track trap detection stage aligned with pipeline
            if (flush_id_ex_i) begin
                ex_det_stage <= STAGE_ID;
            end else if (!stall_id_ex_i) begin
                ex_det_stage <= id_trap_valid_i ? STAGE_ID : STAGE_ID;
            end

            if (flush_ex_mem_i) begin
                mem_det_stage <= STAGE_ID;
            end else if (!stall_ex_mem_i) begin
                mem_det_stage <= (ex_inst_misaligned_i && !ex_trap_valid_i) ? STAGE_EX : ex_det_stage;
            end

            if (flush_mem_wb_i) begin
                wb_det_stage <= STAGE_ID;
            end else begin
                wb_det_stage <= mem_new_trap ? STAGE_MEM : mem_det_stage;
            end

            // (a) Active forwarding matrix & L1 simultaneous EX/MEM forwarding
            if (ex_valid_i && !stall_ex_mem_i && !trap_flush_all_i) begin
                fwd_cross[fwd_idx(eff_fwd_a)][fwd_idx(eff_fwd_b)] <=
                    fwd_cross[fwd_idx(eff_fwd_a)][fwd_idx(eff_fwd_b)] + 1;

                if (((eff_fwd_a == `FWD_EX)  && (eff_fwd_b == `FWD_MEM)) ||
                    ((eff_fwd_a == `FWD_MEM) && (eff_fwd_b == `FWD_EX))) begin
                    l1_simul_ex_mem_fwd <= l1_simul_ex_mem_fwd + 1;
                end
            end

            // (b) Retired branches & (e) retired instructions
            if (retire_valid_i) begin
                retired_insts <= retired_insts + 1;
                if (retire_inst_i[6:0] == `OPCODE_BRANCH) begin
                    br_cov[wb_br_taken ? 1 : 0][prev_retire_type] <=
                        br_cov[wb_br_taken ? 1 : 0][prev_retire_type] + 1;
                end
                prev_retire_type <= classify_inst(retire_inst_i);
            end

            // (c) Load-use stall x load width
            if (!trap_flush_all_i && !mem_stall_i &&
                !(safe_branch_taken_i || safe_jal_i || safe_jalr_i) &&
                load_use_hazard_i) begin
                lu_stall_total <= lu_stall_total + 1;
                case (ex_funct3_i)
                    3'b000:  lu_stall_cnt[0] <= lu_stall_cnt[0] + 1; // LB
                    3'b100:  lu_stall_cnt[1] <= lu_stall_cnt[1] + 1; // LBU
                    3'b001:  lu_stall_cnt[2] <= lu_stall_cnt[2] + 1; // LH
                    3'b101:  lu_stall_cnt[3] <= lu_stall_cnt[3] + 1; // LHU
                    3'b010:  lu_stall_cnt[4] <= lu_stall_cnt[4] + 1; // LW
                    default: lu_stall_cnt[5] <= lu_stall_cnt[5] + 1;
                endcase
            end

            // (d) Trap cause x pipeline detection stage + L3 exception-beats-interrupt
            if (commit_trap_valid_i) begin : trap_log_blk
                integer cidx;
                integer sidx;
                cidx = trap_cause_idx(commit_trap_is_irq_i, commit_trap_cause_i);
                sidx = commit_trap_is_irq_i ? STAGE_WB : wb_det_stage;
                if (cidx >= 0) begin
                    trap_cov[cidx][sidx] <= trap_cov[cidx][sidx] + 1;
                end
            end

            if (wb_valid_i && wb_trap_valid_i && timer_irq_pending_i) begin
                l3_exc_beats_irq_cnt <= l3_exc_beats_irq_cnt + 1;
            end

            // (e) L4 branch / control-flow flushes
            if (!trap_flush_all_i && !mem_stall_i && ex_valid_i) begin
                if (safe_branch_taken_i) begin
                    branch_flushes  <= branch_flushes + 1;
                    total_redirects <= total_redirects + 1;
                end else if (safe_jal_i || safe_jalr_i) begin
                    jump_flushes    <= jump_flushes + 1;
                    total_redirects <= total_redirects + 1;
                end
            end
        end
    end

    // Suppress unused warning on ex_branch_taken_i if kept as probe port
    wire _unused_ex_br = ex_branch_taken_i;

    // -------------------------------------------------------------------------
    // Coverage Summary Report Task
    // -------------------------------------------------------------------------
    task report_coverage;
        real cpi;
        begin
            cpi = (retired_insts > 0) ? ($itor(total_cycles) / $itor(retired_insts)) : 0.0;
            $display("========================================================");
            $display("[COV] Functional Coverage Summary");
            $display("========================================================");
            $display("COV_L4 cycles=%0d retired=%0d cpi=%0.4f branch_flushes=%0d jump_flushes=%0d total_redirects=%0d",
                     total_cycles, retired_insts, cpi, branch_flushes, jump_flushes, total_redirects);
            $display("COV_FWD none_none=%0d none_mem=%0d none_ex=%0d mem_none=%0d mem_mem=%0d mem_ex=%0d ex_none=%0d ex_mem=%0d ex_ex=%0d l1_simul=%0d",
                     fwd_cross[0][0], fwd_cross[0][1], fwd_cross[0][2],
                     fwd_cross[1][0], fwd_cross[1][1], fwd_cross[1][2],
                     fwd_cross[2][0], fwd_cross[2][1], fwd_cross[2][2],
                     l1_simul_ex_mem_fwd);
            $display("COV_BR_NT alu=%0d load=%0d jal=%0d csr=%0d store=%0d other=%0d none=%0d",
                     br_cov[0][ITYPE_ALU], br_cov[0][ITYPE_LOAD], br_cov[0][ITYPE_JAL],
                     br_cov[0][ITYPE_CSR], br_cov[0][ITYPE_STORE], br_cov[0][ITYPE_OTHER],
                     br_cov[0][ITYPE_NONE]);
            $display("COV_BR_TK alu=%0d load=%0d jal=%0d csr=%0d store=%0d other=%0d none=%0d",
                     br_cov[1][ITYPE_ALU], br_cov[1][ITYPE_LOAD], br_cov[1][ITYPE_JAL],
                     br_cov[1][ITYPE_CSR], br_cov[1][ITYPE_STORE], br_cov[1][ITYPE_OTHER],
                     br_cov[1][ITYPE_NONE]);
            $display("COV_LU total=%0d lb=%0d lbu=%0d lh=%0d lhu=%0d lw=%0d other=%0d",
                     lu_stall_total, lu_stall_cnt[0], lu_stall_cnt[1], lu_stall_cnt[2],
                     lu_stall_cnt[3], lu_stall_cnt[4], lu_stall_cnt[5]);
            $display("COV_TRAP c0_ex=%0d c2_id=%0d c4_mem=%0d c5_mem=%0d c6_mem=%0d c7_mem=%0d c11_id=%0d irq_wb=%0d l3_exc_beats_irq=%0d",
                     trap_cov[0][STAGE_EX],  trap_cov[1][STAGE_ID],
                     trap_cov[2][STAGE_MEM], trap_cov[3][STAGE_MEM],
                     trap_cov[4][STAGE_MEM], trap_cov[5][STAGE_MEM],
                     trap_cov[6][STAGE_ID],  trap_cov[7][STAGE_WB],
                     l3_exc_beats_irq_cnt);
            $display("COV_TRAP_MATRIX_RAW c0=[%0d,%0d,%0d,%0d] c2=[%0d,%0d,%0d,%0d] c4=[%0d,%0d,%0d,%0d] c5=[%0d,%0d,%0d,%0d] c6=[%0d,%0d,%0d,%0d] c7=[%0d,%0d,%0d,%0d] c11=[%0d,%0d,%0d,%0d] irq=[%0d,%0d,%0d,%0d]",
                     trap_cov[0][0], trap_cov[0][1], trap_cov[0][2], trap_cov[0][3],
                     trap_cov[1][0], trap_cov[1][1], trap_cov[1][2], trap_cov[1][3],
                     trap_cov[2][0], trap_cov[2][1], trap_cov[2][2], trap_cov[2][3],
                     trap_cov[3][0], trap_cov[3][1], trap_cov[3][2], trap_cov[3][3],
                     trap_cov[4][0], trap_cov[4][1], trap_cov[4][2], trap_cov[4][3],
                     trap_cov[5][0], trap_cov[5][1], trap_cov[5][2], trap_cov[5][3],
                     trap_cov[6][0], trap_cov[6][1], trap_cov[6][2], trap_cov[6][3],
                     trap_cov[7][0], trap_cov[7][1], trap_cov[7][2], trap_cov[7][3]);
        end
    endtask

endmodule
