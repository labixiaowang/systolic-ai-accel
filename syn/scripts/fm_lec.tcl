# -----------------------------------------------------------------------------
# Synopsys Formality Logical Equivalence Check (LEC): RTL vs Post-Syn / Post-DFT
# Run: fm_shell -f syn/scripts/fm_lec.tcl | tee reports/fm_lec.log
# Env overrides:
#   STDCELL_DB : Target 55nm .db library
#   IMP_NETLIST: Gate netlist to verify (default: syn/out/ai_accel_top.syn.v)
#   DFT_MODE   : Set to 1 when verifying post-DFT netlist (constrains scan_en=0)
# -----------------------------------------------------------------------------

set TOP_MODULE  "ai_accel_top"
set STDCELL_DB  [expr {[info exists ::env(STDCELL_DB)]  ? $::env(STDCELL_DB)  : "stdcells_55nm_ss1p08v125c.db"}]
set IMP_NETLIST [expr {[info exists ::env(IMP_NETLIST)] ? $::env(IMP_NETLIST) : "syn/out/ai_accel_top.syn.v"}]

set_app_var synopsys_auto_setup true
if {[file exists "syn/out/${TOP_MODULE}.svf"]} {
    set_svf "syn/out/${TOP_MODULE}.svf"
}

# 1. Read Shared Technology Library
read_db -technology_library $STDCELL_DB
if {[info exists ::env(SRAM_DB)] && $::env(SRAM_DB) ne ""} {
    read_db -technology_library $::env(SRAM_DB)
}

# 2. Reference Container (r): Golden SystemVerilog RTL
read_sverilog -container r -libname WORK [list \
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
set_top r:/WORK/${TOP_MODULE}

# 3. Implementation Container (i): Synthesized or Post-DFT Gate Netlist
read_verilog -container i -libname WORK $IMP_NETLIST
set_top i:/WORK/${TOP_MODULE}

# 4. Constrain DFT Pins to Functional Mission Mode when verifying Post-DFT Netlist
set_constant r:/WORK/${TOP_MODULE}/test_mode 0
set_constant i:/WORK/${TOP_MODULE}/test_mode 0
set_constant r:/WORK/${TOP_MODULE}/scan_en   0
set_constant i:/WORK/${TOP_MODULE}/scan_en   0

# 5. Match & Verify Equivalence
match
set lec_ok [verify]

redirect "reports/fm_lec_summary.rpt" {
    report_status
    report_unmatched_points
    report_failing_points
}

if {!$lec_ok} {
    echo "\[FAIL\] Formality LEC detected non-equivalent points!"
    exit 1
}
echo "\[PASS\] Formality LEC PASSED: EQUIVALENT ($IMP_NETLIST)"
exit 0
