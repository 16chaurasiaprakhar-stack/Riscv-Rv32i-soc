`ifndef RV32I_DEFS_VH
`define RV32I_DEFS_VH

// Major Opcodes
`define OPCODE_OP       7'b0110011 // R-type
`define OPCODE_OP_IMM   7'b0010011 // I-type arithmetic
`define OPCODE_LOAD     7'b0000011 // Load
`define OPCODE_STORE    7'b0100011 // Store
`define OPCODE_BRANCH   7'b1100011 // B-type branch
`define OPCODE_JAL      7'b1101111 // J-type jump
`define OPCODE_JALR     7'b1100111 // Indirect jump
`define OPCODE_LUI      7'b0110111 // Load upper immediate
`define OPCODE_AUIPC    7'b0010111 // Add upper immediate to PC
`define OPCODE_MISC_MEM 7'b0001111 // FENCE
`define OPCODE_SYSTEM   7'b1110011 // CSR / Environment

// ALU Control Operations (4-bit)
`define ALU_ADD  4'b0000
`define ALU_SUB  4'b0001
`define ALU_SLL  4'b0010
`define ALU_SLT  4'b0011
`define ALU_SLTU 4'b0100
`define ALU_XOR  4'b0101
`define ALU_SRL  4'b0110
`define ALU_SRA  4'b0111
`define ALU_OR   4'b1000
`define ALU_AND  4'b1001

// Branch Funct3
`define BR_BEQ  3'b000
`define BR_BNE  3'b001
`define BR_BLT  3'b100
`define BR_BGE  3'b101
`define BR_BLTU 3'b110
`define BR_BGEU 3'b111

// Forwarding Control
`define FWD_NONE 2'b00
`define FWD_MEM  2'b01 // Forward from MEM/WB
`define FWD_EX   2'b10 // Forward from EX/MEM

// Writeback Source
`define WB_SRC_ALU 2'b00
`define WB_SRC_MEM 2'b01
`define WB_SRC_PC4 2'b10
`define WB_SRC_CSR 2'b11

// CSR Addresses (Machine Mode)
`define CSR_MSTATUS  12'h300
`define CSR_MISA     12'h301
`define CSR_MIE      12'h304
`define CSR_MTVEC    12'h305
`define CSR_MSCRATCH 12'h340
`define CSR_MEPC     12'h341
`define CSR_MCAUSE   12'h342
`define CSR_MTVAL    12'h343
`define CSR_MIP      12'h344

// CSR Instructions Funct3
`define CSR_OP_RW  3'b001
`define CSR_OP_RS  3'b010
`define CSR_OP_RC  3'b011
`define CSR_OP_RWI 3'b101
`define CSR_OP_RSI 3'b110
`define CSR_OP_RCI 3'b111

// Trap Cause Codes
`define TRAP_INST_ADDR_MISALIGNED 31'd0
`define TRAP_ILLEGAL_INST         31'd2
`define TRAP_BREAKPOINT           31'd3
`define TRAP_LOAD_ADDR_MISALIGNED  31'd4
`define TRAP_LOAD_ACCESS_FAULT     31'd5
`define TRAP_STORE_ADDR_MISALIGNED 31'd6
`define TRAP_STORE_ACCESS_FAULT    31'd7
`define TRAP_ECALL_MMODE          31'd11
`define TRAP_TIMER_IRQ            31'd7

`endif
