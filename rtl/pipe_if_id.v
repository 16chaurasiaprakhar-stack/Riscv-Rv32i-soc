`timescale 1ns / 1ps

module pipe_if_id (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        stall_i,
    input  wire        flush_i,

    input  wire [31:0] pc_i,
    input  wire [31:0] inst_i,

    output reg  [31:0] pc_o,
    output wire [31:0] inst_o,
    output reg         valid_o
);

    localparam [31:0] NOP = 32'h00000013; // addi x0, x0, 0

    reg        hold_valid;
    reg [31:0] hold_inst;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pc_o       <= 32'd0;
            valid_o    <= 1'b0;
            hold_valid <= 1'b0;
            hold_inst  <= NOP;
        end else if (flush_i) begin
            pc_o       <= 32'd0;
            valid_o    <= 1'b0;
            hold_valid <= 1'b0;
            hold_inst  <= NOP;
        end else if (stall_i) begin
            if (!hold_valid) begin
                hold_valid <= 1'b1;
                hold_inst  <= inst_i;
            end
        end else begin
            pc_o       <= pc_i;
            valid_o    <= 1'b1;
            hold_valid <= 1'b0;
        end
    end

    assign inst_o = (!valid_o) ? NOP : (hold_valid ? hold_inst : inst_i);

endmodule
