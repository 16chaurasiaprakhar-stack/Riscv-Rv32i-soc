`timescale 1ns / 1ps
`include "rv32i_defs.vh"

module decoder (
    input  wire [31:0] inst_i,

    output reg  [3:0]  alu_op_o,
    output reg  [1:0]  alu_src_a_o, // 00: rs1, 01: PC, 10: Zero
    output reg         alu_src_b_o, // 0: rs2, 1: Imm
    output reg         reg_write_o,
    output reg         mem_read_o,
    output reg         mem_write_o,
    output reg  [1:0]  wb_src_o,    // 00: ALU, 01: Mem, 10: PC+4, 11: CSR
    output reg         branch_o,
    output reg         jal_o,
    output reg         jalr_o,
    output reg         rs1_used_o,
    output reg         rs2_used_o,
    output reg         illegal_inst_o,

    output reg         csr_en_o,
    output reg  [2:0]  csr_op_o,
    output reg  [11:0] csr_addr_o,
    output reg         csr_is_imm_o,
    output reg         ecall_o,
    output reg         ebreak_o,
    output reg         mret_o
);

    wire [6:0]  opcode  = inst_i[6:0];
    wire [2:0]  funct3  = inst_i[14:12];
    wire [6:0]  funct7  = inst_i[31:25];
    wire [11:0] funct12 = inst_i[31:20];

    always @(*) begin
        // Defaults
        alu_op_o       = `ALU_ADD;
        alu_src_a_o    = 2'b00;
        alu_src_b_o    = 1'b0;
        reg_write_o    = 1'b0;
        mem_read_o     = 1'b0;
        mem_write_o    = 1'b0;
        wb_src_o       = `WB_SRC_ALU;
        branch_o       = 1'b0;
        jal_o          = 1'b0;
        jalr_o         = 1'b0;
        rs1_used_o     = 1'b0;
        rs2_used_o     = 1'b0;
        illegal_inst_o = 1'b0;

        csr_en_o       = 1'b0;
        csr_op_o       = funct3;
        csr_addr_o     = funct12;
        csr_is_imm_o   = funct3[2];
        ecall_o        = 1'b0;
        ebreak_o       = 1'b0;
        mret_o         = 1'b0;

        case (opcode)
            `OPCODE_OP: begin
                reg_write_o = 1'b1;
                alu_src_b_o = 1'b0;
                wb_src_o    = `WB_SRC_ALU;
                rs1_used_o  = 1'b1;
                rs2_used_o  = 1'b1;

                case (funct3)
                    3'b000: begin
                        if (funct7 == 7'b0100000)      alu_op_o = `ALU_SUB;
                        else if (funct7 == 7'b0000000) alu_op_o = `ALU_ADD;
                        else                           illegal_inst_o = 1'b1;
                    end
                    3'b001: begin
                        alu_op_o = `ALU_SLL;
                        if (funct7 != 7'b0000000) illegal_inst_o = 1'b1;
                    end
                    3'b010: begin
                        alu_op_o = `ALU_SLT;
                        if (funct7 != 7'b0000000) illegal_inst_o = 1'b1;
                    end
                    3'b011: begin
                        alu_op_o = `ALU_SLTU;
                        if (funct7 != 7'b0000000) illegal_inst_o = 1'b1;
                    end
                    3'b100: begin
                        alu_op_o = `ALU_XOR;
                        if (funct7 != 7'b0000000) illegal_inst_o = 1'b1;
                    end
                    3'b101: begin
                        if (funct7 == 7'b0100000)      alu_op_o = `ALU_SRA;
                        else if (funct7 == 7'b0000000) alu_op_o = `ALU_SRL;
                        else                           illegal_inst_o = 1'b1;
                    end
                    3'b110: begin
                        alu_op_o = `ALU_OR;
                        if (funct7 != 7'b0000000) illegal_inst_o = 1'b1;
                    end
                    3'b111: begin
                        alu_op_o = `ALU_AND;
                        if (funct7 != 7'b0000000) illegal_inst_o = 1'b1;
                    end
                    default: illegal_inst_o = 1'b1;
                endcase
            end

            `OPCODE_OP_IMM: begin
                reg_write_o = 1'b1;
                alu_src_b_o = 1'b1;
                wb_src_o    = `WB_SRC_ALU;
                rs1_used_o  = 1'b1;
                rs2_used_o  = 1'b0;

                case (funct3)
                    3'b000:  alu_op_o = `ALU_ADD;
                    3'b010:  alu_op_o = `ALU_SLT;
                    3'b011:  alu_op_o = `ALU_SLTU;
                    3'b100:  alu_op_o = `ALU_XOR;
                    3'b110:  alu_op_o = `ALU_OR;
                    3'b111:  alu_op_o = `ALU_AND;
                    3'b001: begin
                        alu_op_o = `ALU_SLL;
                        if (funct7 != 7'b0000000) illegal_inst_o = 1'b1;
                    end
                    3'b101: begin
                        if (funct7 == 7'b0100000)      alu_op_o = `ALU_SRA;
                        else if (funct7 == 7'b0000000) alu_op_o = `ALU_SRL;
                        else                           illegal_inst_o = 1'b1;
                    end
                    default: illegal_inst_o = 1'b1;
                endcase
            end

            `OPCODE_LUI: begin
                reg_write_o = 1'b1;
                alu_src_a_o = 2'b10; // Zero
                alu_src_b_o = 1'b1;  // Imm
                alu_op_o    = `ALU_ADD;
                wb_src_o    = `WB_SRC_ALU;
                rs1_used_o  = 1'b0;
                rs2_used_o  = 1'b0;
            end

            `OPCODE_AUIPC: begin
                reg_write_o = 1'b1;
                alu_src_a_o = 2'b01; // PC
                alu_src_b_o = 1'b1;  // Imm
                alu_op_o    = `ALU_ADD;
                wb_src_o    = `WB_SRC_ALU;
                rs1_used_o  = 1'b0;
                rs2_used_o  = 1'b0;
            end

            `OPCODE_JAL: begin
                reg_write_o = 1'b1;
                jal_o       = 1'b1;
                wb_src_o    = `WB_SRC_PC4;
                rs1_used_o  = 1'b0;
                rs2_used_o  = 1'b0;
            end

            `OPCODE_JALR: begin
                reg_write_o = 1'b1;
                jalr_o      = 1'b1;
                alu_src_a_o = 2'b00; // rs1
                alu_src_b_o = 1'b1;  // Imm
                alu_op_o    = `ALU_ADD;
                wb_src_o    = `WB_SRC_PC4;
                rs1_used_o  = 1'b1;
                rs2_used_o  = 1'b0;
            end

            `OPCODE_BRANCH: begin
                branch_o    = 1'b1;
                alu_src_b_o = 1'b0;
                alu_op_o    = `ALU_SUB;
                rs1_used_o  = 1'b1;
                rs2_used_o  = 1'b1;
            end

            `OPCODE_LOAD: begin
                reg_write_o = 1'b1;
                mem_read_o  = 1'b1;
                alu_src_b_o = 1'b1;
                alu_op_o    = `ALU_ADD;
                wb_src_o    = `WB_SRC_MEM;
                rs1_used_o  = 1'b1;
                rs2_used_o  = 1'b0;
                if (funct3 == 3'b011 || funct3 == 3'b110 || funct3 == 3'b111) begin
                    illegal_inst_o = 1'b1;
                end
            end

            `OPCODE_STORE: begin
                mem_write_o = 1'b1;
                alu_src_b_o = 1'b1;
                alu_op_o    = `ALU_ADD;
                rs1_used_o  = 1'b1;
                rs2_used_o  = 1'b1;
                if (funct3 != 3'b000 && funct3 != 3'b001 && funct3 != 3'b010) begin
                    illegal_inst_o = 1'b1;
                end
            end

            `OPCODE_MISC_MEM: begin
                // FENCE executes as a non-trapping NOP
                rs1_used_o = 1'b0;
                rs2_used_o = 1'b0;
            end

            `OPCODE_SYSTEM: begin
                if (funct3 == 3'b000) begin
                    case (funct12)
                        12'h000: begin
                            ecall_o = 1'b1;
                        end
                        12'h001: begin
                            ebreak_o = 1'b1;
                        end
                        12'h105: begin
                            // WFI executes as a non-trapping NOP
                        end
                        12'h302: begin
                            mret_o = 1'b1;
                        end
                        default: begin
                            illegal_inst_o = 1'b1;
                        end
                    endcase
                end else begin
                    // CSR instructions
                    case (funct3)
                        `CSR_OP_RW, `CSR_OP_RS, `CSR_OP_RC: begin
                            csr_en_o    = 1'b1;
                            reg_write_o = 1'b1;
                            wb_src_o    = `WB_SRC_CSR;
                            rs1_used_o  = 1'b1;
                            rs2_used_o  = 1'b0;
                        end
                        `CSR_OP_RWI, `CSR_OP_RSI, `CSR_OP_RCI: begin
                            csr_en_o    = 1'b1;
                            reg_write_o = 1'b1;
                            wb_src_o    = `WB_SRC_CSR;
                            rs1_used_o  = 1'b0;
                            rs2_used_o  = 1'b0;
                        end
                        default: begin
                            illegal_inst_o = 1'b1;
                        end
                    endcase

                    // Validate CSR address against supported CSRs
                    case (funct12)
                        `CSR_MSTATUS, `CSR_MISA, `CSR_MIE, `CSR_MTVEC,
                        `CSR_MSCRATCH, `CSR_MEPC, `CSR_MCAUSE,
                        `CSR_MTVAL, `CSR_MIP: ;
                        default: illegal_inst_o = 1'b1;
                    endcase
                end
            end

            default: begin
                illegal_inst_o = 1'b1;
            end
        endcase
    end

endmodule
