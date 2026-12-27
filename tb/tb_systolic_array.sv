`timescale 1ns / 1ps

// -----------------------------------------------------------------------------
// Testbench   : tb_systolic_array
// Description : Unit self-checking testbench for `systolic_array` (8x8 INT8 WS).
//               Verifies vertical weight shift, triangular skew/deskew,
//               ReLU/shift/zero-point/clamp post-processing, and mid-wavefront
//               pipeline stall (`en_i = 0`) against `model/vectors/*.hex`.
// -----------------------------------------------------------------------------
module tb_systolic_array;

    localparam int ARRAY_N = 8;
    localparam int DATA_W  = 8;
    localparam int PSUM_W  = 32;

    logic                      clk;
    logic                      rst_n;
    logic                      en;
    logic                      weight_load_en;
    logic [ARRAY_N*DATA_W-1:0] weight_row;
    logic                      act_valid;
    logic [ARRAY_N*DATA_W-1:0] act_col;
    logic                      relu_en;
    logic [4:0]                right_shift;
    logic signed [DATA_W-1:0]  zero_point;
    logic                      out_valid;
    logic [ARRAY_N*DATA_W-1:0] out_row;

    logic [63:0] weights_mem   [0:7];
    logic [63:0] tile0_act_mem [0:7];
    logic [63:0] tile0_exp_mem [0:7];

    initial begin
        clk = 1'b0;
        forever #2.0 clk = ~clk; // 250 MHz (4.0 ns)
    end

    systolic_array #(
        .ARRAY_N (ARRAY_N),
        .DATA_W  (DATA_W),
        .PSUM_W  (PSUM_W)
    ) dut (
        .clk_i           (clk),
        .rst_n_i         (rst_n),
        .en_i            (en),
        .weight_load_en_i(weight_load_en),
        .weight_row_i    (weight_row),
        .act_valid_i     (act_valid),
        .act_col_i       (act_col),
        .relu_en_i       (relu_en),
        .right_shift_i   (right_shift),
        .zero_point_i    (zero_point),
        .out_valid_o     (out_valid),
        .out_row_o       (out_row)
    );

    int out_idx = 0;
    int err_cnt = 0;

    // Output scoreboard monitor (only samples when en == 1)
    always @(posedge clk) begin
        if (rst_n && en && out_valid) begin
            if (out_row !== tile0_exp_mem[out_idx]) begin
                $error("[FAIL] Row %0d mismatch: got %016h, exp %016h",
                       out_idx, out_row, tile0_exp_mem[out_idx]);
                err_cnt++;
            end else begin
                $display("[OK]   Row %0d matched bit-exact: %016h", out_idx, out_row);
            end
            out_idx++;
        end
    end

    initial begin
        if ($test$plusargs("DUMP_VCD")) begin
            $dumpfile("tb_systolic_array.vcd");
            $dumpvars(0, tb_systolic_array);
        end

        $readmemh("model/vectors/weights.hex",   weights_mem);
        $readmemh("model/vectors/tile0_act.hex", tile0_act_mem);
        $readmemh("model/vectors/tile0_exp.hex", tile0_exp_mem);

        rst_n          = 1'b0;
        en             = 1'b0;
        weight_load_en = 1'b0;
        weight_row     = '0;
        act_valid      = 1'b0;
        act_col        = '0;
        relu_en        = 1'b1;
        right_shift    = 5'd5;
        zero_point     = 8'sd3;

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        @(posedge clk);

        // 1. Shift weights vertically top -> bottom (row 7 first down to row 0)
        for (int r = ARRAY_N - 1; r >= 0; r--) begin
            weight_load_en <= 1'b1;
            weight_row     <= weights_mem[r];
            @(posedge clk);
        end
        weight_load_en <= 1'b0;
        weight_row     <= '0;
        @(posedge clk);

        // 2. Stream 8 activation rows while injecting a 3-cycle stall mid-stream
        en <= 1'b1;
        for (int i = 0; i < 8; i++) begin
            if (i == 4) begin
                // Inject 3-cycle pipeline backpressure freeze!
                en        <= 1'b0;
                act_valid <= 1'b0;
                repeat (3) @(posedge clk);
                en        <= 1'b1;
            end
            act_valid <= 1'b1;
            act_col   <= tile0_act_mem[i];
            @(posedge clk);
        end
        act_valid <= 1'b0;
        act_col   <= '0;

        // Inject another stall during deskew drain
        repeat (5) @(posedge clk);
        en <= 1'b0;
        repeat (4) @(posedge clk);
        en <= 1'b1;

        // Wait for all 8 output rows to drain
        wait (out_idx == 8);
        repeat (3) @(posedge clk);

        if (err_cnt == 0) begin
            $display("[PASS] tb_systolic_array: ALL 8x8 BIT-EXACT & STALL CHECKS PASSED.");
        end else begin
            $fatal(1, "[FAIL] tb_systolic_array failed with %0d mismatches.", err_cnt);
        end
        $finish;
    end

    initial begin
        #50_000;
        $fatal(1, "[TIMEOUT] tb_systolic_array watchdog expired (out_idx=%0d)!", out_idx);
    end

endmodule
