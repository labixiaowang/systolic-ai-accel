# -----------------------------------------------------------------------------
# Functional Sign-off Timing Constraints (SDC) for `ai_accel_top`
# Process Target: 55nm CMOS
# Clocks        : bus_clk = 100 MHz (10.0 ns), core_clk = 250 MHz (4.0 ns)
# -----------------------------------------------------------------------------

set sdc_version 2.1

# 1. Primary Clock Definitions
create_clock -name bus_clk  -period 10.000 -waveform {0.000 5.000} [get_ports bus_clk]
create_clock -name core_clk -period  4.000 -waveform {0.000 2.000} [get_ports core_clk]

# 2. Asynchronous Clock Domain Grouping (CDC handled via Gray FIFO & 2-FF/Toggle sync)
set_clock_groups -asynchronous \
    -group [get_clocks bus_clk] \
    -group [get_clocks core_clk]

# 3. Clock Uncertainty & Transition Margins (pre-CTS estimates)
set_clock_uncertainty -setup 0.200 [all_clocks]
set_clock_uncertainty -hold  0.080 [all_clocks]
set_clock_transition  0.120 [all_clocks]

# 4. Functional Mode Case Analysis (disable DFT bypasses during functional STA)
set_case_analysis 0 [get_ports test_mode]
set_case_analysis 0 [get_ports scan_en]

# 5. Asynchronous External Resets (synchronized internally via `reset_sync`)
set_false_path -from [get_ports {bus_rst_n core_rst_n}]

# 6. Bus-Domain Synchronous I/O Timing Budgets (30% external budget on 10ns bus_clk)
set bus_excl_ports [get_ports {bus_clk core_clk bus_rst_n core_rst_n test_mode scan_en}]
if {[llength [info commands remove_from_collection]]} {
    # Synopsys DC / PrimeTime / Formality
    set bus_inputs [remove_from_collection [all_inputs] $bus_excl_ports]
} else {
    # OpenSTA (OpenROAD / ORFS) has no collection subtraction: filter the list
    set bus_inputs [all_inputs]
    foreach p $bus_excl_ports {
        set bus_inputs [lsearch -inline -all -not -exact $bus_inputs $p]
    }
}
set bus_outputs [all_outputs]

set_input_delay  -clock bus_clk -max 3.000 $bus_inputs
set_input_delay  -clock bus_clk -min 0.500 $bus_inputs

set_output_delay -clock bus_clk -max 3.000 $bus_outputs
set_output_delay -clock bus_clk -min 0.300 $bus_outputs

# 7. Design Rule Constraints (DRC)
set_max_transition 0.400 [current_design]
set_max_fanout     32    [current_design]
set_load           0.050 $bus_outputs
