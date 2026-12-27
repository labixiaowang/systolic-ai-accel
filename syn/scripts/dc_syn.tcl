# -----------------------------------------------------------------------------
# Synopsys Design Compiler (55nm) Synthesis Script for `ai_accel_top`
# Run from repo root: dc_shell -f syn/scripts/dc_syn.tcl | tee reports/dc_syn.log
# Env overrides:
#   STDCELL_DB   : Path to 55nm slow/typical .db library
#   SRAM_DB      : Optional path to 55nm 64x64 SP-SRAM macro .db
#   USE_FOUNDRY  : Set to 1 to define USE_FOUNDRY_ICG & USE_FOUNDRY_SRAM
# -----------------------------------------------------------------------------

set TOP_MODULE "ai_accel_top"
set OUT_DIR    "syn/out"
set RPT_DIR    "reports"
file mkdir $OUT_DIR $RPT_DIR "syn/work"

# 1. Library Configuration
set STDCELL_DB [expr {[info exists ::env(STDCELL_DB)] ? $::env(STDCELL_DB) : "stdcells_55nm_ss1p08v125c.db"}]
set TARGET_LIBS [list $STDCELL_DB]
if {[info exists ::env(SRAM_DB)] && $::env(SRAM_DB) ne ""} {
    lappend TARGET_LIBS $::env(SRAM_DB)
}

set_app_var search_path [list "." "./rtl" "./syn/constraints"]
set_app_var target_library $TARGET_LIBS
set_app_var link_library   [concat "*" $TARGET_LIBS]
define_design_lib WORK -path "syn/work"

# 2. Record SVF BEFORE analyze so Formality matches register optimizations
set_svf "$OUT_DIR/${TOP_MODULE}.svf"

# 3. Read & Elaborate Synthesizable SystemVerilog RTL
set RTL_FILES [list \
    "rtl/common/icg_cell.sv" \
    "rtl/common/reset_sync.sv" \
    "rtl/common/async_fifo.sv" \
    "rtl/core/pe_int8.sv" \
    "rtl/core/systolic_array.sv" \
    "rtl/mem/sram_sp_wrapper.sv" \
    "rtl/mem/pingpong_sram_ctrl.sv" \
    "rtl/bus/axi_lite_ctrl.sv" \
    "rtl/top/ai_accel_top.sv" \
]

set DEFINE_LIST [list]
if {[info exists ::env(USE_FOUNDRY)] && $::env(USE_FOUNDRY) == "1"} {
    lappend DEFINE_LIST "USE_FOUNDRY_ICG" "USE_FOUNDRY_SRAM"
}

if {[llength $DEFINE_LIST] > 0} {
    analyze -format sverilog -define $DEFINE_LIST $RTL_FILES
} else {
    analyze -format sverilog $RTL_FILES
}

elaborate $TOP_MODULE
current_design $TOP_MODULE
link

if {[check_design] == 0} {
    echo "\[ERROR\] check_design failed prior to compile."
    exit 1
}

# 4. Apply Timing & Power-Intent Constraints
source "syn/constraints/ai_accel_top.sdc"
set_clock_gating_check -setup 0.150 -hold 0.050 [get_clocks core_clk]

# 5. Compile with Clock-Gating & Datapath Optimization (preserve hierarchy for DFT/debug)
compile_ultra -gate_clock -no_autoungroup

# 6. Sanitize Verilog Identifiers & Write Deliverables
change_names -rules verilog -hierarchy
write_file -format verilog -hierarchy -output "$OUT_DIR/${TOP_MODULE}.syn.v"
write_file -format ddc     -hierarchy -output "$OUT_DIR/${TOP_MODULE}.syn.ddc"

# 7. Generate Signoff Baseline PPA & Clock-Gating Reports
set_app_var report_default_significant_digits 4
redirect "$RPT_DIR/syn_qor.rpt"          { report_qor }
redirect "$RPT_DIR/syn_area.rpt"         { report_area -hierarchy }
redirect "$RPT_DIR/syn_timing_setup.rpt" { report_timing -delay_type max -max_paths 20 -path_type full_clock_expanded }
redirect "$RPT_DIR/syn_timing_hold.rpt"  { report_timing -delay_type min -max_paths 20 -path_type full_clock_expanded }
redirect "$RPT_DIR/syn_power.rpt"        { report_power -hierarchy }
redirect "$RPT_DIR/syn_clock_gating.rpt" { report_clock_gating -verbose }
redirect "$RPT_DIR/syn_constraints.rpt"  { report_constraint -all_violators }

set_svf -off
echo "\[PASS\] Phase 3 synthesis completed: $OUT_DIR/${TOP_MODULE}.syn.v"
exit 0
