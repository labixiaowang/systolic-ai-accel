# Project Status Dashboard

> **Project**: `systolic-ai-accel` (8×8 INT8 Systolic Array AI Inference Accelerator Core)  
> **Repository**: `https://github.com/labixiaowang/systolic-ai-accel` (Public)  
> **Process / Flow**: 55nm CMOS | Linux EDA (VCS + DC/Genus + Formality + Innovus/ICC2 + DFT/ATPG)  
> **Current Phase**: `All Code & EDA Scripts Complete (Phase 1–5 Ready for Linux EDA Signoff)`  
> **Last Updated**: `2026-12-27`

---

## 1. Frozen Target KPIs

| Metric | Target | Current / Measured | Status |
| :--- | :--- | :--- | :--- |
| Compute Array | 8×8 INT8 WS PE (64 MACs/cycle) | Spec Frozen | Ready for RTL |
| Target Frequency (`bus_clk` / `core_clk`) | 100 MHz / 250 MHz | Spec Frozen | Ready for RTL |
| Peak Throughput | 32.0 GOPS (INT8 @ 250 MHz) | Spec Frozen | Ready for RTL |
| Core Area / Gate Count | TBD (55nm post-syn baseline) | TBD | Pending Phase 3 |
| Total Power (ICG On) | TBD | TBD | Pending Phase 3 |
| DFT Stuck-at Coverage | > 98% | TBD | Pending Phase 4 |
| DFT Transition Coverage | > 90% | TBD | Pending Phase 4 |

---

## 2. Phase Milestones (WBS)

- [x] **Phase 0: Architecture Freeze** — `docs/arch_spec.md` (v1.0 Frozen), register map, clock/reset plan, directory setup, GitHub repo live
- [x] **Phase 1: Frontend RTL** — All 9 modules (`icg_cell`, `reset_sync`, `async_fifo`, `pe_int8`, `systolic_array`, `sram_sp_wrapper`, `pingpong_sram_ctrl`, `axi_lite_ctrl`, `ai_accel_top`) + `sim/filelist.f` + `lint_waivers.csv`
- [x] **Phase 2: Verification & Golden Model** — Bit-exact Python Golden Model (`model/golden_model.py` + `model/vectors/*.hex`), SV Unit TBs (`tb_async_fifo.sv`, `tb_systolic_array.sv`), Top-level SoC Self-Checking TB (`tb_ai_accel_top.sv`), unified runner (`sim/run_sim.sh` for Verilator/VCS/Icarus)
- [x] **Phase 3: Synthesis, LEC & STA Scripts** — `syn/constraints/ai_accel_top.sdc`, Synopsys DC (`dc_syn.tcl`), Yosys (`yosys_syn.ys`), Formality LEC (`fm_lec.tcl`), PrimeTime STA (`pt_sta.tcl`)
- [x] **Phase 4: DFT & ATPG Scripts** — `dft/constraints/ai_accel_dft.sdc`, 4-chain Scan Insertion (`dft_scan_insert.tcl`), TetraMAX Stuck-at & LoC Transition ATPG (`tmax_atpg.tcl`)
- [x] **Phase 5: P&R & Visual Documentation** — Cadence Innovus 55nm flow (`innovus_pnr.tcl`, `mmmc.tcl`), OpenROAD GUI config (`pnr/openroad/config.mk`), interactive HTML schematic diagrams (`diagrams/`), top-level `Makefile`

---

## 3. Active Module Tracker

