`default_nettype none

// -----------------------------------------------------------------------------
// Module      : systolic_array
// Description : 8x8 INT8 Weight-Stationary Systolic Array with:
//               - Input activation triangular skew buffer (row r delayed r cyc)
//               - 8x8 pe_int8 compute grid
//               - Output partial-sum deskew buffer (col c delayed N-1-c cyc)
//               - Registered post-processing (optional ReLU, arithmetic right
//                 shift, signed INT8 zero-point offset, and INT8 saturation)
//               Total compute latency from act_valid_i to out_valid_o is
//               2 * ARRAY_N cycles (16 cycles for ARRAY_N = 8) when en_i = 1.
// -----------------------------------------------------------------------------
module systolic_array #(
    parameter int ARRAY_N = 8,
    parameter int DATA_W  = 8,
    parameter int PSUM_W  = 32
) (
    input  logic                        clk_i,
    input  logic                        rst_n_i,
    input  logic                        en_i,
    input  logic                        weight_load_en_i,
    input  logic [ARRAY_N*DATA_W-1:0]   weight_row_i,
    input  logic                        act_valid_i,
    input  logic [ARRAY_N*DATA_W-1:0]   act_col_i,
    input  logic                        relu_en_i,
    input  logic [4:0]                  right_shift_i,
    input  logic signed [DATA_W-1:0]    zero_point_i,
    output logic                        out_valid_o,
    output logic [ARRAY_N*DATA_W-1:0]   out_row_o
);

    localparam int PIPE_DEPTH = 2 * ARRAY_N - 1;

    // synthesis translate_off
    initial begin
        if (ARRAY_N < 2) begin
            $fatal(1, "systolic_array: ARRAY_N (%0d) must be >= 2", ARRAY_N);
        end
    end
    // synthesis translate_on

    // -------------------------------------------------------------------------
    // Interconnect meshes
    // -------------------------------------------------------------------------
    logic signed [DATA_W-1:0] act_skewed [0:ARRAY_N-1];
    logic signed [DATA_W-1:0] act_mesh   [0:ARRAY_N-1][0:ARRAY_N];
    logic signed [DATA_W-1:0] w_mesh     [0:ARRAY_N][0:ARRAY_N-1];
    logic signed [PSUM_W-1:0] psum_mesh  [0:ARRAY_N][0:ARRAY_N-1];
    logic signed [PSUM_W-1:0] psum_deskewed [0:ARRAY_N-1];

    // -------------------------------------------------------------------------
    // Input Skew Buffer: row r delayed by r cycles
    // -------------------------------------------------------------------------
    genvar r, c;
    generate
        for (r = 0; r < ARRAY_N; r = r + 1) begin : gen_in_skew
            logic signed [DATA_W-1:0] act_in_lane;
            assign act_in_lane = $signed(act_col_i[r*DATA_W +: DATA_W]);

            if (r == 0) begin : gen_skew_zero
                assign act_skewed[0] = act_in_lane;
            end else begin : gen_skew_regs
                logic signed [DATA_W-1:0] skew_sr_q [0:r-1];

                always_ff @(posedge clk_i or negedge rst_n_i) begin
                    if (!rst_n_i) begin
                        for (int k = 0; k < r; k = k + 1) begin
                            skew_sr_q[k] <= '0;
                        end
                    end else if (en_i) begin
                        skew_sr_q[0] <= act_in_lane;
                        for (int k = 1; k < r; k = k + 1) begin
                            skew_sr_q[k] <= skew_sr_q[k-1];
                        end
                    end
                end

                assign act_skewed[r] = skew_sr_q[r-1];
            end

            assign act_mesh[r][0] = act_skewed[r];
        end
    endgenerate

    // Top boundary inputs (weights & zero initial partial sums)
    generate
        for (c = 0; c < ARRAY_N; c = c + 1) begin : gen_top_bound
            assign w_mesh[0][c]    = $signed(weight_row_i[c*DATA_W +: DATA_W]);
            assign psum_mesh[0][c] = '0;
        end
    endgenerate

    // -------------------------------------------------------------------------
    // 8x8 PE Grid
    // -------------------------------------------------------------------------
    generate
        for (r = 0; r < ARRAY_N; r = r + 1) begin : gen_pe_row
            for (c = 0; c < ARRAY_N; c = c + 1) begin : gen_pe_col
                pe_int8 #(
                    .DATA_W (DATA_W),
                    .PSUM_W (PSUM_W)
                ) u_pe (
                    .clk_i           (clk_i),
                    .rst_n_i         (rst_n_i),
                    .en_i            (en_i),
                    .weight_load_en_i(weight_load_en_i),
                    .weight_in_i     (w_mesh[r][c]),
                    .weight_out_o    (w_mesh[r+1][c]),
                    .act_in_i        (act_mesh[r][c]),
                    .act_out_o       (act_mesh[r][c+1]),
                    .psum_in_i       (psum_mesh[r][c]),
                    .psum_out_o      (psum_mesh[r+1][c])
                );
            end
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Output Deskew Buffer: col c delayed by (ARRAY_N - 1 - c) cycles
    // -------------------------------------------------------------------------
    generate
        for (c = 0; c < ARRAY_N; c = c + 1) begin : gen_out_deskew
            localparam int D_STAGES = ARRAY_N - 1 - c;

            if (D_STAGES == 0) begin : gen_deskew_zero
                assign psum_deskewed[c] = psum_mesh[ARRAY_N][c];
            end else begin : gen_deskew_regs
                logic signed [PSUM_W-1:0] deskew_sr_q [0:D_STAGES-1];

                always_ff @(posedge clk_i or negedge rst_n_i) begin
                    if (!rst_n_i) begin
                        for (int k = 0; k < D_STAGES; k = k + 1) begin
                            deskew_sr_q[k] <= '0;
                        end
                    end else if (en_i) begin
                        deskew_sr_q[0] <= psum_mesh[ARRAY_N][c];
                        for (int k = 1; k < D_STAGES; k = k + 1) begin
                            deskew_sr_q[k] <= deskew_sr_q[k-1];
                        end
                    end
                end

                assign psum_deskewed[c] = deskew_sr_q[D_STAGES-1];
            end
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Valid Alignment Pipeline (2*ARRAY_N - 1 stages)
    // -------------------------------------------------------------------------
    logic [PIPE_DEPTH-1:0] valid_pipe_q;

    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            valid_pipe_q <= '0;
        end else if (en_i) begin
            valid_pipe_q <= {valid_pipe_q[PIPE_DEPTH-2:0], act_valid_i};
        end
    end

    // -------------------------------------------------------------------------
    // Registered Post-Processing: ReLU -> Arith Right Shift -> Zero Point -> Clamp
    // -------------------------------------------------------------------------
    logic [ARRAY_N*DATA_W-1:0] post_row_d;
    logic [ARRAY_N*DATA_W-1:0] post_row_q;
    logic                      out_valid_q;

    always_comb begin
        post_row_d = '0;
        for (int i = 0; i < ARRAY_N; i = i + 1) begin
            logic signed [PSUM_W-1:0] val_relu;
            logic signed [PSUM_W-1:0] val_shifted;
            logic signed [PSUM_W-1:0] val_offset;
            logic signed [DATA_W-1:0] val_clamped;

            val_relu    = (relu_en_i && psum_deskewed[i][PSUM_W-1]) ? '0 : psum_deskewed[i];
            val_shifted = val_relu >>> right_shift_i;
            val_offset  = val_shifted + {{(PSUM_W-DATA_W){zero_point_i[DATA_W-1]}}, zero_point_i};

            if (val_offset > 32'sd127) begin
                val_clamped = 8'sd127;
            end else if (val_offset < -32'sd128) begin
                val_clamped = -8'sd128;
            end else begin
                val_clamped = val_offset[DATA_W-1:0];
            end

            post_row_d[i*DATA_W +: DATA_W] = val_clamped;
        end
    end

    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            post_row_q  <= '0;
            out_valid_q <= 1'b0;
        end else if (en_i) begin
            post_row_q  <= post_row_d;
            out_valid_q <= valid_pipe_q[PIPE_DEPTH-1];
        end
    end

    assign out_row_o   = post_row_q;
    assign out_valid_o = out_valid_q;

endmodule

`default_nettype wire
