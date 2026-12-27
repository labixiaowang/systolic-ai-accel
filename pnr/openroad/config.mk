# -----------------------------------------------------------------------------
# OpenROAD-flow-scripts (ORFS) Configuration for `systolic-ai-accel`
# Allows running full open-source RTL-to-GDSII + opening `openroad -gui`
# Usage inside ORFS:
#   make DESIGN_CONFIG=/path/to/systolic-ai-accel/pnr/openroad/config.mk
#   make DESIGN_CONFIG=/path/to/systolic-ai-accel/pnr/openroad/config.mk gui_final
# -----------------------------------------------------------------------------

export DESIGN_NAME     = ai_accel_top
export PLATFORM        ?= nangate45

PROJ_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../..)

export VERILOG_FILES = \
    $(PROJ_ROOT)/rtl/common/icg_cell.sv \
    $(PROJ_ROOT)/rtl/common/reset_sync.sv \
    $(PROJ_ROOT)/rtl/common/async_fifo.sv \
    $(PROJ_ROOT)/rtl/core/pe_int8.sv \
    $(PROJ_ROOT)/rtl/core/systolic_array.sv \
    $(PROJ_ROOT)/rtl/mem/sram_sp_wrapper.sv \
    $(PROJ_ROOT)/rtl/mem/pingpong_sram_ctrl.sv \
    $(PROJ_ROOT)/rtl/bus/axi_lite_ctrl.sv \
    $(PROJ_ROOT)/rtl/top/ai_accel_top.sv

export SDC_FILE          = $(PROJ_ROOT)/syn/constraints/ai_accel_top.sdc
export CORE_UTILIZATION  = 55
export CORE_ASPECT_RATIO = 1
export CORE_MARGIN       = 4
export PLACE_DENSITY     = 0.62
