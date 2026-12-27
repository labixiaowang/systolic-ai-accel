# -----------------------------------------------------------------------------
# Cadence Innovus Multi-Mode Multi-Corner (MMMC) Configuration (`ai_accel_top`)
# Note: Uses Innovus `-library_set` dialect (avoids Genus-only TCLCMD-992).
# -----------------------------------------------------------------------------

set LIB_SS [expr {[info exists ::env(STDCELL_LIB_SS)] ? $::env(STDCELL_LIB_SS) : "stdcells_55nm_ss1p08v125c.lib"}]
set LIB_FF [expr {[info exists ::env(STDCELL_LIB_FF)] ? $::env(STDCELL_LIB_FF) : "stdcells_55nm_ff1p32vm40c.lib"}]

create_library_set -name lib_ss -timing [list $LIB_SS]
create_library_set -name lib_ff -timing [list $LIB_FF]

create_rc_corner -name rc_cworst -T 125
create_rc_corner -name rc_cbest  -T -40

create_delay_corner -name dc_ss -library_set lib_ss -rc_corner rc_cworst
create_delay_corner -name dc_ff -library_set lib_ff -rc_corner rc_cbest

create_constraint_mode -name cm_func \
    -sdc_files [list "syn/constraints/ai_accel_top.sdc"]

create_analysis_view -name view_func_ss -constraint_mode cm_func -delay_corner dc_ss
create_analysis_view -name view_func_ff -constraint_mode cm_func -delay_corner dc_ff

set_analysis_view -setup [list view_func_ss] -hold [list view_func_ff view_func_ss]
