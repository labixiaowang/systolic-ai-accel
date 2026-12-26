# Architecture Specification — `systolic-ai-accel` (Phase 0 Draft)

> **Status**: `DRAFT — Pending Phase 0 Architecture Freeze`  
> **Target Process**: 55nm CMOS  
> **Version**: v0.1 (2026-12-26)

---

## 1. System Overview

`systolic-ai-accel` is a lightweight INT8 neural network inference accelerator core designed to attach to a host SoC (ARM / RISC-V) via an AXI interface. It executes tiled General Matrix Multiplication (`C = A × B`, plus optional bias/ReLU/requantization) on an **8×8 INT8 Systolic Array**.

```mermaid
flowchart LR
    subgraph BusDomain["Bus Clock Domain (bus_clk, e.g. 100 MHz)"]
        AXI["AXI4-Lite CSR\n(Start/Status/Config)"]
        DATA_IN["Data In Interface\n(AXI-Stream / Slave)"]
        DATA_OUT["Data Out Interface\n(AXI-Stream / Slave)"]
    end

    subgraph CDC["CDC Boundary"]
        FIFO_IN["Async FIFO\n(Gray-Code)"]
        FIFO_OUT["Async FIFO\n(Gray-Code)"]
        SYNC["2-FF Sync\n(Start/Done/Reset)"]
    end

    subgraph CoreDomain["Core Clock Domain (core_clk, e.g. 250 MHz, ICG Gated)"]
        CTRL["Main FSM &\nPing-Pong Controller"]
        SRAM_A["Ping-Pong SRAM\n(Bank 0 / Bank 1)"]
        SA["8x8 INT8\nSystolic Array"]
        PP["Post-Proc\n(Requant / ReLU)"]
    end

    AXI --> SYNC --> CTRL
    DATA_IN --> FIFO_IN --> SRAM_A
    SRAM_A --> SA --> PP --> FIFO_OUT --> DATA_OUT
    CTRL --> SRAM_A
    CTRL --> SA
```

---

## 2. Proposed Architectural Decisions (To Be Frozen in Phase 0)

| Item | Proposed Default | Alternatives | Status |
| :--- | :--- | :--- | :--- |
| **Array Size** | 8×8 PE (64 MACs/cycle) | 16×16 (4× area/sim time) | Pending |
| **Dataflow** | **Weight-Stationary (WS)** | Output-Stationary (OS) | Pending |
| **Numeric Precision** | `INT8 × INT8 → INT32` acc → `INT8` clamp | Keep raw INT32 output | Pending |
| **Clock Domains** | `bus_clk` = 100 MHz, `core_clk` = 250 MHz | Single clock (no CDC) | Pending |
| **Reset Scheme** | Active-low `rst_n`, async assert / sync de-assert | Pure sync reset | Pending |
| **Low Power** | Latch-based ICG on array & SRAM ctrl (`en \| test_en`) | No clock gating | Pending |
| **DFT Hooks** | Primary `test_mode`, `scan_en`, `scan_in[]`, `scan_out[]` | Added post-RTL | Frozen (Shift-Left) |

---

## 3. Compute Core & Dataflow (Weight-Stationary Default)

In a **Weight-Stationary (WS)** 8×8 array:
1. **Weight Load Phase** (8 cycles): Weights `W[7:0][7:0]` are shifted vertically into each PE and latched locally.
2. **Compute Phase**:
   - Activations `A` enter from the **left** edge, skewed diagonally by 1 cycle per row (`row i` delayed by `i` cycles), and propagate **left → right**.
   - Partial sums `Psum` (INT32) flow **top → bottom**: `psum_out = psum_in + (act_in * weight_reg)`.
   - Completed 8-element dot products emerge from the bottom edge, skewed by 1 cycle per column.
3. **Throughput**: Once filled, the array produces 64 MACs/cycle with high weight reuse.

---

## 4. Clock & Reset Plan

| Clock / Reset | Domain | Target Freq | Notes |
| :--- | :--- | :--- | :--- |
| `bus_clk` | Bus / CSR / Data I/O | 100 MHz | AXI4-Lite + Async FIFO bus side |
| `core_clk` | Systolic Core & SRAM | 250 MHz | Gated via `icg_cell` when idle |
| `bus_rst_n` | Bus Domain | Async assert, sync de-assert | Bypassed directly in `test_mode=1` |
| `core_rst_n` | Core Domain | Async assert, sync de-assert | Bypassed directly in `test_mode=1` |

---

## 5. Draft Register Map (AXI4-Lite, 32-bit)

| Offset | Name | Access | Description |
| :--- | :--- | :---: | :--- |
| `0x00` | `CTRL` | R/W | `[0]` `start` (W1P), `[1]` `weight_load_en`, `[2]` `relu_en`, `[3]` `icg_en` |
| `0x04` | `STATUS` | R | `[0]` `busy`, `[1]` `done` (W1C), `[2]` `fifo_in_full`, `[3]` `fifo_out_empty` |
| `0x08` | `CFG_DIM` | R/W | `[7:0]` `tile_k` (number of K-tiles / inner loop length) |
| `0x0C` | `CFG_QUANT` | R/W | `[4:0]` `right_shift` (post-MAC scaling shift), `[15:8]` `zero_point` |
| `0x10` | `IRQ_EN` | R/W | `[0]` `done_irq_en` |
| `0x14` | `VERSION` | R | Fixed ID: `0x5341_0100` (`"SA" v1.0`) |

---

## 6. DFT Shift-Left Requirements (Mandatory for Phase 1 RTL)
- No internally generated clocks or gated clocks outside `icg_cell`.
- `icg_cell` MUST include `test_en` OR'd with functional enable so scan shift is never blocked.
- All asynchronous resets MUST be muxed to primary `rst_n` when `test_mode == 1`.
- Plan observation/bypass flops around SRAM boundaries if blackbox SRAM macros are used, to ensure **Stuck-at ATPG > 98%**.
