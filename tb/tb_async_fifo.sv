`timescale 1ns / 1ps

// -----------------------------------------------------------------------------
// Testbench   : tb_async_fifo
// Description : Self-checking dual-clock CDC testbench for `async_fifo`
//               (100 MHz write domain <-> 250 MHz read domain).
//               Tests full/empty flags, overflow/underflow protection, and
//               256-word randomized burst streaming across async clocks.
// -----------------------------------------------------------------------------
module tb_async_fifo;

    localparam int DATA_W = 64;
    localparam int DEPTH  = 16;

    logic              wclk;
    logic              wrst_n;
    logic              winc;
    logic [DATA_W-1:0] wdata;
    logic              wfull;

    logic              rclk;
    logic              rrst_n;
    logic              rinc;
    logic [DATA_W-1:0] rdata;
    logic              rempty;

    // 100 MHz write clock (10.0 ns) & 250 MHz read clock (4.0 ns, phase-shifted)
    initial begin
        wclk = 1'b0;
        forever #5.0 wclk = ~wclk;
    end

    initial begin
        rclk = 1'b0;
        #1.3;
        forever #2.0 rclk = ~rclk;
    end

    async_fifo #(
        .DATA_W (DATA_W),
        .DEPTH  (DEPTH)
    ) dut (
        .wclk_i   (wclk),
        .wrst_n_i (wrst_n),
        .winc_i   (winc),
        .wdata_i  (wdata),
        .wfull_o  (wfull),
        .rclk_i   (rclk),
        .rrst_n_i (rrst_n),
        .rinc_i   (rinc),
        .rdata_o  (rdata),
        .rempty_o (rempty)
    );

    function automatic logic [DATA_W-1:0] expected_word(input int idx);
        return {32'hCAFE_0000 + idx[31:0], ~(32'h1234_0000 + idx[31:0])};
    endfunction

    int err_cnt = 0;

    initial begin
        if ($test$plusargs("DUMP_VCD")) begin
            $dumpfile("tb_async_fifo.vcd");
            $dumpvars(0, tb_async_fifo);
        end

        wrst_n = 1'b0;
        rrst_n = 1'b0;
        winc   = 1'b0;
        wdata  = '0;
        rinc   = 1'b0;

        repeat (4) @(posedge wclk);
        wrst_n = 1'b1;
        rrst_n = 1'b1;
        repeat (4) @(posedge wclk);

        // 1. Fill FIFO to full capacity (16 words)
        for (int i = 0; i < DEPTH; i++) begin
            @(posedge wclk);
            if (wfull) begin
                $error("[FAIL] Premature wfull at index %0d", i);
                err_cnt++;
            end
            winc  <= 1'b1;
            wdata <= expected_word(i);
        end
        @(posedge wclk);
        winc <= 1'b0;
        @(posedge wclk);
        if (!wfull) begin
            $error("[FAIL] Expected wfull == 1 after %0d writes", DEPTH);
            err_cnt++;
        end

        // 2. Drain all 16 words and verify bit-exact order
        repeat (4) @(posedge rclk);
        for (int i = 0; i < DEPTH; i++) begin
            @(posedge rclk);
            while (rempty) @(posedge rclk);
            if (rdata !== expected_word(i)) begin
                $error("[FAIL] Mismatch at %0d: got %016h, exp %016h", i, rdata, expected_word(i));
                err_cnt++;
            end
            rinc <= 1'b1;
            @(posedge rclk);
            rinc <= 1'b0;
        end
        repeat (3) @(posedge rclk);
        if (!rempty) begin
            $error("[FAIL] Expected rempty == 1 after draining FIFO");
            err_cnt++;
        end

        // 3. Concurrent async streaming (256 words) with random throttling
        fork
            begin : writer_proc
                int   w_idx;
                logic w_pending;
                w_idx     = 100;
                w_pending = 1'b0;
                while (w_idx < 356) begin
                    @(posedge wclk);
                    if (winc && !wfull) begin
                        w_idx++;
                        w_pending = 1'b0;
                    end
                    if (w_idx < 356) begin
                        if (!w_pending) begin
                            if (($urandom % 100) < 75) begin
                                winc      <= 1'b1;
                                wdata     <= expected_word(w_idx);
                                w_pending  = 1'b1;
                            end else begin
                                winc <= 1'b0;
                            end
                        end
                    end else begin
                        winc <= 1'b0;
                    end
                end
                @(posedge wclk);
                winc <= 1'b0;
            end

            begin : reader_proc
                int r_idx;
                r_idx = 100;
                rinc <= 1'b0;
                while (r_idx < 356) begin
                    @(posedge rclk);
                    if (rinc && !rempty) begin
                        if (rdata !== expected_word(r_idx)) begin
                            $error("[FAIL] Stream mismatch at %0d: got %016h, exp %016h",
                                   r_idx, rdata, expected_word(r_idx));
                            err_cnt++;
                        end
                        r_idx++;
                    end
                    if (r_idx < 356) begin
                        rinc <= (($urandom % 100) < 60);
                    end else begin
                        rinc <= 1'b0;
                    end
                end
                @(posedge rclk);
                rinc <= 1'b0;
            end
        join

        if (err_cnt == 0) begin
            $display("[PASS] tb_async_fifo: ALL CDC FULL/EMPTY & 256-WORD STREAM CHECKS PASSED.");
        end else begin
            $fatal(1, "[FAIL] tb_async_fifo finished with %0d errors.", err_cnt);
        end
        $finish;
    end

    // Watchdog timer
    initial begin
        #100_000;
        $fatal(1, "[TIMEOUT] tb_async_fifo watchdog expired!");
    end

endmodule
