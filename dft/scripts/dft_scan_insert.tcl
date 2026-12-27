# -----------------------------------------------------------------------------
# Phase 4: Synopsys DFT Compiler Full-Scan Insertion Script for `ai_accel_top`
# Run: dc_shell -f dft/scripts/dft_scan_insert.tcl | tee reports/dft_insert.log
# -----------------------------------------------------------------------------

set TOP_MODULE "ai_accel_top"
set CHAIN_CNT  4
file mkdir "dft/out" "reports"

set STDCELL_DB [expr {[info exists ::env(STDCELL_DB)] ? $::env(STDCELL_DB) : "stdcells_55nm_ss1p08v125c.db"}]
set TARGET_LIBS [list $STDCELL_DB]
if {[info exists ::env(SRAM_DB)] && $::env(SRAM_DB) ne ""} {
    lappend TARGET_LIBS $::env(SRAM_DB)
}

set_app_var target_library $TARGET_LIBS
set_app_var link_library   [concat "*" $TARGET_LIBS]

# 1. Read Phase 3 Synthesized Gate-Level Netlist
read_verilog "syn/out/${TOP_MODULE}.syn.v"
current_design $TOP_MODULE
link

# 2. Create Dedicated Scan Chain Data Ports (`scan_in_0..3`, `scan_out_0..3`)
set_scan_configuration -style multiplexed_flip_flop
for {set i 0} {$i < $CHAIN_CNT} {incr i} {
    create_port -direction in  "scan_in_${i}"
    create_port -direction out "scan_out_${i}"
    set_dft_signal -view spec -type ScanDataIn  -port "scan_in_${i}"
    set_dft_signal -view spec -type ScanDataOut -port "scan_out_${i}"
}

# Apply DFT-mode timing constraints (test_mode=1, 25 MHz shift clocks, no functional scan_en=0 lock)
source "dft/constraints/ai_accel_dft.sdc"

# 3. Declare Existing Shift-Left DFT Signals (`bus_clk`, `core_clk`, `resets`, `scan_en`, `test_mode`)
set_dft_signal -view existing_dft -type ScanClock   -port bus_clk    -timing {45 55}
set_dft_signal -view existing_dft -type ScanClock   -port core_clk   -timing {45 55}
set_dft_signal -view existing_dft -type Reset       -port bus_rst_n  -active_state 0
set_dft_signal -view existing_dft -type Reset       -port core_rst_n -active_state 0
set_dft_signal -view existing_dft -type Constant    -port test_mode  -active_state 1
set_dft_signal -view existing_dft -type TestMode    -port test_mode  -active_state 1
set_dft_signal -view existing_dft -type ScanEnable  -port scan_en    -active_state 1
set_dft_signal -view spec         -type ScanEnable  -port scan_en    -active_state 1 -usage scan

# 4. Configure Balanced Chains & Lockup Latches across `bus_clk` <-> `core_clk`
set_scan_configuration \
    -chain_count $CHAIN_CNT \
    -clock_mixing mix_clocks \
    -add_lockup true \
    -lockup_type latch \
    -internal_clocks multi

# 5. Pre-Insertion Scan DRC Audit
create_test_protocol -infer_asynch -infer_clock
redirect "reports/dft_pre_drc.rpt" { dft_drc -verbose }
redirect "reports/dft_preview.rpt" { preview_dft -show all }

# 6. Insert Scan Chains & Re-Verify Post-DFT DRC
insert_dft
compile_ultra -incremental -scan
change_names -rules verilog -hierarchy

redirect "reports/dft_post_drc.rpt"    { dft_drc -verbose }
redirect "reports/dft_scan_chains.rpt" { report_scan_path -view existing_dft -chain all }
redirect "reports/dft_coverage_est.rpt" { dft_drc -coverage_estimate }

# 7. Export Post-DFT Netlist & STIL Protocol (.spf) for TetraMAX ATPG
write_file -format verilog -hierarchy -output "dft/out/${TOP_MODULE}.dft.v"
write_test_protocol -output "dft/out/${TOP_MODULE}.spf"

echo "\[PASS\] Phase 4 scan insertion completed ($CHAIN_CNT balanced chains)."
exit 0
