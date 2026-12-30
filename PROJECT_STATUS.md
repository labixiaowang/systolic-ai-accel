# Project Status Dashboard

> **Project**: `systolic-ai-accel` (8×8 INT8 Systolic Array AI Inference Accelerator Core)  
> **Repository**: `https://github.com/labixiaowang/systolic-ai-accel` (Public)  
> **Target Commercial Flow**: 55nm CMOS | Synopsys (VCS / DC / Formality / PrimeTime / TetraMAX) + Cadence Innovus  
> **Open-Source Pre-Signoff Flow**: Verilator 5.054 + Icarus 13.0 + Yosys 0.68 + OpenROAD (`nangate45`) + KLayout  
> **Current Phase**: `Frontend RTL & Verification Signed Off; Open-Source RTL-to-GDSII Complete; Pending 55nm Commercial EDA Signoff`  
> **Last Updated**: `2026-12-30`

---

## 1. Current Progress Summary (Completed vs. Pending)

### Completed on Open-Source Linux Server
- [x] **Phase 0: Architecture Freeze** — `docs/arch_spec.md` v1.0 frozen (8×8 INT8 WS, 100/250 MHz, Ping-Pong SRAM, AXI4-Lite + AXI-Stream, ICG + Shift-Left DFT).
- [x] **Phase 1: Frontend RTL & Lint Signoff** — All 9 synthesizable SystemVerilog modules implemented; `make lint` (`verilator --lint-only -Wall`) passes with **0 errors, 0 warnings**.
- [x] **Phase 2: Golden Model & Multi-Simulator Verification Signoff** — Python 3.12 bit-exact Golden Model (`make vectors`) PASS; **all 3 testbenches** (`tb_async_fifo`, `tb_systolic_array`, `tb_ai_accel_top`) pass bit-exact on **both Verilator 5.054 and Icarus 13.0** (covering AXI4-Lite split AW/W, Mode 1 Weight Load, Tile 0/1 Compute, Ping-Pong Bank 0/1 swap, randomized `m_axis_tready` backpressure, `m_axis_tlast` framing, IRQ W1C, and DFT `scan_en` ICG bypass).
- [x] **Phase 3 (Open-Source Synthesis)** — `make yosys` passes cleanly (76,734 generic cells; `reports/yosys_area_stat.rpt`).
- [x] **Phase 5 (Open-Source RTL-to-GDSII Prototype)** — OpenROAD-flow-scripts (`pnr/openroad/config.mk`, `nangate45`, regfile SRAM) completed end-to-end to `6_final.gds` with **0 DRC errors**, `core_clk` Fmax = **457 MHz** (target 250 MHz), `bus_clk` Fmax = **213 MHz** (target 100 MHz), Die area `0.30 mm²` (`73,167` stdcells, `55.8%` utilization), Total power `52.0 mW`.

### Pending on 55nm Commercial EDA Server (Requires Foundry PDK & Licenses)
- [ ] **Phase 3 (55nm Commercial Synthesis / LEC / STA)**:
  - `make syn` (Design Compiler with real 55nm `.db` libraries)
  - `make lec` (Formality RTL-vs-Gate equivalence check)
  - `make sta` (PrimeTime multi-corner SS/FF signoff STA)
- [ ] **Phase 4 (55nm DFT & ATPG)**:
  - `make dft` (DFT Compiler 4-chain scan insertion)
  - `make lec_dft` (Formality post-DFT equivalence check)
  - `make atpg` (TetraMAX Stuck-at > 98% & LoC Transition > 90% ATPG)
- [ ] **Phase 5 (55nm Commercial P&R)**:
  - `make pnr` (Cadence Innovus Floorplan → CTS → Route → 55nm GDSII with real 55nm `.lef`/`.lib` and optional `+define+USE_FOUNDRY_SRAM` macro)

---

## 2. Frozen Target KPIs vs. Open-Source Measured Baseline

| Metric | Target (55nm) | Open-Source Measured (`nangate45`, Regfile SRAM) | 55nm Commercial Status |
| :--- | :--- | :--- | :--- |
| Compute Array | 8×8 INT8 WS PE (64 MACs/cycle) | Verified bit-exact (Verilator + Icarus) | RTL Frozen & Verified |
| `bus_clk` / `core_clk` Fmax | 100 MHz / 250 MHz | **213 MHz / 457 MHz** (Setup WNS = `+1.35 ns`) | Pending 55nm PT STA |
| Peak Throughput | 32.0 GOPS (INT8 @ 250 MHz) | 32.0 GOPS @ 250 MHz | Verified in Sim |
| Die / Stdcell Area | TBD (55nm baseline) | `301,791 µm²` (`73,167` stdcells, `55.8%` util) | Pending 55nm DC/Innovus |
| Detailed Route DRC | 0 | **0 DRC errors** | Pending 55nm Innovus |
| Total Power (ICG On) | TBD | `52.0 mW` (Leakage `2.89 mW`, worst VDD drop `2.05 mV`) | Pending 55nm DC/PT |
| DFT Stuck-at / Transition | > 98% / > 90% | DFT `scan_en` ICG bypass verified in sim | Pending TetraMAX ATPG |

