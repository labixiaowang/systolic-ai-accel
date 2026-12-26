# Project Status Dashboard

> **Project**: `systolic-ai-accel` (8×8 INT8 Systolic Array AI Inference Accelerator Core)  
> **Repository**: `https://github.com/labixiaowang/systolic-ai-accel` (Public)  
> **Process / Flow**: 55nm CMOS | Linux EDA (VCS + DC/Genus + Formality + Innovus/ICC2 + DFT/ATPG)  
> **Current Phase**: `Phase 1 — Frontend RTL Design`  
> **Last Updated**: `2026-12-26`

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
- [~] **Phase 1: Frontend RTL** — All 9 modules implemented (`icg_cell`, `reset_sync`, `async_fifo`, `pe_int8`, `systolic_array`, `sram_sp_wrapper`, `pingpong_sram_ctrl`, `axi_lite_ctrl`, `ai_accel_top`) + `sim/filelist.f` + `lint_waivers.csv`; pending EDA Lint & Unit TB signoff
- [ ] **Phase 2: Verification** — PyTorch Golden Model, SV Unit TBs, Top-level self-checking regression
- [ ] **Phase 3: Synthesis & STA** — SDC, DC/Genus netlist, Formality LEC, baseline PPA
- [ ] **Phase 4: DFT & ATPG** — Scan Chain insertion, DRC clean, Stuck-at & Transition ATPG, post-DFT LEC
- [ ] **Phase 5: P&R & Portfolio** — Innovus/ICC2 GDSII, post-route STA, final PPA, README & interview notes

---

## 3. Active Module Tracker

| Module | File | RTL | Lint | Unit TB | Syn | DFT Ready | Notes |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :--- |
| `icg_cell` | `rtl/common/icg_cell.sv` | ☑ | ☐ | ☐ | ☐ | ☑ | Latch-based ICG + `test_en` + `USE_FOUNDRY_ICG` hook |
| `reset_sync` | `rtl/common/reset_sync.sv` | ☑ | ☐ | ☐ | ☐ | ☑ | Async assert, sync de-assert + `test_mode` bypass |
| `async_fifo` | `rtl/common/async_fifo.sv` | ☑ | ☐ | ☐ | ☐ | ☑ | 64-bit × 16 Gray-code CDC + pow2 elaboration check |
| `pe_int8` | `rtl/core/pe_int8.sv` | ☑ | ☐ | ☐ | ☐ | ☑ | INT8×INT8→INT32 WS MAC + stall-aware `en_i` |
| `systolic_array` | `rtl/core/systolic_array.sv` | ☑ | ☐ | ☐ | ☐ | ☑ | 8×8 PE grid + skew/deskew + registered ReLU/quant/clamp |
| `sram_sp_wrapper` | `rtl/mem/sram_sp_wrapper.sv` | ☑ | ☐ | ☐ | ☐ | ☑ | 64b×64 switchable regfile / `USE_FOUNDRY_SRAM` + DFT bypass |
| `pingpong_sram_ctrl` | `rtl/mem/pingpong_sram_ctrl.sv` | ☑ | ☐ | ☐ | ☐ | ☑ | Double-buffer Bank 0/1 + lossless FIFO_OUT backpressure |
| `axi_lite_ctrl` | `rtl/bus/axi_lite_ctrl.sv` | ☑ | ☐ | ☐ | ☐ | ☑ | 32-bit CSR + IRQ + CDC sync + registered ICG wake |
| `ai_accel_top` | `rtl/top/ai_accel_top.sv` | ☑ | ☐ | ☐ | ☐ | ☑ | Pure structural top integration (AXI4-Lite + AXI-Stream) |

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
