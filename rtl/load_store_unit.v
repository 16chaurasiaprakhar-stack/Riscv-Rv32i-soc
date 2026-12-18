`timescale 1ns / 1ps

module load_store_unit (
    input  wire [2:0]  funct3_i,
    input  wire [31:0] addr_i,
    input  wire [31:0] wdata_i,
    input  wire        mem_read_i,
    input  wire        mem_write_i,
    input  wire [31:0] rdata_raw_i,

    output wire [31:0] dmem_addr_o,
    output reg  [31:0] dmem_wdata_o,
    output reg  [3:0]  dmem_sel_o,
    output wire        dmem_we_o,
    output wire        dmem_re_o,
    output reg  [31:0] rdata_formatted_o,
    output wire        misaligned_o
);

    wire [1:0] offset = addr_i[1:0];

    // Misalignment checks
    wire is_word = (funct3_i[1:0] == 2'b10);
    wire is_half = (funct3_i[1:0] == 2'b01);

    assign misaligned_o = (mem_read_i || mem_write_i) &&
                          ((is_word && (offset != 2'b00)) ||
                           (is_half && (offset[0] != 1'b0)));

    // Memory strobes gated by alignment
    assign dmem_we_o   = mem_write_i && !misaligned_o;
    assign dmem_re_o   = mem_read_i  && !misaligned_o;
    assign dmem_addr_o = {addr_i[31:2], 2'b00};

    // Store formatting & byte write mask generation
    always @(*) begin
        dmem_sel_o   = 4'b0000;
        dmem_wdata_o = 32'd0;

        case (funct3_i[1:0])
            2'b00: begin // SB
                case (offset)
                    2'b00: begin dmem_sel_o = 4'b0001; dmem_wdata_o = {24'b0, wdata_i[7:0]}; end
                    2'b01: begin dmem_sel_o = 4'b0010; dmem_wdata_o = {16'b0, wdata_i[7:0], 8'b0}; end
                    2'b10: begin dmem_sel_o = 4'b0100; dmem_wdata_o = {8'b0,  wdata_i[7:0], 16'b0}; end
                    2'b11: begin dmem_sel_o = 4'b1000; dmem_wdata_o = {wdata_i[7:0], 24'b0}; end
                endcase
            end

            2'b01: begin // SH
                case (offset[1])
                    1'b0: begin dmem_sel_o = 4'b0011; dmem_wdata_o = {16'b0, wdata_i[15:0]}; end
                    1'b1: begin dmem_sel_o = 4'b1100; dmem_wdata_o = {wdata_i[15:0], 16'b0}; end
                endcase
            end

            2'b10: begin // SW
                dmem_sel_o   = 4'b1111;
                dmem_wdata_o = wdata_i;
            end

            default: begin
                dmem_sel_o   = 4'b0000;
                dmem_wdata_o = 32'd0;
            end
        endcase
    end

    // Load formatting with sign / zero extension
    always @(*) begin
        case (funct3_i)
            3'b000: begin // LB (signed byte)
                case (offset)
                    2'b00: rdata_formatted_o = {{24{rdata_raw_i[7]}},  rdata_raw_i[7:0]};
                    2'b01: rdata_formatted_o = {{24{rdata_raw_i[15]}}, rdata_raw_i[15:8]};
                    2'b10: rdata_formatted_o = {{24{rdata_raw_i[23]}}, rdata_raw_i[23:16]};
                    2'b11: rdata_formatted_o = {{24{rdata_raw_i[31]}}, rdata_raw_i[31:24]};
                endcase
            end

            3'b100: begin // LBU (unsigned byte)
                case (offset)
                    2'b00: rdata_formatted_o = {24'b0, rdata_raw_i[7:0]};
                    2'b01: rdata_formatted_o = {24'b0, rdata_raw_i[15:8]};
                    2'b10: rdata_formatted_o = {24'b0, rdata_raw_i[23:16]};
                    2'b11: rdata_formatted_o = {24'b0, rdata_raw_i[31:24]};
                endcase
            end

            3'b001: begin // LH (signed halfword)
                case (offset[1])
                    1'b0: rdata_formatted_o = {{16{rdata_raw_i[15]}}, rdata_raw_i[15:0]};
                    1'b1: rdata_formatted_o = {{16{rdata_raw_i[31]}}, rdata_raw_i[31:16]};
                endcase
            end

            3'b101: begin // LHU (unsigned halfword)
                case (offset[1])
                    1'b0: rdata_formatted_o = {16'b0, rdata_raw_i[15:0]};
                    1'b1: rdata_formatted_o = {16'b0, rdata_raw_i[31:16]};
                endcase
            end

            3'b010: begin // LW (word)
                rdata_formatted_o = rdata_raw_i;
            end

            default: begin
                rdata_formatted_o = rdata_raw_i;
            end
        endcase
    end

endmodule
