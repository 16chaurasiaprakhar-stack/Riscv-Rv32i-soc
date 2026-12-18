`timescale 1ns / 1ps

module clint (
    input  wire        clk,
    input  wire        rst_n,

    // Wishbone B4 Slave Interface
    input  wire [31:0] wb_adr_i,
    input  wire [31:0] wb_dat_i,
    input  wire [3:0]  wb_sel_i,
    input  wire        wb_we_i,
    input  wire        wb_stb_i,
    input  wire        wb_cyc_i,
    output reg  [31:0] wb_dat_o,
    output reg         wb_ack_o,

    output wire        timer_irq_o
);

    reg [63:0] mtime;
    reg [63:0] mtimecmp;

    wire active = rst_n && wb_cyc_i && wb_stb_i && !wb_ack_o;

    // Free-running timer & Wishbone synchronous read/write
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mtime    <= 64'd0;
            mtimecmp <= 64'hFFFF_FFFF_FFFF_FFFF;
            wb_dat_o <= 32'd0;
            wb_ack_o <= 1'b0;
        end else begin
            mtime    <= mtime + 64'd1;
            wb_ack_o <= active;

            if (active) begin
                if (wb_we_i) begin
                    case (wb_adr_i[3:2])
                        2'b00: begin // mtime [31:0]
                            if (wb_sel_i[0]) mtime[ 7: 0] <= wb_dat_i[ 7: 0];
                            if (wb_sel_i[1]) mtime[15: 8] <= wb_dat_i[15: 8];
                            if (wb_sel_i[2]) mtime[23:16] <= wb_dat_i[23:16];
                            if (wb_sel_i[3]) mtime[31:24] <= wb_dat_i[31:24];
                        end
                        2'b01: begin // mtime [63:32]
                            if (wb_sel_i[0]) mtime[39:32] <= wb_dat_i[ 7: 0];
                            if (wb_sel_i[1]) mtime[47:40] <= wb_dat_i[15: 8];
                            if (wb_sel_i[2]) mtime[55:48] <= wb_dat_i[23:16];
                            if (wb_sel_i[3]) mtime[63:56] <= wb_dat_i[31:24];
                        end
                        2'b10: begin // mtimecmp [31:0]
                            if (wb_sel_i[0]) mtimecmp[ 7: 0] <= wb_dat_i[ 7: 0];
                            if (wb_sel_i[1]) mtimecmp[15: 8] <= wb_dat_i[15: 8];
                            if (wb_sel_i[2]) mtimecmp[23:16] <= wb_dat_i[23:16];
                            if (wb_sel_i[3]) mtimecmp[31:24] <= wb_dat_i[31:24];
                        end
                        2'b11: begin // mtimecmp [63:32]
                            if (wb_sel_i[0]) mtimecmp[39:32] <= wb_dat_i[ 7: 0];
                            if (wb_sel_i[1]) mtimecmp[47:40] <= wb_dat_i[15: 8];
                            if (wb_sel_i[2]) mtimecmp[55:48] <= wb_dat_i[23:16];
                            if (wb_sel_i[3]) mtimecmp[63:56] <= wb_dat_i[31:24];
                        end
                    endcase
                end else begin
                    case (wb_adr_i[3:2])
                        2'b00:   wb_dat_o <= mtime[31:0];
                        2'b01:   wb_dat_o <= mtime[63:32];
                        2'b10:   wb_dat_o <= mtimecmp[31:0];
                        2'b11:   wb_dat_o <= mtimecmp[63:32];
                        default: wb_dat_o <= 32'd0;
                    endcase
                end
            end
        end
    end

    assign timer_irq_o = (mtime >= mtimecmp);

endmodule
