# Systolic Array INT8 AI Inference Accelerator (`systolic-ai-accel`)

> An end-to-end **RTL-to-GDSII + DFT** Digital IC project implementing an **8×8 INT8 Systolic Array** neural network inference accelerator core, targeting 55nm CMOS technology.

## Key Features
- **Compute Core**: 8×8 INT8 Systolic Array (64 MACs/cycle, `INT8 × INT8 → INT32` accumulation + output requantization/clamping)
- **Memory Subsystem**: Ping-Pong double-buffered SRAM architecture to overlap data transfer and matrix computation
- **System Integration & CDC**: AXI4-Lite control/status register interface + Gray-code **Asynchronous FIFO** for safe clock domain crossing
- **Low Power**: Latch-based **Integrated Clock Gating (ICG)** with `test_en` bypass hook
- **Verification**: Modular SystemVerilog testbenches + **PyTorch Golden Model** bit-exact automated checking
- **Backend & DFT (55nm)**: DC/Genus Synthesis, Formality LEC, STA, **Scan Chain Insertion + ATPG (Stuck-at > 98% / Transition)**, and Innovus/ICC2 P&R

## Project Roadmap
- [x] **Phase 0**: Architecture Freeze (`docs/arch_spec.md` v1.0 Frozen, register map, clock/reset plan)
- [x] **Phase 1**: Frontend RTL Design (`icg_cell`, `reset_sync`, `async_fifo`, `pe_int8`, `systolic_array`, `sram_sp_wrapper`, `pingpong_sram_ctrl`, `axi_lite_ctrl`, `ai_accel_top`)
- [x] **Phase 2**: Verification & Bit-Exact Golden Model (`model/golden_model.py`, `tb_async_fifo.sv`, `tb_systolic_array.sv`, `tb_ai_accel_top.sv`)
- [x] **Phase 3**: Logic Synthesis (55nm DC & Yosys), SDC, Formality LEC & PrimeTime STA (`syn/`)
- [x] **Phase 4**: DFT Scan Chain Insertion & TetraMAX Stuck-at (>98%) / Transition (>90%) ATPG (`dft/`)
- [x] **Phase 5**: Physical Design (Cadence Innovus 55nm & OpenROAD GUI flow in `pnr/`) + Interactive Diagrams (`diagrams/`)

## Quick Start

```bash
# 1. Run Python bit-exact Golden Model self-tests & generate .hex test vectors
make vectors

# 2. Run RTL Lint & Unit / Top Self-Checking Simulation (SIM=verilator|vcs|iverilog)
make lint
make sim_unit
make sim

# 3. EDA Backend & DFT Flows (on Linux EDA server)
make syn      # Synopsys Design Compiler 55nm (or `make yosys` for open-source)
make lec      # Synopsys Formality RTL-vs-Gate equivalence check
make sta      # Synopsys PrimeTime signoff STA
make dft      # Synopsys DFT Compiler 4-chain scan insertion
make atpg     # Synopsys TetraMAX Stuck-at & LoC Transition ATPG
make pnr      # Cadence Innovus 55nm Floorplan -> CTS -> Route -> GDSII
```

See [PROJECT_STATUS.md](./PROJECT_STATUS.md) for the live milestone dashboard, [docs/arch_spec.md](./docs/arch_spec.md) for the architecture specification, and [`diagrams/index.html`](./diagrams/index.html) for interactive hardware & 8×8 wavefront visualizers.

## Directory Structure
```text
.
├── docs/          # Architecture spec, register map, timing diagrams
├── diagrams/      # Interactive HTML full-chip, 8x8 wavefront & 3D-DFT visualizers
├── rtl/           # Synthesizable SystemVerilog RTL
│   ├── common/    # ICG cell wrapper, reset sync, async FIFO
│   ├── core/      # INT8 PE, 8x8 systolic array, post-processing/quant
│   ├── mem/       # Ping-Pong SRAM controller & behavioral SRAM wrappers
│   ├── bus/       # AXI4-Lite CSR & data stream interface
│   └── top/       # Top-level integration (ai_accel_top)
├── tb/            # SystemVerilog unit & top-level testbenches
├── model/         # PyTorch Golden Model & stimulus vector generators
├── sim/           # VCS / Verilator filelists and simulation scripts
├── syn/           # DC / Genus synthesis scripts & SDC constraints
├── dft/           # Scan insertion, DFT DRC & ATPG scripts
├── pnr/           # Innovus / ICC2 floorplan, CTS, P&R scripts
└── reports/       # Synthesized/P&R PPA, LEC, and ATPG coverage reports
```