---

## 3. OpenROAD Physical Layout Snapshots (`nangate45`, 549 µm × 549 µm)

### Module Floorplan Map (`diagrams/layout_modules_nangate45.png`)
- **Purple (Bottom-Left)**: `u_fifo_in` (Input Async FIFO)
- **Yellow (Lower-Left & Center-Bottom)**: `u_pingpong_ctrl` (Ping-Pong SRAM Bank 0 & Bank 1, 8,364 FFs)
- **Green (Upper & Right)**: `u_systolic_array` (8×8 INT8 Systolic Array, 3,960 FFs + MAC logic)
- **Cyan (Top-Center)**: `u_axi_lite_ctrl` (AXI4-Lite CSR + CDC, 112 FFs)
- **Red (Top-Right)**: `u_fifo_out` (Output Async FIFO + TLAST)

![Module Layout Map](diagrams/layout_modules_nangate45.png)

### Clock Tree & Full Metal Routing
| Clock Tree (`core_clk` / `bus_clk`) | Full 10-Layer Metal Routing (0 DRC) |
| :---: | :---: |
| ![Clock Tree](diagrams/layout_clock_nangate45.png) | ![Full Routing](diagrams/layout_routing_nangate45.png) |

---

## 4. Active Module Tracker

| Module | File | RTL | Lint | Unit/Top Sim | Yosys/ORFS | 55nm Signoff | Notes |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :--- |
| `icg_cell` | `rtl/common/icg_cell.sv` | ☑ | ☑ | ☑ | ☑ | ☐ | Latch-based ICG + `test_en` + `USE_FOUNDRY_ICG` hook |
| `reset_sync` | `rtl/common/reset_sync.sv` | ☑ | ☑ | ☑ | ☑ | ☐ | Async assert, sync de-assert + `test_mode` bypass |
| `async_fifo` | `rtl/common/async_fifo.sv` | ☑ | ☑ | ☑ | ☑ | ☐ | 64-bit × 16 Gray-code CDC (`tb_async_fifo` PASS) |
| `pe_int8` | `rtl/core/pe_int8.sv` | ☑ | ☑ | ☑ | ☑ | ☐ | INT8×INT8→INT32 WS MAC + stall-aware `en_i` |
| `systolic_array` | `rtl/core/systolic_array.sv` | ☑ | ☑ | ☑ | ☑ | ☐ | 8×8 PE grid + skew/deskew + quant (`tb_systolic_array` PASS) |
| `sram_sp_wrapper` | `rtl/mem/sram_sp_wrapper.sv` | ☑ | ☑ | ☑ | ☑ | ☐ | 64b×64 switchable regfile / `USE_FOUNDRY_SRAM` + DFT bypass |
| `pingpong_sram_ctrl` | `rtl/mem/pingpong_sram_ctrl.sv` | ☑ | ☑ | ☑ | ☑ | ☐ | Double-buffer Bank 0/1 + lossless backpressure |
| `axi_lite_ctrl` | `rtl/bus/axi_lite_ctrl.sv` | ☑ | ☑ | ☑ | ☑ | ☐ | 32-bit CSR + IRQ + CDC sync + ICG wake (`core_done_pulse_i` fix) |
| `ai_accel_top` | `rtl/top/ai_accel_top.sv` | ☑ | ☑ | ☑ | ☑ | ☐ | Pure structural top (`tb_ai_accel_top` PASS on Verilator & Icarus) |

---

## 5. Session Log

- `2026-12-26`: Phase 0 architecture freeze (`docs/arch_spec.md` v1.0) & Phase 1 RTL (9 SV modules).
- `2026-12-27`: Phase 2–5 testbenches, Python Golden Model, commercial EDA scripts, and interactive HTML diagrams.
- `2026-12-30`: Ran full open-source verification & RTL-to-GDSII flow on Linux server:
  - Fixed `axi_lite_ctrl.sv` ICG wake hold for `core_done_pulse_i`, `icg_cell.sv` latch blocking assignment, `pingpong_sram_ctrl.sv` enum portability for Icarus, `ai_accel_top.sdc` OpenSTA compatibility, and testbench handshake races in `tb_async_fifo.sv` / `tb_ai_accel_top.sv`.
  - Passed `make lint` (0 errors/warnings), `make sim_unit`, and `make sim` on both Verilator 5.054 and Icarus 13.0.
  - Passed `make yosys` and OpenROAD-flow-scripts (`nangate45`) RTL-to-GDSII (0 DRC, 457 MHz Fmax) and exported layout PNGs (`diagrams/layout_*_nangate45.png`).
