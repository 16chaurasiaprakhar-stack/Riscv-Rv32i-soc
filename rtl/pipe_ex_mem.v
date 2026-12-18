`timescale 1ns / 1ps
`include "rv32i_defs.vh"

module pipe_ex_mem (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        stall_i,
    input  wire        flush_i,

    // Instruction valid flag
    input  wire        valid_i,

    // Data signals
    input  wire [31:0] pc_i,
    input  wire [31:0] inst_i,
    input  wire [31:0] next_pc_i,
    input  wire [31:0] alu_result_i,
    input  wire [31:0] rs2_data_i,
    input  wire [4:0]  rd_addr_i,
    input  wire [31:0] pc_plus_4_i,
    input  wire [2:0]  funct3_i,

    // Control signals
    input  wire        reg_write_i,
    input  wire        mem_read_i,
    input  wire        mem_write_i,
    input  wire [1:0]  wb_src_i,

    // Phase 3 CSR & Trap signals
    input  wire        csr_en_i,
    input  wire [11:0] csr_addr_i,
    input  wire [31:0] csr_wdata_i,
    input  wire [31:0] csr_rdata_i,
    input  wire        csr_we_i,
    input  wire        trap_valid_i,
    input  wire [30:0] trap_cause_i,
    input  wire [31:0] trap_pc_i,
    input  wire [31:0] trap_val_i,
    input  wire        mret_i,

    // Registered outputs
    output reg         valid_o,
    output reg  [31:0] pc_o,
    output reg  [31:0] inst_o,
    output reg  [31:0] next_pc_o,
    output reg  [31:0] alu_result_o,
    output reg  [31:0] rs2_data_o,
    output reg  [4:0]  rd_addr_o,
    output reg  [31:0] pc_plus_4_o,
    output reg  [2:0]  funct3_o,

    output reg         reg_write_o,
    output reg         mem_read_o,
    output reg         mem_write_o,
    output reg  [1:0]  wb_src_o,

    output reg         csr_en_o,
    output reg  [11:0] csr_addr_o,
    output reg  [31:0] csr_wdata_o,
    output reg  [31:0] csr_rdata_o,
    output reg         csr_we_o,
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
            next_pc_o    <= 32'd0;
            alu_result_o <= 32'd0;
            rs2_data_o   <= 32'd0;
            rd_addr_o    <= 5'd0;
            pc_plus_4_o  <= 32'd0;
            funct3_o     <= 3'd0;

            reg_write_o  <= 1'b0;
            mem_read_o   <= 1'b0;
            mem_write_o  <= 1'b0;
            wb_src_o     <= `WB_SRC_ALU;

            csr_en_o     <= 1'b0;
            csr_addr_o   <= 12'd0;
            csr_wdata_o  <= 32'd0;
            csr_rdata_o  <= 32'd0;
            csr_we_o     <= 1'b0;
            trap_valid_o <= 1'b0;
            trap_cause_o <= 31'd0;
            trap_pc_o    <= 32'd0;
            trap_val_o   <= 32'd0;
            mret_o       <= 1'b0;
        end else if (flush_i) begin
            valid_o      <= 1'b0;
            pc_o         <= 32'd0;
            inst_o       <= 32'h00000013;
            next_pc_o    <= 32'd0;
            alu_result_o <= 32'd0;
            rs2_data_o   <= 32'd0;
            rd_addr_o    <= 5'd0;
            pc_plus_4_o  <= 32'd0;
            funct3_o     <= 3'd0;

            reg_write_o  <= 1'b0;
            mem_read_o   <= 1'b0;
            mem_write_o  <= 1'b0;
            wb_src_o     <= `WB_SRC_ALU;

            csr_en_o     <= 1'b0;
            csr_addr_o   <= 12'd0;
            csr_wdata_o  <= 32'd0;
            csr_rdata_o  <= 32'd0;
            csr_we_o     <= 1'b0;
            trap_valid_o <= 1'b0;
            trap_cause_o <= 31'd0;
            trap_pc_o    <= 32'd0;
            trap_val_o   <= 32'd0;
            mret_o       <= 1'b0;
        end else if (!stall_i) begin
            valid_o      <= valid_i;
            pc_o         <= pc_i;
            inst_o       <= inst_i;
            next_pc_o    <= next_pc_i;
            alu_result_o <= alu_result_i;
            rs2_data_o   <= rs2_data_i;
            rd_addr_o    <= rd_addr_i;
            pc_plus_4_o  <= pc_plus_4_i;
            funct3_o     <= funct3_i;

            reg_write_o  <= reg_write_i;
            mem_read_o   <= mem_read_i;
            mem_write_o  <= mem_write_i;
            wb_src_o     <= wb_src_i;

            csr_en_o     <= csr_en_i;
            csr_addr_o   <= csr_addr_i;
            csr_wdata_o  <= csr_wdata_i;
            csr_rdata_o  <= csr_rdata_i;
            csr_we_o     <= csr_we_i;
            trap_valid_o <= trap_valid_i;
            trap_cause_o <= trap_cause_i;
            trap_pc_o    <= trap_pc_i;
            trap_val_o   <= trap_val_i;
            mret_o       <= mret_i;
        end
    end

endmodule
