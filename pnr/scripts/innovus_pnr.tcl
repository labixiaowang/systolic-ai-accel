# -----------------------------------------------------------------------------
# Phase 5: Cadence Innovus 55nm Place & Route Script (`ai_accel_top`)
# Run: innovus -no_gui -init pnr/scripts/innovus_pnr.tcl | tee reports/innovus_pnr.log
# Env overrides:
#   TECH_LEF    : 55nm technology LEF
#   STDCELL_LEF : 55nm standard cell LEF
#   PNR_NETLIST : Input gate netlist (default: dft/out/ai_accel_top.dft.v if present)
# -----------------------------------------------------------------------------

set TOP_MODULE "ai_accel_top"
set OUT_DIR    "pnr/out"
set RPT_DIR    "reports"
file mkdir $OUT_DIR $RPT_DIR

set TECH_LEF    [expr {[info exists ::env(TECH_LEF)]    ? $::env(TECH_LEF)    : "tech_55nm.lef"}]
set STDCELL_LEF [expr {[info exists ::env(STDCELL_LEF)] ? $::env(STDCELL_LEF) : "stdcells_55nm.lef"}]
set DEFAULT_NET [expr {[file exists "dft/out/${TOP_MODULE}.dft.v"] ? "dft/out/${TOP_MODULE}.dft.v" : "syn/out/${TOP_MODULE}.syn.v"}]
set PNR_NETLIST [expr {[info exists ::env(PNR_NETLIST)] ? $::env(PNR_NETLIST) : $DEFAULT_NET}]

# 1. Design Import & MMMC Initialization
set init_design_uniquify 1
set init_verilog         $PNR_NETLIST
set init_top_cell        $TOP_MODULE
set init_lef_file        [list $TECH_LEF $STDCELL_LEF]
set init_pwr_net         "VDD"
set init_gnd_net         "VSS"
set init_mmmc_file       "pnr/scripts/mmmc.tcl"

init_design
setDesignMode -process 55

# 2. Floorplan (Aspect Ratio 1.0, 68% Core Utilization, 12um Core-to-Die Margin)
floorPlan -r 1.0 0.68 12.0 12.0 12.0 12.0

# Global Power/Ground Tie Connections
globalNetConnect VDD -type pgpin -pin VDD -inst * -override
globalNetConnect VSS -type pgpin -pin VSS -inst * -override
globalNetConnect VDD -type tiehi -inst *
globalNetConnect VSS -type tielo -inst *

# 3. Power Distribution Network (PDN: Core Rings + Vertical/Horizontal Stripes + Followpins)
addRing -nets {VDD VSS} -type core_rings -follow core \
    -layer {top M5 bottom M5 left M4 right M4} \
    -width 2.0 -spacing 1.0 -offset 2.0

addStripe -nets {VDD VSS} -layer M4 -direction vertical \
    -width 1.2 -spacing 1.2 -set_to_set_distance 30.0 -start_offset 15.0

sroute -connect {corePin} -nets {VDD VSS}
saveDesign "$OUT_DIR/01_floorplan_pdn.enc"

# 4. Timing & Congestion-Driven Placement
setPlaceMode -place_global_clock_gate_aware true
place_opt_design
timeDesign -preCTS -outDir "$RPT_DIR/pnr_prects_timing"
saveDesign "$OUT_DIR/02_placed.enc"

# 5. Clock Tree Synthesis (CCOpt) & Post-CTS Hold Optimization
create_ccopt_clock_tree_spec
ccopt_design
optDesign -postCTS -hold
timeDesign -postCTS -outDir        "$RPT_DIR/pnr_postcts_setup"
timeDesign -postCTS -hold -outDir  "$RPT_DIR/pnr_postcts_hold"
saveDesign "$OUT_DIR/03_cts.enc"

# 6. Detailed Signal Routing (NanoRoute) & Post-Route Optimization
setNanoRouteMode -routeWithTimingDriven true -routeWithSiDriven true
routeDesign
setAnalysisMode -analysisType onChipVariation -cppr both
optDesign -postRoute -setup -hold
saveDesign "$OUT_DIR/04_routed.enc"

# 7. Physical Verification (DRC & Connectivity)
verify_drc         -report "$RPT_DIR/pnr_drc.rpt"
verifyConnectivity -report "$RPT_DIR/pnr_connectivity.rpt"

# 8. Final Signoff Exports (Post-Route Netlist, SPEF, DEF, GDSII & PPA Summary)
rcOut -spef "$OUT_DIR/${TOP_MODULE}.spef"
defOut -floorplan -netlist -routing "$OUT_DIR/${TOP_MODULE}.def"
saveNetlist "$OUT_DIR/${TOP_MODULE}.postroute.v"
streamOut "$OUT_DIR/${TOP_MODULE}.gds" -merge [list] -units 1000 -mode ALL

summaryReport -noHtml -outfile "$RPT_DIR/pnr_final_summary.rpt"
report_power  -outfile         "$RPT_DIR/pnr_final_power.rpt"
timeDesign -postRoute -outDir       "$RPT_DIR/pnr_postroute_setup"
timeDesign -postRoute -hold -outDir "$RPT_DIR/pnr_postroute_hold"

saveDesign "$OUT_DIR/05_signoff.enc"
puts "\[PASS\] Phase 5 Innovus P&R completed: $OUT_DIR/${TOP_MODULE}.gds"
exit
