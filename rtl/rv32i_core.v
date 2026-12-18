`timescale 1ns / 1ps
`include "rv32i_defs.vh"

module rv32i_core #(
    parameter [31:0] RESET_PC = 32'h0000_0000
) (
    input  wire        clk,
    input  wire        rst_n,

    // Instruction Memory Interface
    output wire [31:0] imem_addr_o,
    input  wire [31:0] imem_inst_i,

    // Data Memory Interface
    output wire [31:0] dmem_addr_o,
    output wire [31:0] dmem_wdata_o,
    output wire [3:0]  dmem_sel_o,
    output wire        dmem_we_o,
    output wire        dmem_re_o,
    output wire [2:0]  dmem_funct3_o,
    output wire        dmem_misaligned_o,
    input  wire [31:0] dmem_rdata_i,
    input  wire        dmem_ack_i,
    input  wire        dmem_err_i,

    // External Interrupt Inputs
    input  wire        timer_irq_i,
    input  wire        ext_irq_i,

    // Instruction retirement probe for verification
    output wire        retire_valid_o,
    output wire        retire_reg_write_o,
    output wire [31:0] retire_pc_o,
    output wire [31:0] retire_inst_o,
    output wire [4:0]  retire_rd_o,
    output wire [31:0] retire_wdata_o
);

    // Hazard control wires
    wire stall_pc;
    wire stall_if_id;
    wire stall_id_ex;
    wire stall_ex_mem;
    wire flush_if_id;
    wire flush_id_ex;
    wire flush_ex_mem;
    wire flush_mem_wb;
    wire mem_stall;

    // IF stage wires
    reg  [31:0] pc_reg;
    wire [31:0] pc_plus_4;
    reg  [31:0] next_pc;

    // ID stage wires
    wire        id_valid;
    wire [31:0] id_pc;
    wire [31:0] id_inst;
    wire [31:0] id_rs1_data;
    wire [31:0] id_rs2_data;
    wire [31:0] id_imm;
    wire [4:0]  id_rs1_addr = id_inst[19:15];
    wire [4:0]  id_rs2_addr = id_inst[24:20];
    wire [4:0]  id_rd_addr  = id_inst[11:7];
    wire [2:0]  id_funct3   = id_inst[14:12];

    wire [3:0]  id_alu_op;
    wire [1:0]  id_alu_src_a;
    wire        id_alu_src_b;
    wire        id_reg_write;
    wire        id_mem_read;
    wire        id_mem_write;
    wire [1:0]  id_wb_src;
    wire        id_branch;
    wire        id_jal;
    wire        id_jalr;
    wire        id_rs1_used;
    wire        id_rs2_used;
    wire        id_illegal_inst;
    wire        id_csr_en;
    wire [2:0]  id_csr_op;
    wire [11:0] id_csr_addr;
    wire        id_csr_is_imm;
    wire        id_ecall;
    wire        id_ebreak;
    wire        id_mret;

    wire        id_trap_valid = id_valid && (id_illegal_inst || id_ecall || id_ebreak);
    wire [30:0] id_trap_cause = (id_illegal_inst) ? `TRAP_ILLEGAL_INST :
                                (id_ecall)        ? `TRAP_ECALL_MMODE  :
                                                    `TRAP_BREAKPOINT;
    wire [31:0] id_trap_pc    = id_pc;
    wire [31:0] id_trap_val   = (id_illegal_inst) ? id_inst :
                                (id_ebreak)       ? id_pc   :
                                                    32'd0;

    wire id_safe_reg_write = id_valid && id_reg_write && !id_trap_valid;
    wire id_safe_mem_read  = id_valid && id_mem_read  && !id_trap_valid;
    wire id_safe_mem_write = id_valid && id_mem_write && !id_trap_valid;
    wire id_safe_csr_en    = id_valid && id_csr_en    && !id_trap_valid;
    wire id_safe_branch    = id_valid && id_branch    && !id_trap_valid;
    wire id_safe_jal       = id_valid && id_jal       && !id_trap_valid;
    wire id_safe_jalr      = id_valid && id_jalr      && !id_trap_valid;
    wire id_safe_mret      = id_valid && id_mret      && !id_trap_valid;

    // EX stage wires
    wire        ex_valid;
    wire [31:0] ex_pc;
    wire [31:0] ex_inst;
    wire [31:0] ex_rs1_data;
    wire [31:0] ex_rs2_data;
    wire [31:0] ex_imm;
    wire [4:0]  ex_rs1_addr;
    wire [4:0]  ex_rs2_addr;
    wire [4:0]  ex_rd_addr;
    wire [2:0]  ex_funct3;

    wire [3:0]  ex_alu_op;
    wire [1:0]  ex_alu_src_a;
    wire        ex_alu_src_b;
    wire        ex_reg_write;
    wire        ex_mem_read;
    wire        ex_mem_write;
    wire [1:0]  ex_wb_src;
    wire        ex_branch;
    wire        ex_jal;
    wire        ex_jalr;

    wire        ex_csr_en;
    wire [2:0]  ex_csr_op;
    wire [11:0] ex_csr_addr;
    wire        ex_csr_is_imm;
    wire        ex_trap_valid;
    wire [30:0] ex_trap_cause;
    wire [31:0] ex_trap_pc;
    wire [31:0] ex_trap_val;
    wire        ex_mret;

    wire [1:0]  forward_a;
    wire [1:0]  forward_b;
    reg  [31:0] fwd_rs1_data;
    reg  [31:0] fwd_rs2_data;
    wire [31:0] mem_fwd_data;
    reg  [31:0] alu_in_a;
    wire [31:0] alu_in_b;
    wire [31:0] ex_alu_result;
    wire        ex_alu_zero;
    wire        ex_branch_condition;
    wire        ex_branch_taken = ex_branch && ex_branch_condition;
    wire [31:0] ex_branch_target = ex_pc + ex_imm;
    wire [31:0] ex_jalr_target   = (fwd_rs1_data + ex_imm) & ~32'd1;
    wire [31:0] ex_pc_plus_4     = ex_pc + 32'd4;

    wire [31:0] jump_target = (ex_jalr) ? ex_jalr_target : ex_branch_target;
    wire jump_taken = (ex_branch_taken || ex_jal || ex_jalr);
    wire ex_inst_misaligned = ex_valid && jump_taken && (jump_target[1:0] != 2'b00);

    wire ex_trap_valid_out = ex_trap_valid || ex_inst_misaligned;
    wire [30:0] ex_trap_cause_out = (ex_trap_valid) ? ex_trap_cause : `TRAP_INST_ADDR_MISALIGNED;
    wire [31:0] ex_trap_pc_out    = (ex_trap_valid) ? ex_trap_pc : ex_pc;
    wire [31:0] ex_trap_val_out   = (ex_trap_valid) ? ex_trap_val : jump_target;

    wire safe_branch_taken = ex_branch_taken && !ex_trap_valid_out;
    wire safe_jal          = ex_jal && !ex_trap_valid_out;
    wire safe_jalr         = ex_jalr && !ex_trap_valid_out;
    wire [31:0] ex_next_pc = (safe_branch_taken || safe_jal) ? ex_branch_target :
                             (safe_jalr)                     ? ex_jalr_target   :
                                                               ex_pc_plus_4;

    // CSR Execute Unit
    wire [31:0] csr_rdata;
    wire [31:0] ex_csr_op_val = (ex_csr_is_imm) ? {27'd0, ex_imm[4:0]} : fwd_rs1_data;
    reg  [31:0] ex_csr_wdata;
    reg         ex_csr_we;

    always @(*) begin
        ex_csr_we    = 1'b0;
        ex_csr_wdata = 32'd0;
        if (ex_csr_en && !ex_trap_valid_out) begin
            case (ex_csr_op)
                `CSR_OP_RW, `CSR_OP_RWI: begin
                    ex_csr_we    = 1'b1;
                    ex_csr_wdata = ex_csr_op_val;
                end
                `CSR_OP_RS, `CSR_OP_RSI: begin
                    ex_csr_we    = (ex_csr_op_val != 32'd0); // Rule F2
                    ex_csr_wdata = csr_rdata | ex_csr_op_val;
                end
                `CSR_OP_RC, `CSR_OP_RCI: begin
                    ex_csr_we    = (ex_csr_op_val != 32'd0); // Rule F2
                    ex_csr_wdata = csr_rdata & ~ex_csr_op_val;
                end
                default: ;
            endcase
        end
    end

    // MEM stage wires
    wire        mem_valid;
    wire [31:0] mem_pc;
    wire [31:0] mem_inst;
    wire [31:0] mem_next_pc;
    wire [31:0] mem_alu_result;
    wire [31:0] mem_rs2_data;
    wire [4:0]  mem_rd_addr;
    wire [31:0] mem_pc_plus_4;
    wire [2:0]  mem_funct3;
    wire        mem_reg_write;
    wire        mem_mem_read;
    wire        mem_mem_write;
    wire [1:0]  mem_wb_src;
    wire [31:0] mem_rdata_formatted;

    wire        mem_csr_en;
    wire [11:0] mem_csr_addr;
    wire [31:0] mem_csr_wdata;
    wire [31:0] mem_csr_rdata;
    wire        mem_csr_we;
    wire        mem_trap_valid;
    wire [30:0] mem_trap_cause;
    wire [31:0] mem_trap_pc;
    wire [31:0] mem_trap_val;
    wire        mem_mret;

    wire mem_load_misaligned    = mem_valid && mem_mem_read  && dmem_misaligned_o;
    wire mem_store_misaligned   = mem_valid && mem_mem_write && dmem_misaligned_o;
    wire mem_load_access_fault  = mem_valid && mem_mem_read  && !mem_trap_valid && !dmem_misaligned_o && dmem_err_i;
    wire mem_store_access_fault = mem_valid && mem_mem_write && !mem_trap_valid && !dmem_misaligned_o && dmem_err_i;
    wire mem_trap_valid_out     = mem_trap_valid || mem_load_misaligned || mem_store_misaligned ||
                                  mem_load_access_fault || mem_store_access_fault;
    wire [30:0] mem_trap_cause_out = (mem_trap_valid)         ? mem_trap_cause :
                                     (mem_load_misaligned)    ? `TRAP_LOAD_ADDR_MISALIGNED :
                                     (mem_store_misaligned)   ? `TRAP_STORE_ADDR_MISALIGNED :
                                     (mem_load_access_fault)  ? `TRAP_LOAD_ACCESS_FAULT :
                                                                `TRAP_STORE_ACCESS_FAULT;
    wire [31:0] mem_trap_pc_out    = (mem_trap_valid) ? mem_trap_pc : mem_pc;
    wire [31:0] mem_trap_val_out   = (mem_trap_valid) ? mem_trap_val : mem_alu_result;

    // WB stage wires
    wire        wb_valid;
    wire [31:0] wb_pc;
    wire [31:0] wb_inst;
    wire [31:0] wb_next_pc;
    wire [31:0] wb_alu_result;
    wire [31:0] wb_mem_rdata;
    wire [31:0] wb_pc_plus_4;
    wire [4:0]  wb_rd_addr;
    wire        wb_reg_write;
    wire [1:0]  wb_wb_src;
    reg  [31:0] wb_data;

    wire        wb_csr_en;
    wire [11:0] wb_csr_addr;
    wire [31:0] wb_csr_wdata;
    wire [31:0] wb_csr_rdata;
    wire        wb_csr_we;
    wire        wb_trap_valid;
    wire [30:0] wb_trap_cause;
    wire [31:0] wb_trap_pc;
    wire [31:0] wb_trap_val;
    wire        wb_mret;

    // CSR File Signals
    wire        mstatus_mie_out;
    wire        mie_mtie_out;
    wire        mip_mtip_out;
    wire [31:0] mtvec_out;
    wire [31:0] mepc_out;

    wire timer_interrupt_pending = mstatus_mie_out && mie_mtie_out && mip_mtip_out;

    reg        commit_trap_valid;
    reg        commit_trap_is_interrupt;
    reg [30:0] commit_trap_cause;
    reg [31:0] commit_trap_pc;
    reg [31:0] commit_trap_val;
    reg        commit_mret_valid;

    always @(*) begin
        commit_trap_valid        = 1'b0;
        commit_trap_is_interrupt = 1'b0;
        commit_trap_cause        = 31'd0;
        commit_trap_pc           = 32'd0;
        commit_trap_val          = 32'd0;
        commit_mret_valid        = 1'b0;

        if (wb_valid && wb_trap_valid) begin
            commit_trap_valid        = 1'b1;
            commit_trap_is_interrupt = 1'b0;
            commit_trap_cause        = wb_trap_cause;
            commit_trap_pc           = wb_trap_pc;
            commit_trap_val          = wb_trap_val;
        end else if (wb_valid && wb_mret) begin
            commit_mret_valid        = 1'b1;
        end else if (wb_valid && timer_interrupt_pending && !wb_csr_we) begin
            commit_trap_valid        = 1'b1;
            commit_trap_is_interrupt = 1'b1;
            commit_trap_cause        = `TRAP_TIMER_IRQ;
            commit_trap_pc           = wb_next_pc;
            commit_trap_val          = 32'd0;
        end
    end

    wire commit_sync_trap = wb_valid && wb_trap_valid;
    wire trap_flush_all   = commit_trap_valid || commit_mret_valid;

    // =========================================================================
    // 1. IF Stage (Instruction Fetch & PC Redirect)
    // =========================================================================

    assign pc_plus_4 = pc_reg + 32'd4;

    always @(*) begin
        if (commit_trap_valid) begin
            next_pc = mtvec_out;
        end else if (commit_mret_valid) begin
            next_pc = mepc_out;
        end else if (safe_branch_taken || safe_jal) begin
            next_pc = ex_branch_target;
        end else if (safe_jalr) begin
            next_pc = ex_jalr_target;
        end else begin
            next_pc = pc_plus_4;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pc_reg <= RESET_PC;
        end else if (!stall_pc || trap_flush_all) begin
            pc_reg <= next_pc;
        end
    end

    assign imem_addr_o = pc_reg;

    pipe_if_id u_pipe_if_id (
        .clk(clk),
        .rst_n(rst_n),
        .stall_i(stall_if_id),
        .flush_i(flush_if_id),
        .pc_i(pc_reg),
        .inst_i(imem_inst_i),
        .pc_o(id_pc),
        .inst_o(id_inst),
        .valid_o(id_valid)
    );

    // =========================================================================
    // 2. ID Stage (Decode, Register Read & CSR Detection)
    // =========================================================================

    decoder u_decoder (
        .inst_i(id_inst),
        .alu_op_o(id_alu_op),
        .alu_src_a_o(id_alu_src_a),
        .alu_src_b_o(id_alu_src_b),
        .reg_write_o(id_reg_write),
        .mem_read_o(id_mem_read),
        .mem_write_o(id_mem_write),
        .wb_src_o(id_wb_src),
        .branch_o(id_branch),
        .jal_o(id_jal),
        .jalr_o(id_jalr),
        .rs1_used_o(id_rs1_used),
        .rs2_used_o(id_rs2_used),
        .illegal_inst_o(id_illegal_inst),
        .csr_en_o(id_csr_en),
        .csr_op_o(id_csr_op),
        .csr_addr_o(id_csr_addr),
        .csr_is_imm_o(id_csr_is_imm),
        .ecall_o(id_ecall),
        .ebreak_o(id_ebreak),
        .mret_o(id_mret)
    );

    regfile u_regfile (
        .clk(clk),
        .rst_n(rst_n),
        .rs1_addr_i(id_rs1_addr),
        .rs1_data_o(id_rs1_data),
        .rs2_addr_i(id_rs2_addr),
        .rs2_data_o(id_rs2_data),
        .reg_write_i(wb_reg_write && !commit_sync_trap),
        .rd_addr_i(wb_rd_addr),
        .rd_data_i(wb_data)
    );

    imm_gen u_imm_gen (
        .inst_i(id_inst),
        .imm_o(id_imm)
    );

    hazard_unit u_hazard_unit (
        .if_id_valid_i(id_valid),
        .if_id_rs1_used_i(id_rs1_used),
        .if_id_rs2_used_i(id_rs2_used),
        .if_id_rs1_i(id_rs1_addr),
        .if_id_rs2_i(id_rs2_addr),
        .if_id_csr_en_i(id_safe_csr_en),
        .id_ex_mem_read_i(ex_mem_read),
        .id_ex_rd_i(ex_rd_addr),
        .id_ex_csr_we_i(ex_csr_we),
        .ex_mem_csr_we_i(mem_csr_we),
        .branch_taken_i(safe_branch_taken),
        .jal_i(safe_jal),
        .jalr_i(safe_jalr),
        .mem_stall_i(mem_stall),
        .trap_flush_i(trap_flush_all),
        .stall_pc_o(stall_pc),
        .stall_if_id_o(stall_if_id),
        .stall_id_ex_o(stall_id_ex),
        .stall_ex_mem_o(stall_ex_mem),
        .flush_if_id_o(flush_if_id),
        .flush_id_ex_o(flush_id_ex),
        .flush_ex_mem_o(flush_ex_mem),
        .flush_mem_wb_o(flush_mem_wb)
    );

    pipe_id_ex u_pipe_id_ex (
        .clk(clk),
        .rst_n(rst_n),
        .stall_i(stall_id_ex),
        .flush_i(flush_id_ex),
        .valid_i(id_valid),
        .pc_i(id_pc),
        .inst_i(id_inst),
        .rs1_data_i(id_rs1_data),
        .rs2_data_i(id_rs2_data),
        .fwd_rs1_data_i(fwd_rs1_data),
        .fwd_rs2_data_i(fwd_rs2_data),
        .imm_i(id_imm),
        .rs1_addr_i(id_rs1_addr),
        .rs2_addr_i(id_rs2_addr),
        .rd_addr_i(id_rd_addr),
        .funct3_i(id_funct3),
        .alu_op_i(id_alu_op),
        .alu_src_a_i(id_alu_src_a),
        .alu_src_b_i(id_alu_src_b),
        .reg_write_i(id_safe_reg_write),
        .mem_read_i(id_safe_mem_read),
        .mem_write_i(id_safe_mem_write),
        .wb_src_i(id_wb_src),
        .branch_i(id_safe_branch),
        .jal_i(id_safe_jal),
        .jalr_i(id_safe_jalr),
        .csr_en_i(id_safe_csr_en),
        .csr_op_i(id_csr_op),
        .csr_addr_i(id_csr_addr),
        .csr_is_imm_i(id_csr_is_imm),
        .trap_valid_i(id_trap_valid),
        .trap_cause_i(id_trap_cause),
        .trap_pc_i(id_trap_pc),
        .trap_val_i(id_trap_val),
        .mret_i(id_safe_mret),

        .valid_o(ex_valid),
        .pc_o(ex_pc),
        .inst_o(ex_inst),
        .rs1_data_o(ex_rs1_data),
        .rs2_data_o(ex_rs2_data),
        .imm_o(ex_imm),
        .rs1_addr_o(ex_rs1_addr),
        .rs2_addr_o(ex_rs2_addr),
        .rd_addr_o(ex_rd_addr),
        .funct3_o(ex_funct3),
        .alu_op_o(ex_alu_op),
        .alu_src_a_o(ex_alu_src_a),
        .alu_src_b_o(ex_alu_src_b),
        .reg_write_o(ex_reg_write),
        .mem_read_o(ex_mem_read),
        .mem_write_o(ex_mem_write),
        .wb_src_o(ex_wb_src),
        .branch_o(ex_branch),
        .jal_o(ex_jal),
        .jalr_o(ex_jalr),
        .csr_en_o(ex_csr_en),
        .csr_op_o(ex_csr_op),
        .csr_addr_o(ex_csr_addr),
        .csr_is_imm_o(ex_csr_is_imm),
        .trap_valid_o(ex_trap_valid),
        .trap_cause_o(ex_trap_cause),
        .trap_pc_o(ex_trap_pc),
        .trap_val_o(ex_trap_val),
        .mret_o(ex_mret)
    );

    // =========================================================================
    // 3. EX Stage (Execute, Forwarding, Branch & CSR Execution)
    // =========================================================================

    forwarding_unit u_forwarding_unit (
        .id_ex_rs1_i(ex_rs1_addr),
        .id_ex_rs2_i(ex_rs2_addr),
        .ex_mem_reg_write_i(mem_reg_write),
        .ex_mem_rd_i(mem_rd_addr),
        .mem_wb_reg_write_i(wb_reg_write),
        .mem_wb_rd_i(wb_rd_addr),
        .forward_a_o(forward_a),
        .forward_b_o(forward_b)
    );

    assign mem_fwd_data = (mem_wb_src == `WB_SRC_CSR) ? mem_csr_rdata :
                          (mem_wb_src == `WB_SRC_PC4) ? mem_pc_plus_4 :
                                                        mem_alu_result;

    always @(*) begin
        case (forward_a)
            `FWD_EX:  fwd_rs1_data = mem_fwd_data;
            `FWD_MEM: fwd_rs1_data = wb_data;
            default:  fwd_rs1_data = ex_rs1_data;
        endcase
    end

    always @(*) begin
        case (forward_b)
            `FWD_EX:  fwd_rs2_data = mem_fwd_data;
            `FWD_MEM: fwd_rs2_data = wb_data;
            default:  fwd_rs2_data = ex_rs2_data;
        endcase
    end

    always @(*) begin
        case (ex_alu_src_a)
            2'b01:   alu_in_a = ex_pc;
            2'b10:   alu_in_a = 32'd0;
            default: alu_in_a = fwd_rs1_data;
        endcase
    end

    assign alu_in_b = (ex_alu_src_b) ? ex_imm : fwd_rs2_data;

    alu u_alu (
        .a_i(alu_in_a),
        .b_i(alu_in_b),
        .alu_op_i(ex_alu_op),
        .result_o(ex_alu_result),
        .zero_o(ex_alu_zero)
    );

    branch_unit u_branch_unit (
        .funct3_i(ex_funct3),
        .a_i(fwd_rs1_data),
        .b_i(fwd_rs2_data),
        .branch_taken_o(ex_branch_condition)
    );

    pipe_ex_mem u_pipe_ex_mem (
        .clk(clk),
        .rst_n(rst_n),
        .stall_i(stall_ex_mem),
        .flush_i(flush_ex_mem),
        .valid_i(ex_valid),
        .pc_i(ex_pc),
        .inst_i(ex_inst),
        .next_pc_i(ex_next_pc),
        .alu_result_i(ex_alu_result),
        .rs2_data_i(fwd_rs2_data),
        .rd_addr_i(ex_rd_addr),
        .pc_plus_4_i(ex_pc_plus_4),
        .funct3_i(ex_funct3),
        .reg_write_i(ex_reg_write && !ex_trap_valid_out),
        .mem_read_i(ex_mem_read && !ex_trap_valid_out),
        .mem_write_i(ex_mem_write && !ex_trap_valid_out),
        .wb_src_i(ex_wb_src),
        .csr_en_i(ex_csr_en && !ex_trap_valid_out),
        .csr_addr_i(ex_csr_addr),
        .csr_wdata_i(ex_csr_wdata),
        .csr_rdata_i(csr_rdata),
        .csr_we_i(ex_csr_we && !ex_trap_valid_out),
        .trap_valid_i(ex_trap_valid_out),
        .trap_cause_i(ex_trap_cause_out),
        .trap_pc_i(ex_trap_pc_out),
        .trap_val_i(ex_trap_val_out),
        .mret_i(ex_mret),

        .valid_o(mem_valid),
        .pc_o(mem_pc),
        .inst_o(mem_inst),
        .next_pc_o(mem_next_pc),
        .alu_result_o(mem_alu_result),
        .rs2_data_o(mem_rs2_data),
        .rd_addr_o(mem_rd_addr),
        .pc_plus_4_o(mem_pc_plus_4),
        .funct3_o(mem_funct3),
        .reg_write_o(mem_reg_write),
        .mem_read_o(mem_mem_read),
        .mem_write_o(mem_mem_write),
        .wb_src_o(mem_wb_src),
        .csr_en_o(mem_csr_en),
        .csr_addr_o(mem_csr_addr),
        .csr_wdata_o(mem_csr_wdata),
        .csr_rdata_o(mem_csr_rdata),
        .csr_we_o(mem_csr_we),
        .trap_valid_o(mem_trap_valid),
        .trap_cause_o(mem_trap_cause),
        .trap_pc_o(mem_trap_pc),
        .trap_val_o(mem_trap_val),
        .mret_o(mem_mret)
    );

    // =========================================================================
    // 4. MEM Stage (Memory Access, Misaligned Traps & Alignment)
    // =========================================================================

    load_store_unit u_lsu (
        .funct3_i(mem_funct3),
        .addr_i(mem_alu_result),
        .wdata_i(mem_rs2_data),
        .mem_read_i(mem_valid && mem_mem_read && !mem_trap_valid && !trap_flush_all),
        .mem_write_i(mem_valid && mem_mem_write && !mem_trap_valid && !trap_flush_all),
        .rdata_raw_i(dmem_rdata_i),

        .dmem_addr_o(dmem_addr_o),
        .dmem_wdata_o(dmem_wdata_o),
        .dmem_sel_o(dmem_sel_o),
        .dmem_we_o(dmem_we_o),
        .dmem_re_o(dmem_re_o),
        .rdata_formatted_o(mem_rdata_formatted),
        .misaligned_o(dmem_misaligned_o)
    );

    assign dmem_funct3_o = mem_funct3;
    assign mem_stall     = (dmem_re_o || dmem_we_o) && !dmem_ack_i && !dmem_err_i;

    pipe_mem_wb u_pipe_mem_wb (
        .clk(clk),
        .rst_n(rst_n),
        .flush_i(flush_mem_wb),
        .valid_i(mem_valid),
        .pc_i(mem_pc),
        .inst_i(mem_inst),
        .next_pc_i(mem_next_pc),
        .alu_result_i(mem_alu_result),
        .mem_rdata_i(mem_rdata_formatted),
        .pc_plus_4_i(mem_pc_plus_4),
        .rd_addr_i(mem_rd_addr),
        .reg_write_i(mem_reg_write && !mem_trap_valid_out),
        .wb_src_i(mem_wb_src),
        .csr_en_i(mem_csr_en && !mem_trap_valid_out),
        .csr_addr_i(mem_csr_addr),
        .csr_wdata_i(mem_csr_wdata),
        .csr_rdata_i(mem_csr_rdata),
        .csr_we_i(mem_csr_we && !mem_trap_valid_out),
        .trap_valid_i(mem_trap_valid_out),
        .trap_cause_i(mem_trap_cause_out),
        .trap_pc_i(mem_trap_pc_out),
        .trap_val_i(mem_trap_val_out),
        .mret_i(mem_mret),

        .valid_o(wb_valid),
        .pc_o(wb_pc),
        .inst_o(wb_inst),
        .next_pc_o(wb_next_pc),
        .alu_result_o(wb_alu_result),
        .mem_rdata_o(wb_mem_rdata),
        .pc_plus_4_o(wb_pc_plus_4),
        .rd_addr_o(wb_rd_addr),
        .reg_write_o(wb_reg_write),
        .wb_src_o(wb_wb_src),
        .csr_en_o(wb_csr_en),
        .csr_addr_o(wb_csr_addr),
        .csr_wdata_o(wb_csr_wdata),
        .csr_rdata_o(wb_csr_rdata),
        .csr_we_o(wb_csr_we),
        .trap_valid_o(wb_trap_valid),
        .trap_cause_o(wb_trap_cause),
        .trap_pc_o(wb_trap_pc),
        .trap_val_o(wb_trap_val),
        .mret_o(wb_mret)
    );

    // =========================================================================
    // 5. WB Stage & CSR File Integration
    // =========================================================================

    csr_file u_csr_file (
        .clk(clk),
        .rst_n(rst_n),
        .raddr_i(ex_csr_addr),
        .rdata_o(csr_rdata),
        .we_i(wb_csr_we && !commit_sync_trap),
        .waddr_i(wb_csr_addr),
        .wdata_i(wb_csr_wdata),
        .trap_valid_i(commit_trap_valid),
        .trap_is_interrupt_i(commit_trap_is_interrupt),
        .trap_cause_i(commit_trap_cause),
        .trap_pc_i(commit_trap_pc),
        .trap_val_i(commit_trap_val),
        .mret_valid_i(commit_mret_valid),
        .timer_irq_i(timer_irq_i),
        .ext_irq_i(ext_irq_i),
        .mstatus_mie_o(mstatus_mie_out),
        .mie_mtie_o(mie_mtie_out),
        .mip_mtip_o(mip_mtip_out),
        .mtvec_o(mtvec_out),
        .mepc_o(mepc_out)
    );

    always @(*) begin
        case (wb_wb_src)
            `WB_SRC_MEM: wb_data = wb_mem_rdata;
            `WB_SRC_PC4: wb_data = wb_pc_plus_4;
            `WB_SRC_CSR: wb_data = wb_csr_rdata;
            default:     wb_data = wb_alu_result;
        endcase
    end

    // Instruction Retirement Probe for Verification
    assign retire_valid_o     = wb_valid && !wb_trap_valid;
    assign retire_reg_write_o = wb_valid && !wb_trap_valid && wb_reg_write && (wb_rd_addr != 5'd0);
    assign retire_pc_o        = wb_pc;
    assign retire_inst_o      = wb_inst;
    assign retire_rd_o        = (wb_reg_write && !wb_trap_valid) ? wb_rd_addr : 5'd0;
    assign retire_wdata_o     = (wb_reg_write && !wb_trap_valid && (wb_rd_addr != 5'd0)) ? wb_data : 32'd0;

endmodule