| Module | File | RTL | Lint | Unit TB | Syn | DFT Ready | Notes |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :--- |
| `icg_cell` | `rtl/common/icg_cell.sv` | ☑ | ☐ | ☑ | ☑ | ☑ | Latch-based ICG + `test_en` + `USE_FOUNDRY_ICG` hook |
| `reset_sync` | `rtl/common/reset_sync.sv` | ☑ | ☐ | ☑ | ☑ | ☑ | Async assert, sync de-assert + `test_mode` bypass |
| `async_fifo` | `rtl/common/async_fifo.sv` | ☑ | ☐ | ☑ | ☑ | ☑ | 64-bit × 16 Gray-code CDC (`tb_async_fifo.sv`) |
| `pe_int8` | `rtl/core/pe_int8.sv` | ☑ | ☐ | ☑ | ☑ | ☑ | INT8×INT8→INT32 WS MAC + stall-aware `en_i` |
| `systolic_array` | `rtl/core/systolic_array.sv` | ☑ | ☐ | ☑ | ☑ | ☑ | 8×8 PE grid + skew/deskew + quant (`tb_systolic_array.sv`) |
| `sram_sp_wrapper` | `rtl/mem/sram_sp_wrapper.sv` | ☑ | ☐ | ☑ | ☑ | ☑ | 64b×64 switchable regfile / `USE_FOUNDRY_SRAM` + DFT bypass |
| `pingpong_sram_ctrl` | `rtl/mem/pingpong_sram_ctrl.sv` | ☑ | ☐ | ☑ | ☑ | ☑ | Double-buffer Bank 0/1 + back-to-back spill + lossless stall |
| `axi_lite_ctrl` | `rtl/bus/axi_lite_ctrl.sv` | ☑ | ☐ | ☑ | ☑ | ☑ | 32-bit CSR + IRQ + CDC sync + registered ICG wake |
| `ai_accel_top` | `rtl/top/ai_accel_top.sv` | ☑ | ☐ | ☑ | ☑ | ☑ | Pure structural top (`tb_ai_accel_top.sv` + DC/DFT/Innovus) |

---

## 4. Frozen Decisions & Open Risks

| ID | Risk / Decision | Impact | Final Decision / Mitigation | Status |
| :--- | :--- | :--- | :--- | :--- |
| D1 | Systolic dataflow | PE & SRAM BW | **Weight-Stationary (WS)** (Google TPU style) | Frozen |
| D2 | Clock domains & freq | CDC & 55nm STA | **`bus_clk = 100 MHz`, `core_clk = 250 MHz`** (32 GOPS) | Frozen |
| D3 | SRAM implementation | P&R & DFT | **Switchable Wrapper** (`sram_sp_wrapper`, regfile default + `USE_FOUNDRY_SRAM` macro hook) | Frozen |
| D4 | Top-level interfaces | Bus & TB | **AXI4-Lite (CSR) + AXI-Stream (Data In/Out)** | Frozen |
| R1 | SRAM shadow logic when switching to Foundry Macro | DFT > 98% | Add observation/bypass wrapper option before Phase 4 if blackbox macro is enabled | Open |

---

## 5. Session Log

- `2026-12-26`: Initialized workspace & public GitHub repo `labixiaowang/systolic-ai-accel`. Completed **Phase 0 Gate Review** and froze `docs/arch_spec.md` v1.0 (WS 8×8, 100/250 MHz, Switchable Ping-Pong SRAM, AXI4-Lite + AXI-Stream). Ready for Phase 1 RTL.
- `2026-12-26`: Implemented all 9 Phase 1 synthesizable SystemVerilog RTL modules following `rtl-design` & `dft` skill rules (`default_nettype none`, Shift-Left DFT `test_mode`/`test_en` bypasses, registered ICG wake logic, lossless backpressure, SRAM DFT bypass hook). Added `sim/filelist.f` and `lint_waivers.csv`. Pending EDA Lint & Phase 2 Unit/Top TB regression.
- `2026-12-27`: Added interactive HTML schematic & cycle-wavefront diagrams (`diagrams/`). Completed full Phase 2–5 codebase: bit-exact Python Golden Model & `.hex` vectors (`model/`), unit & SoC self-checking SV testbenches (`tb/`), multi-simulator runner (`sim/run_sim.sh`), SDC + DC/Yosys/Formality/PrimeTime scripts (`syn/`), DFT Compiler scan + TetraMAX Stuck-at/Transition ATPG (`dft/`), Cadence Innovus + OpenROAD P&R configs (`pnr/`), and root `Makefile`.
