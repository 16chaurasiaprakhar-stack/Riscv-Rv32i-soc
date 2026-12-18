`timescale 1ns / 1ps

module regfile (
    input  wire        clk,
    input  wire        rst_n,
    // Read Port 1
    input  wire [4:0]  rs1_addr_i,
    output wire [31:0] rs1_data_o,
    // Read Port 2
    input  wire [4:0]  rs2_addr_i,
    output wire [31:0] rs2_data_o,
    // Write Port
    input  wire        reg_write_i,
    input  wire [4:0]  rd_addr_i,
    input  wire [31:0] rd_data_i
);

    // Pure 1D packed storage avoids unpacked-memory async-reset bugs in Yosys,
    // while keeping rf[31:1] visible to simulation testbenches.
    reg [31*32-1:0] rf_flat;

`ifndef SYNTHESIS
    wire [31:0] rf [31:1];
    genvar gs;
    generate
        for (gs = 1; gs < 32; gs = gs + 1) begin : gen_tb_rf
            assign rf[gs] = rf_flat[(gs-1)*32 +: 32];
        end
    endgenerate
`endif

    reg [31:0] rs1_raw;
    reg [31:0] rs2_raw;
    integer    r_idx;

    always @(*) begin
        rs1_raw = 32'd0;
        rs2_raw = 32'd0;
        for (r_idx = 1; r_idx < 32; r_idx = r_idx + 1) begin
            if ({27'd0, rs1_addr_i} == r_idx) rs1_raw = rf_flat[(r_idx-1)*32 +: 32];
            if ({27'd0, rs2_addr_i} == r_idx) rs2_raw = rf_flat[(r_idx-1)*32 +: 32];
        end
    end

    // Asynchronous read with same-cycle WB bypass, x0 hardwired to zero
    assign rs1_data_o = (rs1_addr_i == 5'd0) ? 32'd0 :
                        (reg_write_i && (rd_addr_i == rs1_addr_i)) ? rd_data_i :
                        rs1_raw;

    assign rs2_data_o = (rs2_addr_i == 5'd0) ? 32'd0 :
                        (reg_write_i && (rd_addr_i == rs2_addr_i)) ? rd_data_i :
                        rs2_raw;

    // Synchronous write with async active-low reset (per-register DFF slices)
    genvar gi;
    generate
        for (gi = 1; gi < 32; gi = gi + 1) begin : gen_rf
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    rf_flat[(gi-1)*32 +: 32] <= 32'd0;
                end else if (reg_write_i && ({27'd0, rd_addr_i} == gi)) begin
                    rf_flat[(gi-1)*32 +: 32] <= rd_data_i;
                end
            end
        end
    endgenerate

endmodule
