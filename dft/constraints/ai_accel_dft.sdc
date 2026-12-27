# -----------------------------------------------------------------------------
# DFT Mode Timing Constraints (Scan Shift @ 25 MHz) for `ai_accel_top`
# -----------------------------------------------------------------------------

set sdc_version 2.1

# 25 MHz (40.0 ns) unified scan shift timing with non-overlapping return-to-zero pulse
create_clock -name bus_clk  -period 40.000 -waveform {10.000 20.000} [get_ports bus_clk]
create_clock -name core_clk -period 40.000 -waveform {10.000 20.000} [get_ports core_clk]

set_clock_uncertainty -setup 0.300 [all_clocks]
set_clock_uncertainty -hold  0.120 [all_clocks]

# Force test_mode = 1 (enables reset_sync bypass, core ICG bypass & SRAM shadow bypass)
set_case_analysis 1 [get_ports test_mode]

set_input_delay  -clock bus_clk 5.000 [get_ports {scan_en scan_in*}]
set_output_delay -clock bus_clk 5.000 [get_ports {scan_out*}]
