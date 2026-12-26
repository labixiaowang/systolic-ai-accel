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
- [ ] **Phase 1**: Frontend RTL Design (ICG, Reset Sync, Async FIFO, PE, 8×8 Array, Ping-Pong SRAM, AXI Wrapper, Top) — *In Progress*
- [ ] **Phase 2**: Verification & PyTorch Golden Model Regression
- [ ] **Phase 3**: Logic Synthesis (55nm), Formality LEC & Pre-Layout STA
- [ ] **Phase 4**: DFT Scan Chain Insertion & ATPG Signoff (>98% Stuck-at Coverage)
- [ ] **Phase 5**: Physical Design (P&R), Post-Route Signoff & Final PPA Report

See [PROJECT_STATUS.md](./PROJECT_STATUS.md) for the live milestone dashboard and [docs/arch_spec.md](./docs/arch_spec.md) for the architecture specification.

## Directory Structure
```text
.
├── docs/          # Architecture spec, register map, timing diagrams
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
