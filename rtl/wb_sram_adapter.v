`timescale 1ns / 1ps

module wb_sram_adapter (
    input  wire        wb_clk_i,
    input  wire        wb_rst_n_i,

    // Wishbone B4 Slave Interface
    input  wire [31:0] wb_adr_i,
    input  wire [31:0] wb_dat_i,
    input  wire [3:0]  wb_sel_i,
    input  wire        wb_we_i,
    input  wire        wb_stb_i,
    input  wire        wb_cyc_i,
    output wire [31:0] wb_dat_o,
    output reg         wb_ack_o
);

    wire active = wb_rst_n_i && wb_cyc_i && wb_stb_i && !wb_ack_o;

    // OpenRAM Port 0 interface
    wire        csb0   = ~active;
    wire        web0   = ~(active && wb_we_i);
    wire [3:0]  wmask0 = wb_sel_i;
    wire [7:0]  addr0  = wb_adr_i[9:2]; // 256-word address
    wire [31:0] din0   = wb_dat_i;
    wire [31:0] dout0;

    sram_openram_1kb u_sram (
        .clk0(wb_clk_i),
        .csb0(csb0),
        .web0(web0),
        .wmask0(wmask0),
        .addr0(addr0),
        .din0(din0),
        .dout0(dout0),

        .clk1(wb_clk_i),
        .csb1(1'b1),
        .addr1(8'd0),
        .dout1()
    );

    always @(posedge wb_clk_i or negedge wb_rst_n_i) begin
        if (!wb_rst_n_i) begin
            wb_ack_o <= 1'b0;
        end else begin
            wb_ack_o <= active;
        end
    end

    assign wb_dat_o = dout0;

endmodule
