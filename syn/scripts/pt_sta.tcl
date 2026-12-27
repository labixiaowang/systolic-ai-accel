# -----------------------------------------------------------------------------
# Synopsys PrimeTime / OpenSTA Static Timing Analysis Script for `ai_accel_top`
# Run: pt_shell -f syn/scripts/pt_sta.tcl | tee reports/pt_sta.log
# -----------------------------------------------------------------------------

set TOP_MODULE "ai_accel_top"
set STDCELL_DB [expr {[info exists ::env(STDCELL_DB)] ? $::env(STDCELL_DB) : "stdcells_55nm_ss1p08v125c.db"}]
set NETLIST    [expr {[info exists ::env(NETLIST)]    ? $::env(NETLIST)    : "syn/out/ai_accel_top.syn.v"}]

set_app_var search_path [list "." "./syn/out" "./pnr/out"]
set_app_var link_path   [list "*" $STDCELL_DB]
if {[info exists ::env(SRAM_DB)] && $::env(SRAM_DB) ne ""} {
    lappend link_path $::env(SRAM_DB)
}
set_app_var report_default_significant_digits 4

read_verilog $NETLIST
current_design $TOP_MODULE
link_design

source "syn/constraints/ai_accel_top.sdc"

# Optional Post-Route SPEF Parasitics Annotation
if {[info exists ::env(SPEF_FILE)] && [file exists $::env(SPEF_FILE)]} {
    set_propagated_clock [get_clocks {bus_clk core_clk}]
    read_parasitics -format spef $::env(SPEF_FILE)
    redirect "reports/sta_parasitics_check.rpt" {
        report_annotated_parasitics -check -internal_nets -boundary_nets -pin_to_pin_nets
    }
}

update_timing -full

redirect "reports/sta_check_timing.rpt" { check_timing -verbose }
redirect "reports/sta_global.rpt"       { report_global_timing }
redirect "reports/sta_reg2reg_max.rpt"  {
    report_timing -from [all_registers] -to [all_registers] \
        -delay_type max -max_paths 25 -path_type full_clock_expanded
}
redirect "reports/sta_reg2reg_min.rpt"  {
    report_timing -from [all_registers] -to [all_registers] \
        -delay_type min -max_paths 25 -path_type full_clock_expanded
}
redirect "reports/sta_violators.rpt"    {
    report_constraint -all_violators -max_transition -max_capacitance
}

echo "\[PASS\] STA reports written to reports/sta_*.rpt"
exit 0
