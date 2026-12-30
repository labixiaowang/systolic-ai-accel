# =============================================================================
# Top-Level Makefile — `systolic-ai-accel` (RTL-to-GDSII + Shift-Left DFT)
# =============================================================================

SIM    ?= verilator
TB     ?= tb_ai_accel_top
# Golden model needs Python >= 3.7 (override: make PYTHON=/path/to/python3.x)
PYTHON ?= python3
export PYTHON

.PHONY: help vectors lint sim sim_unit syn yosys lec lec_dft sta dft atpg pnr clean

help:
	@echo "======================================================================"
	@echo " systolic-ai-accel : 8x8 INT8 Systolic Array ASIC Flow (Phase 1 -> 5)"
	@echo "======================================================================"
	@echo "  make vectors   - Run Python Golden Model self-tests & gen .hex vectors"
	@echo "  make lint      - Run SystemVerilog RTL lint (Verilator / Slang)"
	@echo "  make sim       - Run top-level bit-exact regression (SIM=verilator|vcs|iverilog)"
	@echo "  make sim_unit  - Run async_fifo + systolic_array unit testbenches"
	@echo "  make syn       - Phase 3: Synopsys Design Compiler 55nm synthesis"
	@echo "  make yosys     - Phase 3 (Open-Source): Yosys gate-level synthesis"
	@echo "  make lec       - Phase 3: Synopsys Formality RTL-vs-Gate LEC"
	@echo "  make sta       - Phase 3/5: Synopsys PrimeTime signoff STA"
	@echo "  make dft       - Phase 4: Synopsys DFT Compiler 4-chain scan insertion"
	@echo "  make lec_dft   - Phase 4: Formality LEC on post-DFT netlist"
	@echo "  make atpg      - Phase 4: Synopsys TetraMAX Stuck-at & Transition ATPG"
	@echo "  make pnr       - Phase 5: Cadence Innovus 55nm Floorplan-to-GDSII P&R"
	@echo "  make clean     - Remove temporary simulation/synthesis build artifacts"

vectors:
	$(PYTHON) model/golden_model.py --self-test --out-dir model/vectors

lint:
	chmod +x sim/run_sim.sh
	SIM=$(SIM) ./sim/run_sim.sh lint

sim: vectors
	chmod +x sim/run_sim.sh
	SIM=$(SIM) TB=$(TB) ./sim/run_sim.sh sim

sim_unit: vectors
	chmod +x sim/run_sim.sh
	SIM=$(SIM) TB=tb_async_fifo ./sim/run_sim.sh sim
	SIM=$(SIM) TB=tb_systolic_array ./sim/run_sim.sh sim

syn:
	mkdir -p reports syn/out
	dc_shell -f syn/scripts/dc_syn.tcl | tee reports/dc_syn.log

yosys:
	mkdir -p reports syn/out
	yosys -s syn/scripts/yosys_syn.ys | tee reports/yosys_syn.log

lec:
	mkdir -p reports
	IMP_NETLIST=syn/out/ai_accel_top.syn.v fm_shell -f syn/scripts/fm_lec.tcl | tee reports/fm_lec_syn.log

sta:
	mkdir -p reports
	pt_shell -f syn/scripts/pt_sta.tcl | tee reports/pt_sta.log

dft:
	mkdir -p reports dft/out
	dc_shell -f dft/scripts/dft_scan_insert.tcl | tee reports/dft_insert.log

lec_dft:
	mkdir -p reports
	IMP_NETLIST=dft/out/ai_accel_top.dft.v fm_shell -f syn/scripts/fm_lec.tcl | tee reports/fm_lec_dft.log

atpg:
	mkdir -p reports
	tmax -shell dft/scripts/tmax_atpg.tcl | tee reports/tmax_atpg.log

pnr:
	mkdir -p reports pnr/out
	innovus -no_gui -init pnr/scripts/innovus_pnr.tcl | tee reports/innovus_pnr.log

clean:
	rm -rf sim/build_* *.vcd *.log syn/work
