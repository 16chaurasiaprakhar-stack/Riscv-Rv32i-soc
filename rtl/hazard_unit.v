`timescale 1ns / 1ps

module hazard_unit (
    // ID stage source registers & usage flags
    input  wire        if_id_valid_i,
    input  wire        if_id_rs1_used_i,
    input  wire        if_id_rs2_used_i,
    input  wire [4:0]  if_id_rs1_i,
    input  wire [4:0]  if_id_rs2_i,
    input  wire        if_id_csr_en_i,

    // EX stage load detection
    input  wire        id_ex_mem_read_i,
    input  wire [4:0]  id_ex_rd_i,

    // In-flight CSR write detection (Rule F1 interlock)
    input  wire        id_ex_csr_we_i,
    input  wire        ex_mem_csr_we_i,

    // Branch / Jump resolution in EX
    input  wire        branch_taken_i,
    input  wire        jal_i,
    input  wire        jalr_i,

    // Memory bus wait-state stall in MEM
    input  wire        mem_stall_i,

    // Trap or mret commit flush from WB
    input  wire        trap_flush_i,

    // Pipeline control outputs
    output reg         stall_pc_o,
    output reg         stall_if_id_o,
    output reg         stall_id_ex_o,
    output reg         stall_ex_mem_o,
    output reg         flush_if_id_o,
    output reg         flush_id_ex_o,
    output reg         flush_ex_mem_o,
    output reg         flush_mem_wb_o
);

    wire match_rs1 = if_id_rs1_used_i && (id_ex_rd_i == if_id_rs1_i);
    wire match_rs2 = if_id_rs2_used_i && (id_ex_rd_i == if_id_rs2_i);

    wire load_use_hazard = if_id_valid_i && id_ex_mem_read_i && (id_ex_rd_i != 5'd0) &&
                           (match_rs1 || match_rs2);

    // Rule F1: Stall ID if reading a CSR while a CSR write is in flight
    wire csr_hazard = if_id_valid_i && if_id_csr_en_i && (id_ex_csr_we_i || ex_mem_csr_we_i);

    wire redirect = branch_taken_i || jal_i || jalr_i;

    always @(*) begin
        stall_pc_o     = 1'b0;
        stall_if_id_o  = 1'b0;
        stall_id_ex_o  = 1'b0;
        stall_ex_mem_o = 1'b0;
        flush_if_id_o  = 1'b0;
        flush_id_ex_o  = 1'b0;
        flush_ex_mem_o = 1'b0;
        flush_mem_wb_o = 1'b0;

        if (trap_flush_i) begin
            // Trap commit / mret: flush all in-flight pipeline stages
            flush_if_id_o  = 1'b1;
            flush_id_ex_o  = 1'b1;
            flush_ex_mem_o = 1'b1;
            flush_mem_wb_o = 1'b1;
        end else if (mem_stall_i) begin
            // Wishbone wait-state: freeze IF..MEM and bubble WB
            stall_pc_o     = 1'b1;
            stall_if_id_o  = 1'b1;
            stall_id_ex_o  = 1'b1;
            stall_ex_mem_o = 1'b1;
            flush_mem_wb_o = 1'b1;
        end else if (redirect) begin
            // Control hazard: flush mispredicted / trailing instructions
            flush_if_id_o  = 1'b1;
            flush_id_ex_o  = 1'b1;
        end else if (load_use_hazard || csr_hazard) begin
            // Data hazard stall: freeze PC & decode, bubble execute
            stall_pc_o     = 1'b1;
            stall_if_id_o  = 1'b1;
            flush_id_ex_o  = 1'b1;
        end
    end

endmodule
