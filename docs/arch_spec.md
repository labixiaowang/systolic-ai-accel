# Architecture Specification — `systolic-ai-accel` (v1.0 FROZEN)

> **Status**: `FROZEN (Phase 0 Gate Passed)`  
> **Target Process**: 55nm CMOS  
> **Version**: v1.0 (`2026-12-26`)

---

## 1. System Overview & Frozen KPIs

`systolic-ai-accel` is a lightweight INT8 neural network inference accelerator core designed to attach to a host SoC (ARM / RISC-V) via **AXI4-Lite (CSR)** + **AXI-Stream (Data I/O)**. It executes tiled General Matrix Multiplication (`C = A × B`, with optional ReLU and INT8 requantization/clamping) on an **8×8 INT8 Weight-Stationary Systolic Array**.

| Parameter | Frozen Specification |
| :--- | :--- |
| **Compute Array** | 8×8 INT8 PE (64 MACs/cycle) |
| **Dataflow** | **Weight-Stationary (WS)** — Google TPU style |
| **Numeric Precision** | `INT8 × INT8 → INT32` accumulation → shift/clamp to `INT8` (optional ReLU) |
| **Clock Domains** | `bus_clk` = **100 MHz** (10.0 ns), `core_clk` = **250 MHz** (4.0 ns) |
| **Peak Throughput** | `2 × 64 × 250 MHz = 32.0 GOPS` (INT8) |
| **Reset Scheme** | Active-low `bus_rst_n` / `core_rst_n` (async assert, sync de-assert; `test_mode` bypass) |
| **On-Chip Buffer** | Ping-Pong Double-Buffered SRAM Wrapper (2 banks × 64-bit × 64 depth = 1 KB, `USE_FOUNDRY_SRAM` switchable) |
| **Bus Interfaces** | AXI4-Lite Slave (32-bit CSR) + AXI-Stream Slave (`s_axis`, 64-bit) + AXI-Stream Master (`m_axis`, 64-bit) |
| **Low Power** | Latch-based `icg_cell` gating `core_clk` on array & SRAM controller (`en \| test_en`) |
| **DFT Target** | Shift-left DFT-ready RTL; Scan Chains + ATPG **Stuck-at > 98%**, **Transition > 90%** |

```mermaid
flowchart LR
    subgraph BusDomain["Bus Clock Domain (bus_clk = 100 MHz)"]
        AXI["AXI4-Lite Slave\n(32-bit CSR & IRQ)"]
        AXIS_IN["AXI-Stream Slave\n(s_axis, 64-bit)"]
        AXIS_OUT["AXI-Stream Master\n(m_axis, 64-bit)"]
    end

    subgraph CDC["CDC Boundary"]
        FIFO_IN["Async FIFO In\n(64-bit × 16, Gray-Code)"]
        FIFO_OUT["Async FIFO Out\n(64-bit × 16, Gray-Code)"]
        SYNC["2-FF Sync\n(Start/Done/Cfg)"]
    end

    subgraph CoreDomain["Core Clock Domain (core_clk = 250 MHz, ICG Gated)"]
        CTRL["Main FSM &\nPing-Pong Controller"]
        SRAM["Ping-Pong SRAM\n(Bank 0 / Bank 1, 64b×64)"]
        SA["8×8 INT8 WS\nSystolic Array"]
        PP["Post-Proc\n(ReLU + Shift + INT8 Clamp)"]
    end

    AXI --> SYNC --> CTRL
    AXIS_IN --> FIFO_IN --> SRAM
    SRAM --> SA --> PP --> FIFO_OUT --> AXIS_OUT
    CTRL --> SRAM
    CTRL --> SA
```

---

## 2. Weight-Stationary (WS) Dataflow & Cycle-by-Cycle Example

### 2.1 How Each PE Works (`pe_int8`)
- Holds a local 8-bit signed weight register `w_reg`.
- **Weight Load Mode (`weight_load_en = 1`)**: shifts weights vertically top → bottom (`w_reg <= w_in`) over `N = 8` cycles so all 64 PEs are loaded.
- **Compute Mode (`en = 1`)**:
  - `act_out <= act_in` (passes activation left → right by 1 cycle)
  - `psum_out <= psum_in + ($signed(act_in) * $signed(w_reg))` (INT32 partial sum flows top → bottom by 1 cycle)

