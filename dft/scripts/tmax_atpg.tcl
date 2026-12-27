# -----------------------------------------------------------------------------
# Phase 4: Synopsys TetraMAX ATPG Script (Stuck-at >98% & Transition >90%)
# Run: tmax -shell dft/scripts/tmax_atpg.tcl | tee reports/tmax_atpg.log
# -----------------------------------------------------------------------------

set TOP_MODULE  "ai_accel_top"
set STDCELL_V   [expr {[info exists ::env(STDCELL_V)] ? $::env(STDCELL_V) : "stdcells_55nm.v"}]

# 1. Read Verilog Library Models & Post-DFT Gate Netlist
read_netlist -delete
read_netlist $STDCELL_V -library
if {[info exists ::env(SRAM_V)] && $::env(SRAM_V) ne ""} {
    read_netlist $::env(SRAM_V) -library
}
read_netlist "dft/out/${TOP_MODULE}.dft.v"
run_build_model $TOP_MODULE

# 2. Run Scan DRC using DFT Compiler STIL Protocol
run_drc "dft/out/${TOP_MODULE}.spf"

# -----------------------------------------------------------------------------
# Pass A: Stuck-At Fault Campaign (Target > 98.0%)
# -----------------------------------------------------------------------------
set_faults -model stuck -summary verbose -fault_coverage
add_faults -all
set_atpg -abort_limit 100 -merge high
run_atpg -auto_compression

report_summaries                       > "reports/atpg_stuck_at_summary.rpt"
report_faults -summary                 >> "reports/atpg_stuck_at_summary.rpt"
report_faults -class AU -class UD -max 100 > "reports/atpg_stuck_at_untested.rpt"
write_patterns "dft/out/${TOP_MODULE}_stuck_at.stil" -format stil -replace

# -----------------------------------------------------------------------------
# Pass B: At-Speed Transition Delay Fault Campaign (LoC, Target > 90.0%)
# -----------------------------------------------------------------------------
remove_faults -all
drc -force
set_delay -launch_cycle system_clock -nopi_changes -po_measures
run_drc "dft/out/${TOP_MODULE}.spf"

set_faults -model transition -summary verbose -fault_coverage
add_faults -all
set_atpg -abort_limit 150 -capture_cycles 2
run_atpg -auto_compression

report_summaries                       > "reports/atpg_transition_summary.rpt"
report_faults -summary                 >> "reports/atpg_transition_summary.rpt"
write_patterns "dft/out/${TOP_MODULE}_transition.stil" -format stil -replace

echo "\[PASS\] Phase 4 Stuck-at & Transition ATPG completed."
quit
