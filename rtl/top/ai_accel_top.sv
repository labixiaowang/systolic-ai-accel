`default_nettype none

// -----------------------------------------------------------------------------
// Module      : ai_accel_top
// Description : Top-level structural integration for systolic-ai-accel
//               (8x8 INT8 Weight-Stationary Systolic Array AI Accelerator).
//               Pure wiring module (no glue logic) connecting:
//                 - Dual reset synchronizers (with DFT test_mode bypass)
//                 - Latch-based core ICG cell (with DFT test_en bypass)
//                 - AXI4-Lite CSR & CDC controller
//                 - Input / Output 64-bit x 16 Gray-code Async FIFOs
//                 - Ping-Pong Double-Buffered SRAM Controller
//                 - 8x8 INT8 Systolic Array + Post-Processing
// -----------------------------------------------------------------------------
module ai_accel_top #(
    parameter int ARRAY_N    = 8,
    parameter int DATA_W     = 8,
    parameter int PSUM_W     = 32,
    parameter int FIFO_DEPTH = 16,
    parameter int SRAM_DEPTH = 64
) (
    // Clocks & Resets
    input  logic        bus_clk,        /* always-on: AXI4-Lite CSR & AXIS bus domain */
    input  logic        bus_rst_n,
    input  logic        core_clk,       /* gated via u_core_icg to gclk_core */
    input  logic        core_rst_n,

    // Shift-Left DFT Control
    input  logic        test_mode,
    input  logic        scan_en,

    // AXI4-Lite Slave (32-bit CSR, bus_clk domain)
    input  logic [7:0]  s_axil_awaddr,
    input  logic        s_axil_awvalid,
    output logic        s_axil_awready,
    input  logic [31:0] s_axil_wdata,
    input  logic [3:0]  s_axil_wstrb,
    input  logic        s_axil_wvalid,
    output logic        s_axil_wready,
    output logic [1:0]  s_axil_bresp,
    output logic        s_axil_bvalid,
    input  logic        s_axil_bready,
    input  logic [7:0]  s_axil_araddr,
    input  logic        s_axil_arvalid,
    output logic        s_axil_arready,
    output logic [31:0] s_axil_rdata,
    output logic [1:0]  s_axil_rresp,
    output logic        s_axil_rvalid,
    input  logic        s_axil_rready,

    // AXI-Stream Slave (Data In, 64-bit, bus_clk domain)
    input  logic [63:0] s_axis_tdata,
    input  logic        s_axis_tvalid,
    output logic        s_axis_tready,
    input  logic        s_axis_tlast,

    // AXI-Stream Master (Data Out, 64-bit, bus_clk domain)
    output logic [63:0] m_axis_tdata,
    output logic        m_axis_tvalid,
    input  logic        m_axis_tready,
    output logic        m_axis_tlast,

    // Interrupt (bus_clk domain)
    output logic        irq_done
);

    localparam int STREAM_W = ARRAY_N * DATA_W;

    // -------------------------------------------------------------------------
    // Internal Nets
    // -------------------------------------------------------------------------
    logic                bus_rst_sync_n;
    logic                core_rst_sync_n;
    logic                gclk_core;
    logic                dft_icg_test_en;

    // CSR <-> Core control & status
    logic                core_icg_wake_en;
    logic                core_start_pulse;
    logic                core_mode;
    logic                core_relu_en;
    logic [7:0]          core_num_rows;
    logic [4:0]          core_right_shift;
    logic signed [7:0]   core_zero_point;
    logic                core_busy;
    logic                core_done_pulse;
    logic                core_active_bank;

    // Async FIFO In
    logic                fifo_in_winc;
    logic                fifo_in_full;
    logic                fifo_in_rinc;
    logic [STREAM_W-1:0] fifo_in_rdata;
    logic                fifo_in_empty;

    // Async FIFO Out (carries 64-bit row data + 1-bit tile-end TLAST sideband)
    logic                fifo_out_winc;
    logic                fifo_out_wlast;
    logic [STREAM_W-1:0] fifo_out_wdata;
    logic                fifo_out_full;
    logic                fifo_out_rinc;
    logic                fifo_out_empty;

    // Ping-Pong SRAM Ctrl <-> Systolic Array
    logic                array_en;
    logic                array_weight_load_en;
    logic                array_act_valid;
    logic [STREAM_W-1:0] array_in_data;
    logic                array_out_valid;
    logic [STREAM_W-1:0] array_out_data;

    // Input s_axis_tlast is optional (input framing governed by CFG_DIM.num_rows);
    // Output m_axis_tlast asserts high on the final row beat of each completed tile.
    logic unused_s_axis_tlast;
    assign unused_s_axis_tlast = s_axis_tlast;

    // AXI-Stream <-> Async FIFO wiring
    assign s_axis_tready = !fifo_in_full;
    assign fifo_in_winc  = s_axis_tvalid && s_axis_tready;

    assign m_axis_tvalid = !fifo_out_empty;
    assign fifo_out_rinc = m_axis_tvalid && m_axis_tready;

    // DFT clock-gating override
    assign dft_icg_test_en = test_mode || scan_en;

    // -------------------------------------------------------------------------
    // Reset Synchronizers (Shift-Left DFT test_mode bypass)
    // -------------------------------------------------------------------------
    reset_sync #(
        .SYNC_STAGES (2)
    ) u_bus_rst_sync (
        .clk_i      (bus_clk),
        .rst_n_i    (bus_rst_n),
        .test_mode_i(test_mode),
        .rst_n_o    (bus_rst_sync_n)
    );

    reset_sync #(
        .SYNC_STAGES (2)
    ) u_core_rst_sync (
        .clk_i      (core_clk),
        .rst_n_i    (core_rst_n),
        .test_mode_i(test_mode),
        .rst_n_o    (core_rst_sync_n)
    );

    // -------------------------------------------------------------------------
    // Core Clock Gating (ICG)
    // -------------------------------------------------------------------------
    icg_cell u_core_icg (
        .clk_i    (core_clk),
        .en_i     (core_icg_wake_en),
        .test_en_i(dft_icg_test_en),
        .gclk_o   (gclk_core)
    );

    // -------------------------------------------------------------------------
    // AXI4-Lite CSR & CDC Controller
    // -------------------------------------------------------------------------
    axi_lite_ctrl #(
        .ADDR_W (8),
        .DATA_W (32)
    ) u_axi_lite_ctrl (
        .bus_clk_i           (bus_clk),
        .bus_rst_n_i         (bus_rst_sync_n),
        .core_clk_i          (core_clk),
        .core_rst_n_i        (core_rst_sync_n),
        .s_axil_awaddr_i     (s_axil_awaddr),
        .s_axil_awvalid_i    (s_axil_awvalid),
        .s_axil_awready_o    (s_axil_awready),
        .s_axil_wdata_i      (s_axil_wdata),
        .s_axil_wstrb_i      (s_axil_wstrb),
        .s_axil_wvalid_i     (s_axil_wvalid),
        .s_axil_wready_o     (s_axil_wready),
        .s_axil_bresp_o      (s_axil_bresp),
        .s_axil_bvalid_o     (s_axil_bvalid),
        .s_axil_bready_i     (s_axil_bready),
        .s_axil_araddr_i     (s_axil_araddr),
        .s_axil_arvalid_i    (s_axil_arvalid),
        .s_axil_arready_o    (s_axil_arready),
        .s_axil_rdata_o      (s_axil_rdata),
        .s_axil_rresp_o      (s_axil_rresp),
        .s_axil_rvalid_o     (s_axil_rvalid),
        .s_axil_rready_i     (s_axil_rready),
        .fifo_in_full_i      (fifo_in_full),
        .fifo_out_empty_i    (fifo_out_empty),
        .fifo_in_empty_core_i(fifo_in_empty),
        .core_busy_i         (core_busy),
        .core_done_pulse_i   (core_done_pulse),
        .core_active_bank_i  (core_active_bank),
        .core_icg_wake_en_o  (core_icg_wake_en),
        .core_start_pulse_o  (core_start_pulse),
        .core_mode_o         (core_mode),
        .core_relu_en_o      (core_relu_en),
        .core_num_rows_o     (core_num_rows),
        .core_right_shift_o  (core_right_shift),
        .core_zero_point_o   (core_zero_point),
        .irq_done_o          (irq_done)
    );

    // -------------------------------------------------------------------------
    // CDC Async FIFOs (64-bit x 16, Gray-code)
    // -------------------------------------------------------------------------
    async_fifo #(
        .DATA_W (STREAM_W),
        .DEPTH  (FIFO_DEPTH)
    ) u_fifo_in (
        .wclk_i   (bus_clk),
        .wrst_n_i (bus_rst_sync_n),
        .winc_i   (fifo_in_winc),
        .wdata_i  (s_axis_tdata),
        .wfull_o  (fifo_in_full),
        .rclk_i   (core_clk),
        .rrst_n_i (core_rst_sync_n),
        .rinc_i   (fifo_in_rinc),
        .rdata_o  (fifo_in_rdata),
        .rempty_o (fifo_in_empty)
    );

    async_fifo #(
        .DATA_W (STREAM_W + 1),
        .DEPTH  (FIFO_DEPTH)
    ) u_fifo_out (
        .wclk_i   (core_clk),
        .wrst_n_i (core_rst_sync_n),
        .winc_i   (fifo_out_winc),
        .wdata_i  ({fifo_out_wlast, fifo_out_wdata}),
        .wfull_o  (fifo_out_full),
        .rclk_i   (bus_clk),
        .rrst_n_i (bus_rst_sync_n),
        .rinc_i   (fifo_out_rinc),
        .rdata_o  ({m_axis_tlast, m_axis_tdata}),
        .rempty_o (fifo_out_empty)
    );

    // -------------------------------------------------------------------------
    // Ping-Pong Double-Buffered SRAM Controller (gated core clock)
    // -------------------------------------------------------------------------
    pingpong_sram_ctrl #(
        .ARRAY_N (ARRAY_N),
        .DATA_W  (STREAM_W),
        .DEPTH   (SRAM_DEPTH)
    ) u_pingpong_ctrl (
        .clk_i                 (gclk_core),
        .rst_n_i               (core_rst_sync_n),
        .test_mode_i           (test_mode),
        .gclk_active_i         (core_icg_wake_en),
        .start_pulse_i         (core_start_pulse),
        .mode_i                (core_mode),
        .num_rows_i            (core_num_rows),
        .busy_o                (core_busy),
        .done_pulse_o          (core_done_pulse),
        .active_bank_o         (core_active_bank),
        .fifo_in_empty_i       (fifo_in_empty),
        .fifo_in_data_i        (fifo_in_rdata),
        .fifo_in_rinc_o        (fifo_in_rinc),
        .array_en_o            (array_en),
        .array_weight_load_en_o(array_weight_load_en),
        .array_act_valid_o     (array_act_valid),
        .array_data_o          (array_in_data),
        .array_out_valid_i     (array_out_valid),
        .array_out_data_i      (array_out_data),
        .fifo_out_full_i       (fifo_out_full),
        .fifo_out_winc_o       (fifo_out_winc),
        .fifo_out_last_o       (fifo_out_wlast),
        .fifo_out_data_o       (fifo_out_wdata)
    );

    // -------------------------------------------------------------------------
    // 8x8 INT8 Weight-Stationary Systolic Array (gated core clock)
    // -------------------------------------------------------------------------
    systolic_array #(
        .ARRAY_N (ARRAY_N),
        .DATA_W  (DATA_W),
        .PSUM_W  (PSUM_W)
    ) u_systolic_array (
        .clk_i           (gclk_core),
        .rst_n_i         (core_rst_sync_n),
        .en_i            (array_en),
        .weight_load_en_i(array_weight_load_en),
        .weight_row_i    (array_in_data),
        .act_valid_i     (array_act_valid),
        .act_col_i       (array_in_data),
        .relu_en_i       (core_relu_en),
        .right_shift_i   (core_right_shift),
        .zero_point_i    (core_zero_point),
        .out_valid_o     (array_out_valid),
        .out_row_o       (array_out_data)
    );

endmodule

`default_nettype wire
