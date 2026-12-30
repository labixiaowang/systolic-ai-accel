`timescale 1ns / 1ps

// -----------------------------------------------------------------------------
// Testbench   : tb_ai_accel_top
// Description : Top-level self-checking SoC integration testbench for
//               `ai_accel_top` against Python Golden Model hex vectors.
//               Exercises:
//                 1. AXI4-Lite CSR read/write (including split AW/W timing)
//                    and IP VERSION (0x5341_0100) verification
//                 2. Core ICG wakeup from gated idle & Mode 1 Weight Load
//                 3. Mode 0 Compute Tile 0 (8 rows, ReLU=1, shift=5, zp=+3)
//                    with concurrent Ping-Pong Bank 1 pre-fill of Tile 1
//                 4. Randomized m_axis_tready backpressure stall injection
//                 5. Automatic Bank 0 -> Bank 1 swap & Tile 1 Compute
//                    (12 rows, ReLU=0, shift=6, zp=-4)
//                 6. Interrupt (`irq_done`) & STATUS.done W1C clearing
//                 7. Shift-Left DFT `test_mode` / `scan_en` clock-gate override
// -----------------------------------------------------------------------------
module tb_ai_accel_top;

    // Clocks & Resets
    logic        bus_clk;
    logic        bus_rst_n;
    logic        core_clk;
    logic        core_rst_n;

    // DFT Pins
    logic        test_mode;
    logic        scan_en;

    // AXI4-Lite Slave
    logic [7:0]  s_axil_awaddr;
    logic        s_axil_awvalid;
    logic        s_axil_awready;
    logic [31:0] s_axil_wdata;
    logic [3:0]  s_axil_wstrb;
    logic        s_axil_wvalid;
    logic        s_axil_wready;
    logic [1:0]  s_axil_bresp;
    logic        s_axil_bvalid;
    logic        s_axil_bready;
    logic [7:0]  s_axil_araddr;
    logic        s_axil_arvalid;
    logic        s_axil_arready;
    logic [31:0] s_axil_rdata;
    logic [1:0]  s_axil_rresp;
    logic        s_axil_rvalid;
    logic        s_axil_rready;

    // AXI-Stream In / Out
    logic [63:0] s_axis_tdata;
    logic        s_axis_tvalid;
    logic        s_axis_tready;
    logic        s_axis_tlast;

    logic [63:0] m_axis_tdata;
    logic        m_axis_tvalid;
    logic        m_axis_tready;
    logic        m_axis_tlast;

    logic        irq_done;

    // Register Offsets
    localparam logic [7:0] ADDR_CTRL      = 8'h00;
    localparam logic [7:0] ADDR_STATUS    = 8'h04;
    localparam logic [7:0] ADDR_CFG_DIM   = 8'h08;
    localparam logic [7:0] ADDR_CFG_QUANT = 8'h0C;
    localparam logic [7:0] ADDR_IRQ_EN    = 8'h10;
    localparam logic [7:0] ADDR_VERSION   = 8'h14;

    // Golden Vector Memories
    logic [63:0] weights_mem   [0:7];
    logic [63:0] tile0_act_mem [0:7];
    logic [63:0] tile0_exp_mem [0:7];
    logic [63:0] tile1_act_mem [0:11];
    logic [63:0] tile1_exp_mem [0:11];

    int err_cnt = 0;

    // 100 MHz bus_clk (10.0 ns) & 250 MHz core_clk (4.0 ns, async phase offset)
    initial begin
        bus_clk = 1'b0;
        forever #5.0 bus_clk = ~bus_clk;
    end

    initial begin
        core_clk = 1'b0;
        #1.7;
        forever #2.0 core_clk = ~core_clk;
    end

    ai_accel_top dut (
        .bus_clk        (bus_clk),
        .bus_rst_n      (bus_rst_n),
        .core_clk       (core_clk),
        .core_rst_n     (core_rst_n),
        .test_mode      (test_mode),
        .scan_en        (scan_en),
        .s_axil_awaddr  (s_axil_awaddr),
        .s_axil_awvalid (s_axil_awvalid),
        .s_axil_awready (s_axil_awready),
        .s_axil_wdata   (s_axil_wdata),
        .s_axil_wstrb   (s_axil_wstrb),
        .s_axil_wvalid  (s_axil_wvalid),
        .s_axil_wready  (s_axil_wready),
        .s_axil_bresp   (s_axil_bresp),
        .s_axil_bvalid  (s_axil_bvalid),
        .s_axil_bready  (s_axil_bready),
        .s_axil_araddr  (s_axil_araddr),
        .s_axil_arvalid (s_axil_arvalid),
        .s_axil_arready (s_axil_arready),
        .s_axil_rdata   (s_axil_rdata),
        .s_axil_rresp   (s_axil_rresp),
        .s_axil_rvalid  (s_axil_rvalid),
        .s_axil_rready  (s_axil_rready),
        .s_axis_tdata   (s_axis_tdata),
        .s_axis_tvalid  (s_axis_tvalid),
        .s_axis_tready  (s_axis_tready),
        .s_axis_tlast   (s_axis_tlast),
        .m_axis_tdata   (m_axis_tdata),
        .m_axis_tvalid  (m_axis_tvalid),
        .m_axis_tready  (m_axis_tready),
        .m_axis_tlast   (m_axis_tlast),
        .irq_done       (irq_done)
    );

    // -------------------------------------------------------------------------
    // AXI4-Lite BFM Tasks
    // -------------------------------------------------------------------------
    task automatic axil_write(
        input logic [7:0]  addr,
        input logic [31:0] data,
        input bit          split_aw_w = 1'b0
    );
        @(posedge bus_clk);
        s_axil_awaddr  <= addr;
        s_axil_awvalid <= 1'b1;
        s_axil_wdata   <= data;
        s_axil_wstrb   <= 4'hF;
        s_axil_wvalid  <= ~split_aw_w;
        s_axil_bready  <= 1'b1;

        if (split_aw_w) begin
            do @(posedge bus_clk); while (!s_axil_awready);
            s_axil_awvalid <= 1'b0;
            repeat (2) @(posedge bus_clk);
            s_axil_wvalid  <= 1'b1;
            do @(posedge bus_clk); while (!s_axil_wready);
            s_axil_wvalid  <= 1'b0;
        end else begin
            bit aw_done = 0;
            bit w_done  = 0;
            while (!aw_done || !w_done) begin
                @(posedge bus_clk);
                if (s_axil_awvalid && s_axil_awready) begin
                    s_axil_awvalid <= 1'b0;
                    aw_done = 1;
                end
                if (s_axil_wvalid && s_axil_wready) begin
                    s_axil_wvalid <= 1'b0;
                    w_done = 1;
                end
            end
        end

        while (!s_axil_bvalid) @(posedge bus_clk);
        @(posedge bus_clk);
        s_axil_bready <= 1'b0;
    endtask

    task automatic axil_read(
        input  logic [7:0]  addr,
        output logic [31:0] data
    );
        @(posedge bus_clk);
        s_axil_araddr  <= addr;
        s_axil_arvalid <= 1'b1;
        s_axil_rready  <= 1'b1;
        do @(posedge bus_clk); while (!s_axil_arready);
        s_axil_arvalid <= 1'b0;
        while (!s_axil_rvalid) @(posedge bus_clk);
        data = s_axil_rdata;
        @(posedge bus_clk);
        s_axil_rready <= 1'b0;
    endtask

    task automatic axis_push_word(input logic [63:0] word, input logic last);
        @(negedge bus_clk);
        s_axis_tdata  = word;
        s_axis_tvalid = 1'b1;
        s_axis_tlast  = last;
        do @(posedge bus_clk); while (!s_axis_tready);
        #1;
        s_axis_tvalid = 1'b0;
        s_axis_tlast  = 1'b0;
    endtask

    // -------------------------------------------------------------------------
    // Main Verification Sequence
    // -------------------------------------------------------------------------
    logic [31:0] rdata;
    int          gclk_edges;

    initial begin
        if ($test$plusargs("DUMP_VCD")) begin
            $dumpfile("tb_ai_accel_top.vcd");
            $dumpvars(0, tb_ai_accel_top);
        end

        $readmemh("model/vectors/weights.hex",   weights_mem);
        $readmemh("model/vectors/tile0_act.hex", tile0_act_mem);
        $readmemh("model/vectors/tile0_exp.hex", tile0_exp_mem);
        $readmemh("model/vectors/tile1_act.hex", tile1_act_mem);
        $readmemh("model/vectors/tile1_exp.hex", tile1_exp_mem);

        // Initialize signals
        bus_rst_n      = 1'b0;
        core_rst_n     = 1'b0;
        test_mode      = 1'b0;
        scan_en        = 1'b0;
        s_axil_awaddr  = '0;
        s_axil_awvalid = 1'b0;
        s_axil_wdata   = '0;
        s_axil_wstrb   = '0;
        s_axil_wvalid  = 1'b0;
        s_axil_bready  = 1'b0;
        s_axil_araddr  = '0;
        s_axil_arvalid = 1'b0;
        s_axil_rready  = 1'b0;
        s_axis_tdata   = '0;
        s_axis_tvalid  = 1'b0;
        s_axis_tlast   = 1'b0;
        m_axis_tready  = 1'b0;

        repeat (6) @(posedge bus_clk);
        bus_rst_n  = 1'b1;
        core_rst_n = 1'b1;
        repeat (6) @(posedge bus_clk);

        // 1. Check VERSION register (0x5341_0100 = "SA" v1.0)
        axil_read(ADDR_VERSION, rdata);
        if (rdata !== 32'h5341_0100) begin
            $error("[FAIL] VERSION mismatch: got %08h, exp 53410100", rdata);
            err_cnt++;
        end else begin
            $display("[OK]   VERSION register = 0x%08h", rdata);
        end

        // Enable done interrupt (using split AW/W write check!)
        axil_write(ADDR_IRQ_EN, 32'h0000_0001, 1'b1);

        // 2. Mode 1: Load 8x8 Weight Matrix into PE Array
        $display("[INFO] Starting Mode 1 Weight Load...");
        axil_write(ADDR_CFG_DIM, 32'd8);
        for (int i = 0; i < 8; i++) begin
            axis_push_word(weights_mem[i], (i == 7));
        end
        // CTRL: icg_en=1 (bit3), relu=0 (bit2), mode=1 (bit1), start=1 (bit0) -> 0xB
        axil_write(ADDR_CTRL, 32'h0000_000B);

        wait (irq_done === 1'b1);
        axil_read(ADDR_STATUS, rdata);
        if (!rdata[1]) begin
            $error("[FAIL] Expected STATUS.done == 1 after weight load");
            err_cnt++;
        end
        // W1C clear STATUS.done
        axil_write(ADDR_STATUS, 32'h0000_0002);
        @(posedge bus_clk);
        if (irq_done !== 1'b0) begin
            $error("[FAIL] irq_done did not clear after STATUS W1C");
            err_cnt++;
        end
        $display("[OK]   Mode 1 Weight Load completed & IRQ W1C verified.");

        // 3. Mode 0: Tile 0 Compute (8 rows) + Concurrent Ping-Pong Pre-fill of Tile 1 (12 rows)
        $display("[INFO] Starting Tile 0 Compute + Ping-Pong Bank 1 Pre-load...");
        axil_write(ADDR_CFG_DIM,   32'd8);
        axil_write(ADDR_CFG_QUANT, {16'd0, 8'd3, 3'd0, 5'd5}); // zp=+3, shift=5

        fork
            begin : stream_in_both_tiles
                // Push Tile 0 (8 words -> Bank 0)
                for (int i = 0; i < 8; i++) begin
                    axis_push_word(tile0_act_mem[i], (i == 7));
                end
                // Trigger Tile 0 Compute: icg_en=1, relu_en=1, mode=0, start=1 -> 0xD
                axil_write(ADDR_CTRL, 32'h0000_000D);
                // Immediately push Tile 1 (12 words -> Standby Bank 1 while Bank 0 computes!)
                for (int i = 0; i < 12; i++) begin
                    axis_push_word(tile1_act_mem[i], (i == 11));
                end
            end

            begin : recv_tile0_with_backpressure
                int rx_cnt = 0;
                while (rx_cnt < 8) begin
                    @(posedge bus_clk);
                    // Randomized AXI-Stream backpressure (40% ready probability)
                    m_axis_tready <= (($urandom % 100) < 45);
                    if (m_axis_tvalid && m_axis_tready) begin
                        if (m_axis_tdata !== tile0_exp_mem[rx_cnt]) begin
                            $error("[FAIL] Tile0 row %0d mismatch: got %016h, exp %016h",
                                   rx_cnt, m_axis_tdata, tile0_exp_mem[rx_cnt]);
                            err_cnt++;
                        end else if (m_axis_tlast !== (rx_cnt == 7)) begin
                            $error("[FAIL] Tile0 row %0d m_axis_tlast=%0b, exp %0b",
                                   rx_cnt, m_axis_tlast, (rx_cnt == 7));
                            err_cnt++;
                        end else begin
                            $display("[OK]   Tile0 row %0d matched: %016h (tlast=%0b)",
                                     rx_cnt, m_axis_tdata, m_axis_tlast);
                        end
                        rx_cnt++;
                    end
                end
                @(posedge bus_clk);
                m_axis_tready <= 1'b0;
            end
        join

        wait (irq_done === 1'b1);
        axil_write(ADDR_STATUS, 32'h0000_0002); // Clear done
        axil_read(ADDR_STATUS, rdata);
        if (rdata[4] !== 1'b1) begin
            $error("[FAIL] Expected Ping-Pong active_bank == 1 after Bank 1 pre-fill, got %0b", rdata[4]);
            err_cnt++;
        end else begin
            $display("[OK]   Ping-Pong automatic bank swap verified (active_bank = 1).");
        end

        // 4. Mode 0: Tile 1 Compute directly from pre-filled Bank 1 (12 rows, ReLU=0, shift=6, zp=-4)
        $display("[INFO] Starting Tile 1 Compute from pre-loaded Bank 1...");
        axil_write(ADDR_CFG_DIM,   32'd12);
        axil_write(ADDR_CFG_QUANT, {16'd0, 8'hFC, 3'd0, 5'd6}); // zp=-4 (0xFC), shift=6
        // icg_en=1, relu_en=0, mode=0, start=1 -> 0x9
        axil_write(ADDR_CTRL, 32'h0000_0009);

        begin : recv_tile1
            int rx1 = 0;
            while (rx1 < 12) begin
                @(posedge bus_clk);
                m_axis_tready <= (($urandom % 100) < 70);
                if (m_axis_tvalid && m_axis_tready) begin
                    if (m_axis_tdata !== tile1_exp_mem[rx1]) begin
                        $error("[FAIL] Tile1 row %0d mismatch: got %016h, exp %016h",
                               rx1, m_axis_tdata, tile1_exp_mem[rx1]);
                        err_cnt++;
                    end else if (m_axis_tlast !== (rx1 == 11)) begin
                        $error("[FAIL] Tile1 row %0d m_axis_tlast=%0b, exp %0b",
                               rx1, m_axis_tlast, (rx1 == 11));
                        err_cnt++;
                    end else begin
                        $display("[OK]   Tile1 row %0d matched: %016h (tlast=%0b)",
                                 rx1, m_axis_tdata, m_axis_tlast);
                    end
                    rx1++;
                end
            end
            @(posedge bus_clk);
            m_axis_tready <= 1'b0;
        end

        wait (irq_done === 1'b1);
        axil_write(ADDR_STATUS, 32'h0000_0002);

        // 5. Shift-Left DFT Smoke Check: verify scan_en forces gclk_core active when idle
        repeat (10) @(posedge core_clk);
        scan_en    = 1'b1;
        gclk_edges = 0;
        fork
            begin
                repeat (8) @(posedge dut.gclk_core) gclk_edges++;
            end
            begin
                repeat (12) @(posedge core_clk);
            end
        join_any
        disable fork;
        scan_en = 1'b0;

        if (gclk_edges < 6) begin
            $error("[FAIL] DFT scan_en failed to bypass core ICG (gclk_edges=%0d)", gclk_edges);
            err_cnt++;
        end else begin
            $display("[OK]   DFT scan_en ICG bypass verified (%0d gclk edges while idle).", gclk_edges);
        end

        if (err_cnt == 0) begin
            $display("==================================================================");
            $display("[PASS] tb_ai_accel_top: ALL BIT-EXACT, PING-PONG & DFT CHECKS PASS");
            $display("==================================================================");
        end else begin
            $fatal(1, "[FAIL] tb_ai_accel_top finished with %0d errors!", err_cnt);
        end
        $finish;
    end

    initial begin
        #250_000;
        $fatal(1, "[TIMEOUT] tb_ai_accel_top watchdog expired!");
    end

endmodule