### 2.2 2×2 Mini-Example (Intuition for 8×8 Skewing)
To compute `C = A × W` for 2×2 matrices (weights `W00, W01, W10, W11` pre-loaded in PE[0,0..1,1]):
- Row 0 activations enter at `t = 0`: `A00` at `t=0`, `A10` at `t=1`.
- Row 1 activations are skewed by 1 cycle: `A01` at `t=1`, `A11` at `t=2`.

| Cycle | PE[0,0] (`W00`) | PE[0,1] (`W01`) | PE[1,0] (`W10`) | PE[1,1] (`W11`) | Output Emerging |
| :---: | :--- | :--- | :--- | :--- | :--- |
| `t=0` | `A00*W00` | idle | idle | idle | — |
| `t=1` | `A10*W00` | `A00*W01` | `+ A01*W10` → **`C00`** | idle | **`C00`** (col 0) |
| `t=2` | idle | `A10*W01` | `+ A11*W10` → **`C10`** | `+ A01*W11` → **`C01`** | **`C10`** (col 0), **`C01`** (col 1) |
| `t=3` | idle | idle | idle | `+ A11*W11` → **`C11`** | **`C11`** (col 1) |

In the full **8×8 array**:
- Input skew buffer delays row `r` (`r = 0..7`) by `r` cycles.
- Output deskew buffer delays column `c` (`c = 0..7`) by `7 - c` cycles so all 8 INT8 results of a row align into a single 64-bit word pushed to `FIFO_OUT`.

---

## 3. Ping-Pong SRAM Architecture

- **Organization**: Two identical single-port SRAM banks (`Bank 0` and `Bank 1`), each `64-bit wide × 64 deep` (512 Bytes/bank, 1 KB total).
  - One 64-bit word stores 8 × INT8 elements — matching 1 full row/column feed per cycle to the 8×8 array.
- **Double Buffering**:
  - While `Bank 0` streams activations into the 8×8 array, `Bank 1` concurrently accepts the next tile from `FIFO_IN` (and vice versa).
  - Bank roles swap automatically on tile completion, hiding bus transfer latency.
- **55nm Implementation Strategy**:
  - Encapsulated in `rtl/mem/sram_sp_wrapper.sv`.
  - Default mode: synthesizable register-file array (works out-of-the-box in VCS, DC/Genus, DFT, Innovus/ICC2).
  - Foundry mode (`+define+USE_FOUNDRY_SRAM`): instantiates 55nm Foundry SRAM macro with bypass/shadow-logic hooks for DFT ATPG.

---

## 4. Clock, Reset & CDC Plan

| Signal | Domain | Frequency | CDC / DFT Handling |
| :--- | :--- | :---: | :--- |
| `bus_clk` | Bus / CSR / AXIS | 100 MHz | Primary clock; `set_clock_groups -asynchronous` vs. `core_clk` |
| `core_clk` | Core / SRAM / Array | 250 MHz | Primary clock; gated via `icg_cell` (`gclk_core`) when `idle` |
| `bus_rst_n` | Bus Domain | — | Async assert, 2-FF sync de-assert; muxed to primary in `test_mode=1` |
| `core_rst_n` | Core Domain | — | Async assert, 2-FF sync de-assert; muxed to primary in `test_mode=1` |
| `FIFO_IN` / `FIFO_OUT` | `bus_clk` ↔ `core_clk` | — | 64-bit × 16-entry Gray-code pointer Async FIFO |
| `start` / `done` | `bus_clk` ↔ `core_clk` | — | Pulse toggle synchronizer (2-FF) |

---

## 5. Frozen Register Map (AXI4-Lite, 32-bit)

| Offset | Name | Access | Reset | Field Description |
| :--- | :--- | :---: | :---: | :--- |
| `0x00` | `CTRL` | R/W | `0x0000_0008` | `[0]` `start` (W1P), `[1]` `mode` (`0`=Compute, `1`=Weight Load), `[2]` `relu_en`, `[3]` `icg_en` (default 1) |
| `0x04` | `STATUS` | R/W1C | `0x0000_0008` | `[0]` `busy` (R), `[1]` `done` (W1C), `[2]` `fifo_in_full` (R), `[3]` `fifo_out_empty` (R), `[4]` `active_bank` (R) |
| `0x08` | `CFG_DIM` | R/W | `0x0000_0008` | `[7:0]` `num_rows` (number of activation vectors per tile, 1..64) |
| `0x0C` | `CFG_QUANT` | R/W | `0x0000_0000` | `[4:0]` `right_shift` (arithmetic right shift 0..31 before INT8 clamp), `[15:8]` `zero_point` (signed INT8) |
| `0x10` | `IRQ_EN` | R/W | `0x0000_0000` | `[0]` `done_irq_en` |
| `0x14` | `VERSION` | R | `0x5341_0100` | Fixed IP ID: `"SA" v1.0` |

