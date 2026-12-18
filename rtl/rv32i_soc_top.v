`timescale 1ns / 1ps
`include "rv32i_defs.vh"

module rv32i_soc_top (
    input  wire        clk,
    input  wire        rst_n,

    // External Interrupt Input (Stub tied to 0 per Rule F4)
    input  wire        ext_irq_i,
    output wire        timer_irq_o,

    // External Wishbone / Diagnostic Interface (Slave 2 tap)
    output wire [31:0] ext_wb_adr_o,
    output wire [31:0] ext_wb_dat_o,
    output wire [3:0]  ext_wb_sel_o,
    output wire        ext_wb_we_o,
    output wire        ext_wb_stb_o,
    output wire        ext_wb_cyc_o,
    input  wire [31:0] ext_wb_dat_i,
    input  wire        ext_wb_ack_i,

    // Instruction retirement probe for verification
    output wire        retire_valid_o,
    output wire        retire_reg_write_o,
    output wire [31:0] retire_pc_o,
    output wire [31:0] retire_inst_o,
    output wire [4:0]  retire_rd_o,
    output wire [31:0] retire_wdata_o
);

    // Core Instruction Memory Bus
    wire [31:0] imem_addr;
    wire [31:0] imem_inst;

    // Core Data Memory Bus
    wire [31:0] dmem_addr;
    wire [31:0] dmem_wdata;
    wire [3:0]  dmem_sel;
    wire        dmem_we;
    wire        dmem_re;
    wire [2:0]  dmem_funct3;
    wire        dmem_misaligned;
    wire [31:0] dmem_rdata;

    // Wishbone Master Wires
    wire        wb_m_cyc = dmem_we || dmem_re;
    wire        wb_m_stb = dmem_we || dmem_re;
    wire [31:0] wb_m_dat_r;
    wire        wb_m_ack;
    wire        wb_m_err;

    // Wishbone Slave 0 (I-SRAM write/read port)
    wire [31:0] s0_adr;
    wire [31:0] s0_dat_w;
    wire [3:0]  s0_sel;
    wire        s0_we;
    wire        s0_stb;
    wire        s0_cyc;
    wire [31:0] s0_dat_r;
    reg         s0_ack_reg;
    wire        s0_active = rst_n && s0_cyc && s0_stb && !s0_ack_reg;
    wire        s0_ack    = s0_ack_reg;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s0_ack_reg <= 1'b0;
        end else begin
            s0_ack_reg <= s0_active;
        end
    end

    // Wishbone Slave 1 (D-SRAM)
    wire [31:0] s1_adr;
    wire [31:0] s1_dat_w;
    wire [3:0]  s1_sel;
    wire        s1_we;
    wire        s1_stb;
    wire        s1_cyc;
    wire [31:0] s1_dat_r;
    wire        s1_ack;

    // Wishbone Slave 2 (CLINT Timer: 0xF000_0000 - 0xF000_000F)
    wire [31:0] s2_adr;
    wire [31:0] s2_dat_w;
    wire [3:0]  s2_sel;
    wire        s2_we;
    wire        s2_stb;
    wire        s2_cyc;
    wire [31:0] s2_dat_r;
    wire        s2_ack;
    wire        clint_timer_irq;

    assign timer_irq_o  = clint_timer_irq;
    assign ext_wb_adr_o = s2_adr;
    assign ext_wb_dat_o = s2_dat_w;
    assign ext_wb_sel_o = s2_sel;
    assign ext_wb_we_o  = s2_we;
    assign ext_wb_stb_o = s2_stb;
    assign ext_wb_cyc_o = s2_cyc;

    // RV32I Pipelined CPU Core with CSR & Trap Engine
    rv32i_core u_core (
        .clk(clk),
        .rst_n(rst_n),

        .imem_addr_o(imem_addr),
        .imem_inst_i(imem_inst),

        .dmem_addr_o(dmem_addr),
        .dmem_wdata_o(dmem_wdata),
        .dmem_sel_o(dmem_sel),
        .dmem_we_o(dmem_we),
        .dmem_re_o(dmem_re),
        .dmem_funct3_o(dmem_funct3),
        .dmem_misaligned_o(dmem_misaligned),
        .dmem_rdata_i(dmem_rdata),
        .dmem_ack_i(wb_m_ack),
        .dmem_err_i(wb_m_err),

        .timer_irq_i(clint_timer_irq),
        .ext_irq_i(ext_irq_i),

        .retire_valid_o(retire_valid_o),
        .retire_reg_write_o(retire_reg_write_o),
        .retire_pc_o(retire_pc_o),
        .retire_inst_o(retire_inst_o),
        .retire_rd_o(retire_rd_o),
        .retire_wdata_o(retire_wdata_o)
    );

    assign dmem_rdata = wb_m_dat_r;

    // Wishbone B4 Crossbar Router
    wb_intercon u_intercon (
        .m_wb_adr_i(dmem_addr),
        .m_wb_dat_i(dmem_wdata),
        .m_wb_sel_i(dmem_sel),
        .m_wb_we_i(dmem_we),
        .m_wb_stb_i(wb_m_stb),
        .m_wb_cyc_i(wb_m_cyc),
        .m_wb_dat_o(wb_m_dat_r),
        .m_wb_ack_o(wb_m_ack),
        .m_wb_err_o(wb_m_err),

        // Slave 0: Instruction SRAM
        .s0_wb_adr_o(s0_adr),
        .s0_wb_dat_o(s0_dat_w),
        .s0_wb_sel_o(s0_sel),
        .s0_wb_we_o(s0_we),
        .s0_wb_stb_o(s0_stb),
        .s0_wb_cyc_o(s0_cyc),
        .s0_wb_dat_i(s0_dat_r),
        .s0_wb_ack_i(s0_ack),

        // Slave 1: Data SRAM
        .s1_wb_adr_o(s1_adr),
        .s1_wb_dat_o(s1_dat_w),
        .s1_wb_sel_o(s1_sel),
        .s1_wb_we_o(s1_we),
        .s1_wb_stb_o(s1_stb),
        .s1_wb_cyc_o(s1_cyc),
        .s1_wb_dat_i(s1_dat_r),
        .s1_wb_ack_i(s1_ack),

        // Slave 2: CLINT Timer
        .s2_wb_adr_o(s2_adr),
        .s2_wb_dat_o(s2_dat_w),
        .s2_wb_sel_o(s2_sel),
        .s2_wb_we_o(s2_we),
        .s2_wb_stb_o(s2_stb),
        .s2_wb_cyc_o(s2_cyc),
        .s2_wb_dat_i(s2_dat_r),
        .s2_wb_ack_i(s2_ack)
    );

    // Dedicated 1KB Instruction SRAM (OpenRAM Macro)
    sram_openram_1kb u_imem_sram (
        // Port 0: Bus programming / read
        .clk0(clk),
        .csb0(~s0_active),
        .web0(~(s0_active && s0_we)),
        .wmask0(s0_sel),
        .addr0(s0_adr[9:2]),
        .din0(s0_dat_w),
        .dout0(s0_dat_r),

        // Port 1: Fetch
        .clk1(clk),
        .csb1(1'b0),
        .addr1(imem_addr[9:2]),
        .dout1(imem_inst)
    );

    // Dedicated 1KB Data SRAM (OpenRAM Macro with Wishbone Adapter)
    wb_sram_adapter u_dmem_sram (
        .wb_clk_i(clk),
        .wb_rst_n_i(rst_n),
        .wb_adr_i(s1_adr),
        .wb_dat_i(s1_dat_w),
        .wb_sel_i(s1_sel),
        .wb_we_i(s1_we),
        .wb_stb_i(s1_stb),
        .wb_cyc_i(s1_cyc),
        .wb_dat_o(s1_dat_r),
        .wb_ack_o(s1_ack)
    );

    // Core Local Interruptor (CLINT) Timer
    clint u_clint (
        .clk(clk),
        .rst_n(rst_n),
        .wb_adr_i(s2_adr),
        .wb_dat_i(s2_dat_w),
        .wb_sel_i(s2_sel),
        .wb_we_i(s2_we),
        .wb_stb_i(s2_stb),
        .wb_cyc_i(s2_cyc),
        .wb_dat_o(s2_dat_r),
        .wb_ack_o(s2_ack),
        .timer_irq_o(clint_timer_irq)
    );

endmodule
