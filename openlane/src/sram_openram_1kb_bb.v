/// sta-blackbox
`timescale 1ns / 1ps

// =============================================================================
// Blackbox Synthesis / OpenSTA Stub for sky130_sram_1kbyte_1rw1r_32x256_8
// =============================================================================
// Matches /home/lab-user/.volare/sky130A/libs.ref/sky130_sram_macros/verilog/
// sky130_sram_1kbyte_1rw1r_32x256_8.v port-for-port (256 x 32-bit, 1 KB 1RW+1R)
// verified during NIELIT Gate 0 (479.78 x 397.5 um, 1306/1306 5nm LEF grid).
// =============================================================================

(* blackbox *)
module sky130_sram_1kbyte_1rw1r_32x256_8 (
`ifdef USE_POWER_PINS
    inout vccd1,
    inout vssd1,
`endif
    // Port 0: Read/Write
    input  wire        clk0,
    input  wire        csb0,
    input  wire        web0,
    input  wire [3:0]  wmask0,
    input  wire [7:0]  addr0,
    input  wire [31:0] din0,
    output wire [31:0] dout0,

    // Port 1: Read-only
    input  wire        clk1,
    input  wire        csb1,
    input  wire [7:0]  addr1,
    output wire [31:0] dout1
);

endmodule