---

## 6. Top-Level Interface (`ai_accel_top`)

- **Clocks & Resets**: `bus_clk`, `bus_rst_n`, `core_clk`, `core_rst_n`
- **DFT Control**: `test_mode`, `scan_en` (scan data chains `scan_in[]`/`scan_out[]` inserted in Phase 4)
- **AXI4-Lite Slave**: `s_axil_awaddr[7:0]`, `awvalid`, `awready`, `wdata[31:0]`, `wstrb[3:0]`, `wvalid`, `wready`, `bresp[1:0]`, `bvalid`, `bready`, `araddr[7:0]`, `arvalid`, `arready`, `rdata[31:0]`, `rresp[1:0]`, `rvalid`, `rready`
- **AXI-Stream Slave (Data In)**: `s_axis_tdata[63:0]`, `s_axis_tvalid`, `s_axis_tready`, `s_axis_tlast`
- **AXI-Stream Master (Data Out)**: `m_axis_tdata[63:0]`, `m_axis_tvalid`, `m_axis_tready`, `m_axis_tlast`
- **Interrupt**: `irq_done`

---

## 7. Mandatory Shift-Left DFT & Low-Power Rules (Phase 1 Enforcement)
1. **ICG Only**: Never write `assign gclk = clk & en;`. Always instantiate `icg_cell` with `.test_en(test_mode | scan_en)`.
2. **Reset Controllability**: `reset_sync` module must bypass the synchronizer chain directly to raw `rst_n` when `test_mode == 1`.
3. **No Latches / No Tri-States / No Comb Loops**: Every `always_comb` assigns default values at the top.
4. **Synchronous Design**: Single active clock edge (`posedge`) per flip-flop; no internal clock dividers.

---

## 8. Clock Power Budget, Backpressure & Architectural Risk Sign-off (`architecture` Skill Handoff)

### 8.1 Clock Gating & Power Budget (`clock_power_budget`)
| Clock Domain | Frequency | Est. Activity ($\alpha$) | Gating Class | Gated Register Bits | Total Domain Reg Bits | ICG Coverage |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| `bus_clk` | 100 MHz | ~0.42 (AXI burst) | Always-On | 0 | ~1,170 | 0% (Always-On) |
| `core_clk` (Regfile SRAM) | 250 MHz | ~0.12 (bursty tiles) | **High (`u_core_icg`)** | 12,635 | 13,734 | **92.0%** ($\ge 60\%$ target) |
| `core_clk` (Foundry SRAM) | 250 MHz | ~0.12 (bursty tiles) | **High (`u_core_icg`)** | 4,443 | 5,542 | **80.2%** ($\ge 60\%$ target) |

### 8.2 Backpressure, Packet Framing & Known V1 Scope Boundaries
- **Lossless Backpressure**: When downstream `m_axis_tready == 0` fills `u_fifo_out` (`wfull == 1`), `pingpong_sram_ctrl` deasserts `pipe_advance` and `array_en_o`, freezing SRAM read pointers, skew/deskew shift registers, and all 64 PE accumulators in lockstep with zero dropped beats.
- **AXI-Stream `m_axis_tlast` Framing**: `pingpong_sram_ctrl` marks the final output row of every tile (`out_cnt_d == tile_words_q`) and carries the 1-bit `TLAST` sideband through `u_fifo_out` (`65-bit` width) so SoC AXI-Stream DMA controllers receive exact packet boundaries.
- **V1 Tiling Scope Note (Future V2 Enhancement)**: V1 outputs quantized `INT8` per tile ($M \times 8$ times $8 \times 8$). For deep layers with inner accumulation dimension $K > 8$, cross-$K$ partial-sum accumulation is currently performed on the host or scheduled for V2 on-chip INT32 accumulation buffer extension.

