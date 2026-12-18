# =============================================================================
# Synopsys Design Constraints (SDC) for rv32i_soc_top (Sky130 OpenLane/OpenSTA)
# =============================================================================
# Strictly matches top-level ports in rtl/rv32i_soc_top.v:
#   Inputs : clk, rst_n, ext_irq_i, ext_wb_dat_i[31:0], ext_wb_ack_i
#   Outputs: timer_irq_o, ext_wb_adr_o[31:0], ext_wb_dat_o[31:0],
#            ext_wb_sel_o[3:0], ext_wb_we_o, ext_wb_stb_o, ext_wb_cyc_o,
#            retire_valid_o, retire_reg_write_o, retire_pc_o[31:0],
#            retire_inst_o[31:0], retire_rd_o[4:0], retire_wdata_o[31:0]
# =============================================================================

# Parameterized Master Clock (default: 46.0 ns to close falling-edge SRAM half-cycle at SS with buffering margin)
if {[info exists ::env(CLOCK_PERIOD)] && $::env(CLOCK_PERIOD) ne ""} {
    set clk_period [expr {double($::env(CLOCK_PERIOD))}]
} else {
    set clk_period 46.0
}

create_clock -name clk -period $clk_period [get_ports clk]

# Clock Uncertainty & Transition Bounds (Sky130 signoff margins)
set_clock_uncertainty -setup 0.35 [get_clocks clk]
set_clock_uncertainty -hold  0.15 [get_clocks clk]
set_clock_transition 0.20 [get_clocks clk]

# Asynchronous Active-Low Reset (false-path external assertion/release)
set_false_path -from [get_ports rst_n]

# Explicit I/O Port Collections (matching rtl/rv32i_soc_top.v)
set sync_inputs [get_ports { \
    ext_irq_i \
    ext_wb_dat_i \
    ext_wb_ack_i \
}]

set all_in_no_clk [get_ports { \
    rst_n \
    ext_irq_i \
    ext_wb_dat_i \
    ext_wb_ack_i \
}]

set all_out_ports [get_ports { \
    timer_irq_o \
    ext_wb_adr_o \
    ext_wb_dat_o \
    ext_wb_sel_o \
    ext_wb_we_o \
    ext_wb_stb_o \
    ext_wb_cyc_o \
    retire_valid_o \
    retire_reg_write_o \
    retire_pc_o \
    retire_inst_o \
    retire_rd_o \
    retire_wdata_o \
}]

# I/O Timing Budgets (20% max cycle margin = 2.50 ns at 12.5 ns, realistic min hold margin)
set io_delay_max [expr {0.20 * $clk_period}]
set io_delay_min 0.50

set_input_transition 0.15 $all_in_no_clk

set_input_delay  -clock clk -max $io_delay_max $sync_inputs
set_input_delay  -clock clk -min $io_delay_min $sync_inputs
# Keep rst_n false-pathed (line 27) while defining input delay to satisfy check_setup
set_input_delay  -clock clk -max $io_delay_max [get_ports rst_n]
set_input_delay  -clock clk -min $io_delay_min [get_ports rst_n]

set_output_delay -clock clk -max $io_delay_max $all_out_ports
set_output_delay -clock clk -min $io_delay_min $all_out_ports

# Capacitive Output Load (0.0334 pF = 33.4 fF, Sky130 standard OpenLane default)
set_load 0.0334 $all_out_ports
