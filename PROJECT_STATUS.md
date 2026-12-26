# Project Status Dashboard

> **Project**: `systolic-ai-accel` (8×8 INT8 Systolic Array AI Inference Accelerator Core)  
> **Repository**: `https://github.com/labixiaowang/systolic-ai-accel` (Public)  
> **Process / Flow**: 55nm CMOS | Linux EDA (VCS + DC/Genus + Formality + Innovus/ICC2 + DFT/ATPG)  
> **Current Phase**: `Phase 0 — Architecture Freeze`  
> **Last Updated**: `2026-12-26`

---

## 1. Target KPIs

| Metric | Target | Current / Measured | Status |
| :--- | :--- | :--- | :--- |
| Compute Array | 8×8 INT8 PE (64 MACs/cycle) | Spec Draft | Pending Freeze |
| Target Frequency (`core_clk`) | 200–300 MHz (TBD in Phase 0) | TBD | Pending Freeze |
| Peak Throughput | 25.6–38.4 GOPS @ 200–300 MHz | TBD | Pending Freeze |
| Core Area / Gate Count | TBD (55nm post-syn baseline) | TBD | Pending |
| Total Power (ICG On) | TBD | TBD | Pending |
| DFT Stuck-at Coverage | > 98% | TBD | Pending |
| DFT Transition Coverage | > 90% | TBD | Pending |

---

## 2. Phase Milestones (WBS)

- [ ] **Phase 0: Architecture Freeze** — `docs/arch_spec.md`, register map, clock/reset plan, directory setup *(In Progress)*
- [ ] **Phase 1: Frontend RTL** — PE, Systolic Array, Async FIFO, Ping-Pong SRAM Ctrl, ICG, AXI Wrapper, Top
- [ ] **Phase 2: Verification** — PyTorch Golden Model, SV Unit TBs, Top-level self-checking regression
- [ ] **Phase 3: Synthesis & STA** — SDC, DC/Genus netlist, Formality LEC, baseline PPA
- [ ] **Phase 4: DFT & ATPG** — Scan Chain insertion, DRC clean, Stuck-at & Transition ATPG, post-DFT LEC
- [ ] **Phase 5: P&R & Portfolio** — Innovus/ICC2 GDSII, post-route STA, final PPA, README & interview notes

---

## 3. Active Module Tracker

| Module | File | RTL | Lint | Unit TB | Syn | DFT Ready | Notes |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :--- |
| `icg_cell` | `rtl/common/icg_cell.sv` | ☐ | ☐ | ☐ | ☐ | ☐ | Latch-based ICG + `test_en` |
| `async_fifo` | `rtl/common/async_fifo.sv` | ☐ | ☐ | ☐ | ☐ | ☐ | Gray-code CDC |
| `pe_int8` | `rtl/core/pe_int8.sv` | ☐ | ☐ | ☐ | ☐ | ☐ | INT8×INT8→INT32 MAC |
| `systolic_array` | `rtl/core/systolic_array.sv` | ☐ | ☐ | ☐ | ☐ | ☐ | 8×8 PE grid |
| `pingpong_sram_ctrl` | `rtl/mem/pingpong_sram_ctrl.sv` | ☐ | ☐ | ☐ | ☐ | ☐ | Double-buffer control |
| `axi_lite_ctrl` | `rtl/bus/axi_lite_ctrl.sv` | ☐ | ☐ | ☐ | ☐ | ☐ | CSR + IRQ (can reuse `SKD_EE213_AXI` patterns) |
| `ai_accel_top` | `rtl/top/ai_accel_top.sv` | ☐ | ☐ | ☐ | ☐ | ☐ | Top integration |

---

## 4. Open Decisions & Risks (Phase 0 Freeze Checklist)

| ID | Risk / Question | Impact | Mitigation / Decision | Status |
| :--- | :--- | :--- | :--- | :--- |
| D1 | Systolic dataflow: Weight-Stationary (WS) vs. Output-Stationary (OS) | PE structure & SRAM BW | Recommend **Weight-Stationary (WS)** (Google TPU style) | Open |
| D2 | Clock frequencies: `bus_clk` vs. `core_clk` | CDC Async FIFO & 55nm STA | Recommend `bus_clk = 100 MHz`, `core_clk = 250 MHz` | Open |
| D3 | SRAM implementation in 55nm: Foundry SRAM macro (`.lib`/`.lef`) vs. Register-File / Blackbox | P&R & DFT shadow logic | Confirm if 55nm PDK includes SRAM compiler/macros | Open |
| D4 | Data interface: AXI4-Lite CSR + AXI-Stream (or AXI4 Slave) for data loading | Bus complexity & TB scope | Recommend AXI4-Lite (CSR) + AXI-Stream (Data In/Out) | Open |

---

## 5. Session Log

- `2026-12-26`: Initialized workspace structure, `PROJECT_STATUS.md`, and `docs/arch_spec.md` draft; created public GitHub repository `labixiaowang/systolic-ai-accel`; started Phase 0.
