# =============================================================================
# Multi-Corner Static Timing Analysis (OpenSTA) for rv32i_soc_top
# =============================================================================
# Parameterized 3-Corner Signoff:
#   Corner 1: ss_100C_1v60  (Slow   - Setup critical)
#   Corner 2: ff_n40C_1v95  (Fast   - Hold critical)
#   Corner 3: tt_025C_1v80  (Typical - Clock skew & nominal Fmax summary)
#
# Required / Optional Environment Variables:
#   NETLIST_V    : Path to gate-level Verilog netlist (REQUIRED)
#   PDK_ROOT     : Sky130 PDK root directory (REQUIRED unless STD_LIB_* set)
#   PDK          : PDK variant (default: sky130A)
#   SDC_FILE     : SDC file (default: <DESIGN_DIR>/constraints/rv32i_soc_top.sdc)
#   SPEF_FILE    : Optional routed parasitic SPEF file
#   CLOCK_PERIOD : Clock period in ns (default: 10.0)
#   SRAM_LIB_SS  : Optional OpenRAM macro liberty at ss_100C_1v60
#   SRAM_LIB_FF  : Optional OpenRAM macro liberty at ff_n40C_1v95
#   SRAM_LIB_TT  : Optional OpenRAM macro liberty at tt_025C_1v80
#   STA_STRICT   : Set to 1 to exit non-zero on any setup/hold WNS < 0
# =============================================================================

set DESIGN_DIR  [file normalize [file join [file dirname [info script]] ".."]]
set DESIGN_NAME [expr {[info exists ::env(DESIGN_NAME)] && $::env(DESIGN_NAME) ne "" ? $::env(DESIGN_NAME) : "rv32i_soc_top"}]
set PDK_VARIANT [expr {[info exists ::env(PDK)] && $::env(PDK) ne "" ? $::env(PDK) : "sky130A"}]
set SDC_FILE    [expr {[info exists ::env(SDC_FILE)] && $::env(SDC_FILE) ne "" ? $::env(SDC_FILE) : "$DESIGN_DIR/constraints/rv32i_soc_top.sdc"}]
set CLK_PERIOD  [expr {[info exists ::env(CLOCK_PERIOD)] && $::env(CLOCK_PERIOD) ne "" ? double($::env(CLOCK_PERIOD)) : 10.0}]
set STA_STRICT  [expr {[info exists ::env(STA_STRICT)] && $::env(STA_STRICT) eq "1" ? 1 : 0}]

if {![info exists ::env(NETLIST_V)] || $::env(NETLIST_V) eq ""} {
    puts stderr "\[ERROR\] NETLIST_V environment variable must point to synthesized/routed netlist."
    exit 2
}
set NETLIST_V $::env(NETLIST_V)
if {![file exists $NETLIST_V]} {
    puts stderr "\[ERROR\] Netlist not found: $NETLIST_V"
    exit 2
}
if {![file exists $SDC_FILE]} {
    puts stderr "\[ERROR\] SDC file not found: $SDC_FILE"
    exit 2
}

proc resolve_std_lib {env_override corner_suffix pdk_root pdk_variant} {
    if {[info exists ::env($env_override)] && $::env($env_override) ne ""} {
        return $::env($env_override)
    }
    if {$pdk_root eq ""} {
        return ""
    }
    set candidates [list \
        "$pdk_root/$pdk_variant/libs.ref/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__${corner_suffix}.lib" \
        "$pdk_root/$pdk_variant/libs.ref/sky130_fd_sc_hd/timing/sky130_fd_sc_hd__${corner_suffix}.lib" \
    ]
    foreach cand $candidates {
        if {[file exists $cand]} {
            return $cand
        }
    }
    return ""
}

set pdk_root [expr {[info exists ::env(PDK_ROOT)] ? $::env(PDK_ROOT) : ""}]
set std_lib_ss [resolve_std_lib "STD_LIB_SS" "ss_100C_1v60" $pdk_root $PDK_VARIANT]
set std_lib_ff [resolve_std_lib "STD_LIB_FF" "ff_n40C_1v95" $pdk_root $PDK_VARIANT]
set std_lib_tt [resolve_std_lib "STD_LIB_TT" "tt_025C_1v80" $pdk_root $PDK_VARIANT]

foreach {lbl path} [list "SS (ss_100C_1v60)" $std_lib_ss "FF (ff_n40C_1v95)" $std_lib_ff "TT (tt_025C_1v80)" $std_lib_tt] {
    if {$path eq "" || ![file exists $path]} {
        puts stderr "\[ERROR\] Missing sky130_fd_sc_hd liberty for $lbl. Set PDK_ROOT or STD_LIB_*."
        exit 2
    }
}

puts "================================================================="
puts "  MULTI-CORNER STA RUN: $DESIGN_NAME"
puts "  Netlist      : $NETLIST_V"
puts "  SDC          : $SDC_FILE"
puts "  Target Clock : [format %.3f $CLK_PERIOD] ns ([format %.2f [expr {1000.0 / $CLK_PERIOD}]] MHz)"
puts "================================================================="

define_corners ss ff tt

# Load standard-cell libraries per corner
read_liberty -corner ss $std_lib_ss
read_liberty -corner ff $std_lib_ff
read_liberty -corner tt $std_lib_tt

# Load OpenRAM macro liberty files per corner (falling back to TT if PDK provides TT-only SRAM .lib)
set sram_lib_tt_default ""
if {$pdk_root ne ""} {
    set _sram_cand "$pdk_root/$PDK_VARIANT/libs.ref/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib"
    if {[file exists $_sram_cand]} {
        set sram_lib_tt_default $_sram_cand
    }
}
if {$sram_lib_tt_default eq "" && [file exists "/home/lab-user/.volare/sky130A/libs.ref/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib"]} {
    set sram_lib_tt_default "/home/lab-user/.volare/sky130A/libs.ref/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib"
}
set sram_lib_tt [expr {[info exists ::env(SRAM_LIB_TT)] && $::env(SRAM_LIB_TT) ne "" ? $::env(SRAM_LIB_TT) : $sram_lib_tt_default}]

