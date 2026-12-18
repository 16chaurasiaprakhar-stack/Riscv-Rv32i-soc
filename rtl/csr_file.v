`timescale 1ns / 1ps
`include "rv32i_defs.vh"

module csr_file (
    input  wire        clk,
    input  wire        rst_n,

    // CSR Read Port (Execute stage)
    input  wire [11:0] raddr_i,
    output reg  [31:0] rdata_o,

    // CSR Write Port (Writeback stage)
    input  wire        we_i,
    input  wire [11:0] waddr_i,
    input  wire [31:0] wdata_i,

    // Trap Hardware Sequence (Writeback stage)
    input  wire        trap_valid_i,
    input  wire        trap_is_interrupt_i,
    input  wire [30:0] trap_cause_i,
    input  wire [31:0] trap_pc_i,
    input  wire [31:0] trap_val_i,
    input  wire        mret_valid_i,

    // External Interrupt Inputs
    input  wire        timer_irq_i,
    input  wire        ext_irq_i,

    // CSR Status Outputs
    output wire        mstatus_mie_o,
    output wire        mie_mtie_o,
    output wire        mip_mtip_o,
    output wire [31:0] mtvec_o,
    output wire [31:0] mepc_o
);

    // CSR State Registers
    reg        mstatus_mie;
    reg        mstatus_mpie;
    reg        mie_mtie;
    reg [29:0] mtvec_base;
    reg [31:0] mscratch_reg;
    reg [29:0] mepc_base;
    reg [31:0] mcause_reg;
    reg [31:0] mtval_reg;

    // Output assignments
    assign mstatus_mie_o = mstatus_mie;
    assign mie_mtie_o    = mie_mtie;
    assign mip_mtip_o    = timer_irq_i;
    assign mtvec_o       = {mtvec_base, 2'b00};
    assign mepc_o        = {mepc_base, 2'b00};

    // Synchronous Update Logic
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mstatus_mie  <= 1'b0;
            mstatus_mpie <= 1'b0;
            mie_mtie     <= 1'b0;
            mtvec_base   <= 30'd0;
            mscratch_reg <= 32'd0;
            mepc_base    <= 30'd0;
            mcause_reg   <= 32'd0;
            mtval_reg    <= 32'd0;
        end else if (trap_valid_i) begin
            // Hardware trap entry
            mstatus_mpie <= mstatus_mie;
            mstatus_mie  <= 1'b0;
            mepc_base    <= trap_pc_i[31:2];
            mcause_reg   <= {trap_is_interrupt_i, trap_cause_i};
            mtval_reg    <= trap_val_i;
        end else if (mret_valid_i) begin
            // Hardware trap return (mret)
            mstatus_mie  <= mstatus_mpie;
            mstatus_mpie <= 1'b1;
        end else if (we_i) begin
            // Software CSR write from WB
            case (waddr_i)
                `CSR_MSTATUS: begin
                    mstatus_mie  <= wdata_i[3];
                    mstatus_mpie <= wdata_i[7];
                end
                `CSR_MIE: begin
                    mie_mtie     <= wdata_i[7];
                end
                `CSR_MTVEC: begin
                    mtvec_base   <= wdata_i[31:2];
                end
                `CSR_MSCRATCH: begin
                    mscratch_reg <= wdata_i;
                end
                `CSR_MEPC: begin
                    mepc_base    <= wdata_i[31:2];
                end
                `CSR_MCAUSE: begin
                    mcause_reg   <= wdata_i;
                end
                `CSR_MTVAL: begin
                    mtval_reg    <= wdata_i;
                end
                default: ;
            endcase
        end
    end

    // Combinational Read with WB-Stage Forwarding Bypass
    wire bypass_match = we_i && (waddr_i == raddr_i);

    always @(*) begin
        case (raddr_i)
            `CSR_MSTATUS: begin
                rdata_o = {19'd0, 2'b11, 3'd0,
                           (bypass_match) ? wdata_i[7] : mstatus_mpie,
                           3'd0,
                           (bypass_match) ? wdata_i[3] : mstatus_mie,
                           3'd0};
            end
            `CSR_MISA: begin
                rdata_o = 32'h40000100;
            end
            `CSR_MIE: begin
                rdata_o = {24'd0, (bypass_match) ? wdata_i[7] : mie_mtie, 7'd0};
            end
            `CSR_MTVEC: begin
                rdata_o = (bypass_match) ? {wdata_i[31:2], 2'b00} : {mtvec_base, 2'b00};
            end
            `CSR_MSCRATCH: begin
                rdata_o = (bypass_match) ? wdata_i : mscratch_reg;
            end
            `CSR_MEPC: begin
                rdata_o = (bypass_match) ? {wdata_i[31:2], 2'b00} : {mepc_base, 2'b00};
            end
            `CSR_MCAUSE: begin
                rdata_o = (bypass_match) ? wdata_i : mcause_reg;
            end
            `CSR_MTVAL: begin
                rdata_o = (bypass_match) ? wdata_i : mtval_reg;
            end
            `CSR_MIP: begin
                rdata_o = {24'd0, timer_irq_i, 7'd0};
            end
            default: begin
                rdata_o = 32'd0;
            end
        endcase
    end

endmodule
