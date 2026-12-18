`timescale 1ns / 1ps
`include "rv32i_defs.vh"

module imm_gen (
    input  wire [31:0] inst_i,
    output reg  [31:0] imm_o
);

    wire [6:0] opcode = inst_i[6:0];

    always @(*) begin
        case (opcode)
            `OPCODE_OP_IMM,
            `OPCODE_LOAD,
            `OPCODE_JALR: begin
                // I-type
                imm_o = {{20{inst_i[31]}}, inst_i[31:20]};
            end

            `OPCODE_STORE: begin
                // S-type
                imm_o = {{20{inst_i[31]}}, inst_i[31:25], inst_i[11:7]};
            end

            `OPCODE_BRANCH: begin
                // B-type
                imm_o = {{20{inst_i[31]}}, inst_i[7], inst_i[30:25], inst_i[11:8], 1'b0};
            end

            `OPCODE_LUI,
            `OPCODE_AUIPC: begin
                // U-type
                imm_o = {inst_i[31:12], 12'b0};
            end

            `OPCODE_JAL: begin
                // J-type
                imm_o = {{12{inst_i[31]}}, inst_i[19:12], inst_i[20], inst_i[30:21], 1'b0};
            end

            `OPCODE_SYSTEM: begin
                // CSR immediate (zimm in rs1 field)
                imm_o = {27'd0, inst_i[19:15]};
            end

            default: begin
                imm_o = 32'd0;
            end
        endcase
    end

endmodule