foreach {corner_name env_var} {ss SRAM_LIB_SS ff SRAM_LIB_FF tt SRAM_LIB_TT} {
    if {[info exists ::env($env_var)] && $::env($env_var) ne ""} {
        if {[file exists $::env($env_var)]} {
            puts "\[INFO\] Loading macro liberty ($corner_name): $::env($env_var)"
            read_liberty -corner $corner_name $::env($env_var)
        } else {
            puts "\[WARN\] $env_var specified but missing: $::env($env_var)"
        }
    } elseif {$sram_lib_tt ne "" && [file exists $sram_lib_tt]} {
        if {$corner_name eq "tt"} {
            puts "\[INFO\] Loading default TT macro liberty (tt): $sram_lib_tt"
        } else {
            puts "\[WARN\] $env_var not set (PDK provides TT-only SRAM lib); using TT macro liberty as proxy at corner $corner_name."
        }
        read_liberty -corner $corner_name $sram_lib_tt
    } else {
        puts "\[WARN\] No SRAM liberty available for corner $corner_name; macro timing treated as blackbox."
    }
}

read_verilog $NETLIST_V
link_design $DESIGN_NAME
read_sdc $SDC_FILE

if {[info exists ::env(SPEF_FILE)] && $::env(SPEF_FILE) ne ""} {
    if {[file exists $::env(SPEF_FILE)]} {
        puts "\[INFO\] Reading RC parasitics (SPEF): $::env(SPEF_FILE)"
        read_spef $::env(SPEF_FILE)
    } else {
        puts "\[WARN\] SPEF_FILE set but missing: $::env(SPEF_FILE)"
    }
} else {
    puts "\[INFO\] SPEF_FILE not set; running pre-RC / wireload STA."
}

# -----------------------------------------------------------------------------
# CORNER 1: SLOW (ss_100C_1v60) — Setup Signoff
# -----------------------------------------------------------------------------
puts "\n\[CORNER 1/3\] Setup Check at SLOW Corner (ss_100C_1v60)"
report_checks -corner ss -path_delay max -fields {slew cap input nets fanout} -digits 3
if {[catch {report_worst_slack -corner ss -max}]} {
    catch {report_worst_slack -max}
}
if {[catch {report_wns -corner ss}]} { catch {report_wns} }
if {[catch {report_tns -corner ss}]} { catch {report_tns} }

set wns_ss "N/A"
if {![catch {set wns_ss [sta::worst_slack -corner ss -max]}]} {
    # OpenSTA >= 2.x returns worst_slack in time units (ns for Sky130)
} elseif {![catch {set wns_ss [sta::worst_slack_cmd "max"]}]} {
    # Fallback
}

# -----------------------------------------------------------------------------
# CORNER 2: FAST (ff_n40C_1v95) — Hold Signoff
# -----------------------------------------------------------------------------
puts "\n\[CORNER 2/3\] Hold Check at FAST Corner (ff_n40C_1v95)"
report_checks -corner ff -path_delay min -fields {slew cap input nets fanout} -digits 3
if {[catch {report_worst_slack -corner ff -min}]} {
    catch {report_worst_slack -min}
}
if {[catch {report_wns -corner ff}]} { catch {report_wns} }
if {[catch {report_tns -corner ff}]} { catch {report_tns} }

set wns_ff "N/A"
if {[catch {set wns_ff [sta::worst_slack -corner ff -min]}]} {
    catch {set wns_ff [sta::worst_slack_cmd "min"]}
}

# -----------------------------------------------------------------------------
# CORNER 3: TYPICAL (tt_025C_1v80) — Nominal Paths, Clock Skew & Fmax
# -----------------------------------------------------------------------------
puts "\n\[CORNER 3/3\] Nominal Timing & Clock Skew at TYPICAL Corner (tt_025C_1v80)"
report_checks -corner tt -path_delay max -digits 3
if {[catch {report_worst_slack -corner tt -max}]} {
    catch {report_worst_slack -max}
}
catch {report_clock_skew -corner tt -digits 3}

set fmax_str "N/A"
if {[string is double -strict $wns_ss]} {
    set eff_period [expr {$CLK_PERIOD - $wns_ss}]
    if {$eff_period > 0.0} {
        set fmax_mhz [expr {1000.0 / $eff_period}]
        set fmax_str [format "%.2f MHz (effective min period = %.3f ns)" $fmax_mhz $eff_period]
    }
}

puts "\n================================================================="
puts "  MULTI-CORNER STA SUMMARY ($DESIGN_NAME)"
puts "  Target Period : [format %.3f $CLK_PERIOD] ns"
puts "  SS Setup WNS  : $wns_ss ns"
puts "  FF Hold  WNS  : $wns_ff ns"
puts "  Est. SS Fmax  : $fmax_str"
puts "=================================================================\n"

if {$STA_STRICT} {
    set failed 0
    if {[string is double -strict $wns_ss] && $wns_ss < 0.0} {
        puts stderr "\[FAIL\] Setup violation at ss_100C_1v60 (WNS = $wns_ss ns)"
        set failed 1
    }
    if {[string is double -strict $wns_ff] && $wns_ff < 0.0} {
        puts stderr "\[FAIL\] Hold violation at ff_n40C_1v95 (WNS = $wns_ff ns)"
        set failed 1
    }
    if {$failed} {
        exit 1
    }
}

exit 0
