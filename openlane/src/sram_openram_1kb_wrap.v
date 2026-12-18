`timescale 1ns / 1ps

// =============================================================================
// OpenLane Synthesis Structural Wrapper for sram_openram_1kb
// =============================================================================
// Maps the simulation module name `sram_openram_1kb` (instantiated in
// rtl/rv32i_soc_top.v and rtl/wb_sram_adapter.v) cleanly onto the Sky130
// PDK dual-port OpenRAM macro `sky130_sram_1kbyte_1rw1r_32x256_8` without
// modifying verified Phase 1-4 simulation files.
// =============================================================================

module sram_openram_1kb (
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

    sky130_sram_1kbyte_1rw1r_32x256_8 u_macro (
        .clk0   (clk0),
        .csb0   (csb0),
        .web0   (web0),
        .wmask0 (wmask0),
        .addr0  (addr0),
        .din0   (din0),
        .dout0  (dout0),
        .clk1   (clk1),
        .csb1   (csb1),
        .addr1  (addr1),
        .dout1  (dout1)
    );

endmodule
