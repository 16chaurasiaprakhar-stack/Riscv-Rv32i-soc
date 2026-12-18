`timescale 1ns / 1ps
`include "rv32i_defs.vh"

module pipe_id_ex (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        stall_i,
    input  wire        flush_i,

    // Instruction valid flag
    input  wire        valid_i,

    // Data signals
    input  wire [31:0] pc_i,
    input  wire [31:0] inst_i,
    input  wire [31:0] rs1_data_i,
    input  wire [31:0] rs2_data_i,
    input  wire [31:0] fwd_rs1_data_i,
    input  wire [31:0] fwd_rs2_data_i,
    input  wire [31:0] imm_i,
    input  wire [4:0]  rs1_addr_i,
    input  wire [4:0]  rs2_addr_i,
    input  wire [4:0]  rd_addr_i,
    input  wire [2:0]  funct3_i,

    // Control signals
    input  wire [3:0]  alu_op_i,
    input  wire [1:0]  alu_src_a_i,
    input  wire        alu_src_b_i,
    input  wire        reg_write_i,
    input  wire        mem_read_i,
    input  wire        mem_write_i,
    input  wire [1:0]  wb_src_i,
    input  wire        branch_i,
    input  wire        jal_i,
    input  wire        jalr_i,

    // Phase 3 CSR & Trap signals
    input  wire        csr_en_i,
    input  wire [2:0]  csr_op_i,
    input  wire [11:0] csr_addr_i,
    input  wire        csr_is_imm_i,
    input  wire        trap_valid_i,
    input  wire [30:0] trap_cause_i,
    input  wire [31:0] trap_pc_i,
    input  wire [31:0] trap_val_i,
    input  wire        mret_i,

    // Registered outputs
    output reg         valid_o,
    output reg  [31:0] pc_o,
    output reg  [31:0] inst_o,
    output reg  [31:0] rs1_data_o,
    output reg  [31:0] rs2_data_o,
    output reg  [31:0] imm_o,
    output reg  [4:0]  rs1_addr_o,
    output reg  [4:0]  rs2_addr_o,
    output reg  [4:0]  rd_addr_o,
    output reg  [2:0]  funct3_o,

    output reg  [3:0]  alu_op_o,
    output reg  [1:0]  alu_src_a_o,
    output reg         alu_src_b_o,
    output reg         reg_write_o,
    output reg         mem_read_o,
    output reg         mem_write_o,
    output reg  [1:0]  wb_src_o,
    output reg         branch_o,
    output reg         jal_o,
    output reg         jalr_o,

    output reg         csr_en_o,
    output reg  [2:0]  csr_op_o,
    output reg  [11:0] csr_addr_o,
    output reg         csr_is_imm_o,
    output reg         trap_valid_o,
    output reg  [30:0] trap_cause_o,
    output reg  [31:0] trap_pc_o,
    output reg  [31:0] trap_val_o,
    output reg         mret_o
);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_o      <= 1'b0;
            pc_o         <= 32'd0;
            inst_o       <= 32'h00000013;
            rs1_data_o   <= 32'd0;
            rs2_data_o   <= 32'd0;
            imm_o        <= 32'd0;
            rs1_addr_o   <= 5'd0;
            rs2_addr_o   <= 5'd0;
            rd_addr_o    <= 5'd0;
            funct3_o     <= 3'd0;

            alu_op_o     <= `ALU_ADD;
            alu_src_a_o  <= 2'b00;
            alu_src_b_o  <= 1'b0;
            reg_write_o  <= 1'b0;
            mem_read_o   <= 1'b0;
            mem_write_o  <= 1'b0;
            wb_src_o     <= `WB_SRC_ALU;
            branch_o     <= 1'b0;
            jal_o        <= 1'b0;
            jalr_o       <= 1'b0;

            csr_en_o     <= 1'b0;
            csr_op_o     <= 3'd0;
            csr_addr_o   <= 12'd0;
            csr_is_imm_o <= 1'b0;
            trap_valid_o <= 1'b0;
            trap_cause_o <= 31'd0;
            trap_pc_o    <= 32'd0;
            trap_val_o   <= 32'd0;
            mret_o       <= 1'b0;
        end else if (flush_i) begin
            valid_o      <= 1'b0;
            pc_o         <= 32'd0;
            inst_o       <= 32'h00000013;
            rs1_data_o   <= 32'd0;
            rs2_data_o   <= 32'd0;
            imm_o        <= 32'd0;
            rs1_addr_o   <= 5'd0;
            rs2_addr_o   <= 5'd0;
            rd_addr_o    <= 5'd0;
            funct3_o     <= 3'd0;

            alu_op_o     <= `ALU_ADD;
            alu_src_a_o  <= 2'b00;
            alu_src_b_o  <= 1'b0;
            reg_write_o  <= 1'b0;
            mem_read_o   <= 1'b0;
            mem_write_o  <= 1'b0;
            wb_src_o     <= `WB_SRC_ALU;
            branch_o     <= 1'b0;
            jal_o        <= 1'b0;
            jalr_o       <= 1'b0;

            csr_en_o     <= 1'b0;
            csr_op_o     <= 3'd0;
            csr_addr_o   <= 12'd0;
            csr_is_imm_o <= 1'b0;
            trap_valid_o <= 1'b0;
            trap_cause_o <= 31'd0;
            trap_pc_o    <= 32'd0;
            trap_val_o   <= 32'd0;
            mret_o       <= 1'b0;
        end else if (stall_i) begin
            rs1_data_o   <= fwd_rs1_data_i;
            rs2_data_o   <= fwd_rs2_data_i;
        end else begin
            valid_o      <= valid_i;
            pc_o         <= pc_i;
            inst_o       <= inst_i;
            rs1_data_o   <= rs1_data_i;
            rs2_data_o   <= rs2_data_i;
            imm_o        <= imm_i;
            rs1_addr_o   <= rs1_addr_i;
            rs2_addr_o   <= rs2_addr_i;
            rd_addr_o    <= rd_addr_i;
            funct3_o     <= funct3_i;

            alu_op_o     <= alu_op_i;
            alu_src_a_o  <= alu_src_a_i;
            alu_src_b_o  <= alu_src_b_i;
            reg_write_o  <= reg_write_i;
            mem_read_o   <= mem_read_i;
            mem_write_o  <= mem_write_i;
            wb_src_o     <= wb_src_i;
            branch_o     <= branch_i;
            jal_o        <= jal_i;
            jalr_o       <= jalr_i;

            csr_en_o     <= csr_en_i;
            csr_op_o     <= csr_op_i;
            csr_addr_o   <= csr_addr_i;
            csr_is_imm_o <= csr_is_imm_i;
            trap_valid_o <= trap_valid_i;
            trap_cause_o <= trap_cause_i;
            trap_pc_o    <= trap_pc_i;
            trap_val_o   <= trap_val_i;
            mret_o       <= mret_i;
        end
    end

endmodule
