`timescale 1ns / 1ps
`include "rv32i_defs.vh"

module forwarding_unit (
    input  wire [4:0] id_ex_rs1_i,
    input  wire [4:0] id_ex_rs2_i,
    input  wire       ex_mem_reg_write_i,
    input  wire [4:0] ex_mem_rd_i,
    input  wire       mem_wb_reg_write_i,
    input  wire [4:0] mem_wb_rd_i,

    output reg  [1:0] forward_a_o,
    output reg  [1:0] forward_b_o
);

    wire ex_hazard_a = ex_mem_reg_write_i && (ex_mem_rd_i != 5'd0) && (ex_mem_rd_i == id_ex_rs1_i);
    wire ex_hazard_b = ex_mem_reg_write_i && (ex_mem_rd_i != 5'd0) && (ex_mem_rd_i == id_ex_rs2_i);

    wire mem_hazard_a = mem_wb_reg_write_i && (mem_wb_rd_i != 5'd0) && (mem_wb_rd_i == id_ex_rs1_i);
    wire mem_hazard_b = mem_wb_reg_write_i && (mem_wb_rd_i != 5'd0) && (mem_wb_rd_i == id_ex_rs2_i);

    always @(*) begin
        // Forward A priority
        if (ex_hazard_a) begin
            forward_a_o = `FWD_EX;
        end else if (mem_hazard_a) begin
            forward_a_o = `FWD_MEM;
        end else begin
            forward_a_o = `FWD_NONE;
        end

        // Forward B priority
        if (ex_hazard_b) begin
            forward_b_o = `FWD_EX;
        end else if (mem_hazard_b) begin
            forward_b_o = `FWD_MEM;
        end else begin
            forward_b_o = `FWD_NONE;
        end
    end

endmodule
