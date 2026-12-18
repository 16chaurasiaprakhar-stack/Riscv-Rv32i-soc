`timescale 1ns / 1ps
`include "rv32i_defs.vh"

module branch_unit (
    input  wire [2:0]  funct3_i,
    input  wire [31:0] a_i,
    input  wire [31:0] b_i,
    output reg         branch_taken_o
);

    always @(*) begin
        case (funct3_i)
            `BR_BEQ:  branch_taken_o = (a_i == b_i);
            `BR_BNE:  branch_taken_o = (a_i != b_i);
            `BR_BLT:  branch_taken_o = ($signed(a_i) < $signed(b_i));
            `BR_BGE:  branch_taken_o = ($signed(a_i) >= $signed(b_i));
            `BR_BLTU: branch_taken_o = (a_i < b_i);
            `BR_BGEU: branch_taken_o = (a_i >= b_i);
            default:  branch_taken_o = 1'b0;
        endcase
    end

endmodule
