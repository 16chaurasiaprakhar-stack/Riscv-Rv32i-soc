`timescale 1ns / 1ps
`include "rv32i_defs.vh"

module alu (
    input  wire [31:0] a_i,
    input  wire [31:0] b_i,
    input  wire [3:0]  alu_op_i,
    output reg  [31:0] result_o,
    output wire        zero_o
);

    always @(*) begin
        case (alu_op_i)
            `ALU_ADD:  result_o = a_i + b_i;
            `ALU_SUB:  result_o = a_i - b_i;
            `ALU_SLL:  result_o = a_i << b_i[4:0];
            `ALU_SLT:  result_o = ($signed(a_i) < $signed(b_i)) ? 32'd1 : 32'd0;
            `ALU_SLTU: result_o = (a_i < b_i) ? 32'd1 : 32'd0;
            `ALU_XOR:  result_o = a_i ^ b_i;
            `ALU_SRL:  result_o = a_i >> b_i[4:0];
            `ALU_SRA:  result_o = $signed(a_i) >>> b_i[4:0];
            `ALU_OR:   result_o = a_i | b_i;
            `ALU_AND:  result_o = a_i & b_i;
            default:   result_o = 32'd0;
        endcase
    end

    assign zero_o = (result_o == 32'd0);

endmodule
