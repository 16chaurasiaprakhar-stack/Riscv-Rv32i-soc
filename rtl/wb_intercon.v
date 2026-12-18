`timescale 1ns / 1ps

module wb_intercon (
    // Master Port (from Core)
    input  wire [31:0] m_wb_adr_i,
    input  wire [31:0] m_wb_dat_i,
    input  wire [3:0]  m_wb_sel_i,
    input  wire        m_wb_we_i,
    input  wire        m_wb_stb_i,
    input  wire        m_wb_cyc_i,
    output reg  [31:0] m_wb_dat_o,
    output reg         m_wb_ack_o,
    output wire        m_wb_err_o,

    // Slave 0: Instruction SRAM (0x0000_0000 - 0x0000_03FF)
    output wire [31:0] s0_wb_adr_o,
    output wire [31:0] s0_wb_dat_o,
    output wire [3:0]  s0_wb_sel_o,
    output wire        s0_wb_we_o,
    output reg         s0_wb_stb_o,
    output reg         s0_wb_cyc_o,
    input  wire [31:0] s0_wb_dat_i,
    input  wire        s0_wb_ack_i,

    // Slave 1: Data SRAM (0x0001_0000 - 0x0001_03FF)
    output wire [31:0] s1_wb_adr_o,
    output wire [31:0] s1_wb_dat_o,
    output wire [3:0]  s1_wb_sel_o,
    output wire        s1_wb_we_o,
    output reg         s1_wb_stb_o,
    output reg         s1_wb_cyc_o,
    input  wire [31:0] s1_wb_dat_i,
    input  wire        s1_wb_ack_i,

    // Slave 2: Peripheral / CLINT (0xF000_0000 - 0xF000_000F)
    output wire [31:0] s2_wb_adr_o,
    output wire [31:0] s2_wb_dat_o,
    output wire [3:0]  s2_wb_sel_o,
    output wire        s2_wb_we_o,
    output reg         s2_wb_stb_o,
    output reg         s2_wb_cyc_o,
    input  wire [31:0] s2_wb_dat_i,
    input  wire        s2_wb_ack_i
);

    // Shared bus lines
    assign s0_wb_adr_o = m_wb_adr_i;
    assign s0_wb_dat_o = m_wb_dat_i;
    assign s0_wb_sel_o = m_wb_sel_i;
    assign s0_wb_we_o  = m_wb_we_i;

    assign s1_wb_adr_o = m_wb_adr_i;
    assign s1_wb_dat_o = m_wb_dat_i;
    assign s1_wb_sel_o = m_wb_sel_i;
    assign s1_wb_we_o  = m_wb_we_i;

    assign s2_wb_adr_o = m_wb_adr_i;
    assign s2_wb_dat_o = m_wb_dat_i;
    assign s2_wb_sel_o = m_wb_sel_i;
    assign s2_wb_we_o  = m_wb_we_i;

    // Address decode
    wire sel_s0 = (m_wb_adr_i[31:10] == 22'd0);
    wire sel_s1 = (m_wb_adr_i[31:10] == 22'h000040);
    wire sel_s2 = (m_wb_adr_i[31:4]  == 28'hF000000);

    assign m_wb_err_o = (m_wb_cyc_i && m_wb_stb_i) && !(sel_s0 || sel_s1 || sel_s2);

    always @(*) begin
        s0_wb_stb_o = 1'b0;
        s0_wb_cyc_o = 1'b0;
        s1_wb_stb_o = 1'b0;
        s1_wb_cyc_o = 1'b0;
        s2_wb_stb_o = 1'b0;
        s2_wb_cyc_o = 1'b0;
        m_wb_dat_o  = 32'd0;
        m_wb_ack_o  = 1'b0;

        if (sel_s0) begin
            s0_wb_stb_o = m_wb_stb_i;
            s0_wb_cyc_o = m_wb_cyc_i;
            m_wb_dat_o  = s0_wb_dat_i;
            m_wb_ack_o  = s0_wb_ack_i;
        end else if (sel_s1) begin
            s1_wb_stb_o = m_wb_stb_i;
            s1_wb_cyc_o = m_wb_cyc_i;
            m_wb_dat_o  = s1_wb_dat_i;
            m_wb_ack_o  = s1_wb_ack_i;
        end else if (sel_s2) begin
            s2_wb_stb_o = m_wb_stb_i;
            s2_wb_cyc_o = m_wb_cyc_i;
            m_wb_dat_o  = s2_wb_dat_i;
            m_wb_ack_o  = s2_wb_ack_i;
        end
    end

endmodule
