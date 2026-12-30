`default_nettype none

// -----------------------------------------------------------------------------
// Module      : axi_lite_ctrl
// Description : 32-bit AXI4-Lite Slave CSR block, interrupt controller, CDC
//               synchronizers (bus_clk <-> core_clk), and registered ICG
//               wakeup controller (prevents core clock-gating deadlock).
//
//               Register Map (docs/arch_spec.md v1.0 Frozen):
//                 0x00 CTRL      (R/W,  reset 0x0000_0008)
//                 0x04 STATUS    (R/W1C, reset 0x0000_0008 when fifo_out empty)
//                 0x08 CFG_DIM   (R/W,  reset 0x0000_0008)
//                 0x0C CFG_QUANT (R/W,  reset 0x0000_0000)
//                 0x10 IRQ_EN    (R/W,  reset 0x0000_0000)
//                 0x14 VERSION   (R,    0x5341_0100 = "SA" v1.0)
// -----------------------------------------------------------------------------
module axi_lite_ctrl #(
    parameter int ADDR_W = 8,
    parameter int DATA_W = 32
) (
    // Bus clock domain (100 MHz, always-on: CSR & AXI4-Lite interface)
    input  logic                bus_clk_i,
    input  logic                bus_rst_n_i,

    // Core clock domain (250 MHz, ungated: CDC & ICG wakeup logic)
    input  logic                core_clk_i,
    input  logic                core_rst_n_i,

    // AXI4-Lite Slave Interface
    input  logic [ADDR_W-1:0]   s_axil_awaddr_i,
    input  logic                s_axil_awvalid_i,
    output logic                s_axil_awready_o,
    input  logic [DATA_W-1:0]   s_axil_wdata_i,
    input  logic [DATA_W/8-1:0] s_axil_wstrb_i,
    input  logic                s_axil_wvalid_i,
    output logic                s_axil_wready_o,
    output logic [1:0]          s_axil_bresp_o,
    output logic                s_axil_bvalid_o,
    input  logic                s_axil_bready_i,
    input  logic [ADDR_W-1:0]   s_axil_araddr_i,
    input  logic                s_axil_arvalid_i,
    output logic                s_axil_arready_o,
    output logic [DATA_W-1:0]   s_axil_rdata_o,
    output logic [1:0]          s_axil_rresp_o,
    output logic                s_axil_rvalid_o,
    input  logic                s_axil_rready_i,

    // FIFO status (bus_clk domain)
    input  logic                fifo_in_full_i,
    input  logic                fifo_out_empty_i,

    // Core status & wakeup inputs (core_clk domain)
    input  logic                fifo_in_empty_core_i,
    input  logic                core_busy_i,
    input  logic                core_done_pulse_i,
    input  logic                core_active_bank_i,

    // Control & configuration outputs (core_clk domain)
    output logic                core_icg_wake_en_o,
    output logic                core_start_pulse_o,
    output logic                core_mode_o,
    output logic                core_relu_en_o,
    output logic [7:0]          core_num_rows_o,
    output logic [4:0]          core_right_shift_o,
    output logic signed [7:0]   core_zero_point_o,

    // Interrupt output (bus_clk domain)
    output logic                irq_done_o
);

    localparam logic [ADDR_W-1:0] ADDR_CTRL      = 8'h00;
    localparam logic [ADDR_W-1:0] ADDR_STATUS    = 8'h04;
    localparam logic [ADDR_W-1:0] ADDR_CFG_DIM   = 8'h08;
    localparam logic [ADDR_W-1:0] ADDR_CFG_QUANT = 8'h0C;
    localparam logic [ADDR_W-1:0] ADDR_IRQ_EN    = 8'h10;
    localparam logic [ADDR_W-1:0] ADDR_VERSION   = 8'h14;

    localparam logic [DATA_W-1:0] IP_VERSION     = 32'h5341_0100;
    localparam logic [1:0]        AXI_RESP_OKAY  = 2'b00;

    // -------------------------------------------------------------------------
    // CSR Registers (bus_clk domain)
    // -------------------------------------------------------------------------
    logic        ctrl_mode_q;
    logic        ctrl_relu_en_q;
    logic        ctrl_icg_en_q;
    logic        status_done_q;
    logic [7:0]  cfg_num_rows_q;
    logic [4:0]  cfg_right_shift_q;
    logic [7:0]  cfg_zero_point_q;
    logic        irq_done_en_q;

    // Toggle register for start pulse CDC (bus_clk -> core_clk)
    logic        start_tog_bus_q;

    // -------------------------------------------------------------------------
    // AXI4-Lite Write Channel Capture (handles independent AW / W arrival)
    // -------------------------------------------------------------------------
    logic              aw_cap_q;
    logic [ADDR_W-1:0] awaddr_q;
    logic              w_cap_q;
    logic [DATA_W-1:0] wdata_q;
    logic [3:0]        wstrb_q;
    logic              bvalid_q;

    logic              aw_fire;
    logic              w_fire;
    logic              wr_commit;
    logic [ADDR_W-1:0] wr_addr;
    logic [DATA_W-1:0] wr_data;
    logic [3:0]        wr_strb;

    assign s_axil_awready_o = (!aw_cap_q) && (!bvalid_q);
    assign s_axil_wready_o  = (!w_cap_q)  && (!bvalid_q);
    assign s_axil_bvalid_o  = bvalid_q;
    assign s_axil_bresp_o   = AXI_RESP_OKAY;

    assign aw_fire   = s_axil_awvalid_i && s_axil_awready_o;
    assign w_fire    = s_axil_wvalid_i  && s_axil_wready_o;
    assign wr_commit = (aw_cap_q || aw_fire) && (w_cap_q || w_fire) && (!bvalid_q);
    assign wr_addr   = aw_cap_q ? awaddr_q : s_axil_awaddr_i;
    assign wr_data   = w_cap_q  ? wdata_q  : s_axil_wdata_i;
    assign wr_strb   = w_cap_q  ? wstrb_q  : s_axil_wstrb_i;

    // Upper CSR data/strobe bits are reserved in v1.0 register map
    logic unused_wr_upper;
    assign unused_wr_upper = &{1'b0, wr_data[31:16], wr_strb[3:2]};

    // -------------------------------------------------------------------------
    // CDC: core_clk -> bus_clk (done toggle, busy, active_bank)
    // -------------------------------------------------------------------------
    logic       done_tog_core_q;
    logic [2:0] done_sync_bus_q;
    logic       done_pulse_bus;
    logic [1:0] busy_sync_bus_q;
    logic [1:0] bank_sync_bus_q;

    always_ff @(posedge core_clk_i or negedge core_rst_n_i) begin
        if (!core_rst_n_i) begin
            done_tog_core_q <= 1'b0;
        end else if (core_done_pulse_i) begin
            done_tog_core_q <= ~done_tog_core_q;
        end
    end

    always_ff @(posedge bus_clk_i or negedge bus_rst_n_i) begin
        if (!bus_rst_n_i) begin
            done_sync_bus_q <= 3'b000;
            busy_sync_bus_q <= 2'b00;
            bank_sync_bus_q <= 2'b00;
        end else begin
            done_sync_bus_q <= {done_sync_bus_q[1:0], done_tog_core_q};
            busy_sync_bus_q <= {busy_sync_bus_q[0], core_busy_i};
            bank_sync_bus_q <= {bank_sync_bus_q[0], core_active_bank_i};
        end
    end

    assign done_pulse_bus = done_sync_bus_q[2] ^ done_sync_bus_q[1];

    // -------------------------------------------------------------------------
    // CSR Write & Write-Response Sequential Logic (bus_clk domain)
    // -------------------------------------------------------------------------
    always_ff @(posedge bus_clk_i or negedge bus_rst_n_i) begin
        if (!bus_rst_n_i) begin
            aw_cap_q          <= 1'b0;
            awaddr_q          <= '0;
            w_cap_q           <= 1'b0;
            wdata_q           <= '0;
            wstrb_q           <= '0;
            bvalid_q          <= 1'b0;

            ctrl_mode_q       <= 1'b0;
            ctrl_relu_en_q    <= 1'b0;
            ctrl_icg_en_q     <= 1'b1;   // CTRL reset = 0x0000_0008
            status_done_q     <= 1'b0;
            cfg_num_rows_q    <= 8'd8;   // CFG_DIM reset = 0x0000_0008
            cfg_right_shift_q <= 5'd0;
            cfg_zero_point_q  <= 8'd0;
            irq_done_en_q     <= 1'b0;
            start_tog_bus_q   <= 1'b0;
        end else begin
            // Capture AW / W if arriving in separate cycles
            if (wr_commit) begin
                aw_cap_q <= 1'b0;
                w_cap_q  <= 1'b0;
                bvalid_q <= 1'b1;
            end else begin
                if (aw_fire) begin
                    aw_cap_q <= 1'b1;
                    awaddr_q <= s_axil_awaddr_i;
                end
                if (w_fire) begin
                    w_cap_q <= 1'b1;
                    wdata_q <= s_axil_wdata_i;
                    wstrb_q <= s_axil_wstrb_i;
                end
                if (bvalid_q && s_axil_bready_i) begin
                    bvalid_q <= 1'b0;
                end
            end

            // Sticky done status set by core completion pulse
            if (done_pulse_bus) begin
                status_done_q <= 1'b1;
            end

            // Register writes
            if (wr_commit) begin
                case (wr_addr)
                    ADDR_CTRL: begin
                        if (wr_strb[0]) begin
                            if (wr_data[0]) begin
                                start_tog_bus_q <= ~start_tog_bus_q;
                            end
                            ctrl_mode_q    <= wr_data[1];
                            ctrl_relu_en_q <= wr_data[2];
                            ctrl_icg_en_q  <= wr_data[3];
                        end
                    end

                    ADDR_STATUS: begin
                        // W1C on bit [1] (done); new done_pulse_bus has priority
                        if (wr_strb[0] && wr_data[1] && !done_pulse_bus) begin
                            status_done_q <= 1'b0;
                        end
                    end

                    ADDR_CFG_DIM: begin
                        if (wr_strb[0]) begin
                            cfg_num_rows_q <= wr_data[7:0];
                        end
                    end

                    ADDR_CFG_QUANT: begin
                        if (wr_strb[0]) begin
                            cfg_right_shift_q <= wr_data[4:0];
                        end
                        if (wr_strb[1]) begin
                            cfg_zero_point_q <= wr_data[15:8];
                        end
                    end

                    ADDR_IRQ_EN: begin
                        if (wr_strb[0]) begin
                            irq_done_en_q <= wr_data[0];
                        end
                    end

                    default: begin
                        // Ignore writes to read-only / unmapped addresses
                    end
                endcase
            end
        end
    end

    // -------------------------------------------------------------------------
    // AXI4-Lite Read Channel (bus_clk domain)
    // -------------------------------------------------------------------------
    logic              rvalid_q;
    logic [DATA_W-1:0] rdata_q;
    logic [DATA_W-1:0] rdata_mux;

    assign s_axil_arready_o = !rvalid_q;
    assign s_axil_rvalid_o  = rvalid_q;
    assign s_axil_rdata_o   = rdata_q;
    assign s_axil_rresp_o   = AXI_RESP_OKAY;

    always_comb begin
        rdata_mux = '0;
        case (s_axil_araddr_i)
            ADDR_CTRL: begin
                rdata_mux = {28'd0, ctrl_icg_en_q, ctrl_relu_en_q, ctrl_mode_q, 1'b0};
            end
            ADDR_STATUS: begin
                rdata_mux = {27'd0, bank_sync_bus_q[1], fifo_out_empty_i,
                             fifo_in_full_i, status_done_q, busy_sync_bus_q[1]};
            end
            ADDR_CFG_DIM: begin
                rdata_mux = {24'd0, cfg_num_rows_q};
            end
            ADDR_CFG_QUANT: begin
                rdata_mux = {16'd0, cfg_zero_point_q, 3'd0, cfg_right_shift_q};
            end
            ADDR_IRQ_EN: begin
                rdata_mux = {31'd0, irq_done_en_q};
            end
            ADDR_VERSION: begin
                rdata_mux = IP_VERSION;
            end
            default: begin
                rdata_mux = '0;
            end
        endcase
    end

    always_ff @(posedge bus_clk_i or negedge bus_rst_n_i) begin
        if (!bus_rst_n_i) begin
            rvalid_q <= 1'b0;
            rdata_q  <= '0;
        end else begin
            if (s_axil_arvalid_i && s_axil_arready_o) begin
                rvalid_q <= 1'b1;
                rdata_q  <= rdata_mux;
            end else if (rvalid_q && s_axil_rready_i) begin
                rvalid_q <= 1'b0;
            end
        end
    end

    assign irq_done_o = status_done_q && irq_done_en_q;

    // -------------------------------------------------------------------------
    // CDC: bus_clk -> core_clk (start toggle, icg_en, registered ICG wake, and
    // pulse-qualified shadow registers for quasi-static configuration signals)
    // -------------------------------------------------------------------------
    logic [2:0]        start_sync_core_q;
    logic [1:0]        icg_en_sync_core_q;
    logic              start_raw_pulse_core;
    logic              start_pulse_dly_q;
    logic              icg_wake_en_q;

    // Core-domain shadow configuration registers (sampled cleanly on start_raw_pulse_core)
    logic              core_mode_q;
    logic              core_relu_en_q;
    logic [7:0]        core_num_rows_q;
    logic [4:0]        core_right_shift_q;
    logic signed [7:0] core_zero_point_q;

    assign start_raw_pulse_core = start_sync_core_q[2] ^ start_sync_core_q[1];

    always_ff @(posedge core_clk_i or negedge core_rst_n_i) begin
        if (!core_rst_n_i) begin
            start_sync_core_q  <= 3'b000;
            icg_en_sync_core_q <= 2'b11;
            start_pulse_dly_q  <= 1'b0;
            icg_wake_en_q      <= 1'b1;
            core_mode_q        <= 1'b0;
            core_relu_en_q     <= 1'b0;
            core_num_rows_q    <= 8'd8;
            core_right_shift_q <= 5'd0;
            core_zero_point_q  <= 8'sd0;
        end else begin
            start_sync_core_q  <= {start_sync_core_q[1:0], start_tog_bus_q};
            icg_en_sync_core_q <= {icg_en_sync_core_q[0], ctrl_icg_en_q};

            // Sample quasi-static bus_clk CSRs once start toggle has crossed 2-FF sync
            // (1 cycle before start_pulse_dly_q launches the core FSM)
            if (start_raw_pulse_core) begin
                core_mode_q        <= ctrl_mode_q;
                core_relu_en_q     <= ctrl_relu_en_q;
                core_num_rows_q    <= cfg_num_rows_q;
                core_right_shift_q <= cfg_right_shift_q;
                core_zero_point_q  <= $signed(cfg_zero_point_q);
            end

            // Delay start pulse by 1 core_clk cycle so gclk_core and core_cfg_*_q
            // are guaranteed ready before pingpong_sram_ctrl samples start_pulse_o.
            start_pulse_dly_q  <= start_raw_pulse_core;

            // Registered ICG enable (setup-safe, wakes core on start, done clear, or FIFO data)
            icg_wake_en_q      <= (!icg_en_sync_core_q[1]) ||
                                  core_busy_i ||
                                  core_done_pulse_i ||
                                  start_raw_pulse_core ||
                                  start_pulse_dly_q ||
                                  (!fifo_in_empty_core_i);
        end
    end

    assign core_icg_wake_en_o = icg_wake_en_q;
    assign core_start_pulse_o = start_pulse_dly_q;
    assign core_mode_o        = core_mode_q;
    assign core_relu_en_o     = core_relu_en_q;
    assign core_num_rows_o    = core_num_rows_q;
    assign core_right_shift_o = core_right_shift_q;
    assign core_zero_point_o  = core_zero_point_q;

endmodule

`default_nettype wire
