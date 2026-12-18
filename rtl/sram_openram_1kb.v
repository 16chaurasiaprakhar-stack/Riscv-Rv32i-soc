`timescale 1ns / 1ps

module sram_openram_1kb (
    // Port 0: Read/Write (Data SRAM)
    input  wire        clk0,
    input  wire        csb0,       // active low chip select
    input  wire        web0,       // active low write enable
    input  wire [3:0]  wmask0,     // byte write masks
    input  wire [7:0]  addr0,      // 256 words
    input  wire [31:0] din0,
    output reg  [31:0] dout0,

    // Port 1: Read-only (Instruction SRAM)
    input  wire        clk1,
    input  wire        csb1,       // active low chip select
    input  wire [7:0]  addr1,
    output reg  [31:0] dout1
);

    reg [31:0] mem [0:255];
    integer i;

    initial begin
        for (i = 0; i < 256; i = i + 1) begin
            mem[i] = 32'd0;
        end
        dout0 = 32'd0;
        dout1 = 32'h00000013;
    end

    // Port 0: Synchronous byte-masked write / 1-cycle synchronous read
    always @(posedge clk0) begin
        if (!csb0) begin
            if (!web0) begin
                if (wmask0[0]) mem[addr0][ 7: 0] <= din0[ 7: 0];
                if (wmask0[1]) mem[addr0][15: 8] <= din0[15: 8];
                if (wmask0[2]) mem[addr0][23:16] <= din0[23:16];
                if (wmask0[3]) mem[addr0][31:24] <= din0[31:24];
            end else begin
                dout0 <= mem[addr0];
            end
        end
    end

    // Port 1: 1-cycle synchronous read
    always @(posedge clk1) begin
        if (!csb1) begin
            dout1 <= mem[addr1];
        end
    end

endmodule
