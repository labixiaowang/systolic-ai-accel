`default_nettype none

// -----------------------------------------------------------------------------
// Module      : pingpong_sram_ctrl
// Description : Double-buffered (Bank 0 / Bank 1) SRAM controller & main core
//               FSM for the 8x8 INT8 Weight-Stationary Systolic Array.
//               - Supports Mode 1 (Weight Load, 8 words, read bottom-row first
//                 so software streams rows 0..7 in natural order) and Mode 0
//                 (Compute, num_rows_i activation vectors).
//               - Concurrently fills the standby bank from FIFO_IN while the
//                 active bank feeds the systolic array (Ping-Pong overlap).
//               - Implements lossless backpressure: when FIFO_OUT is full,
//                 array_en_o deasserts to freeze the array and read pipeline.
// -----------------------------------------------------------------------------
module pingpong_sram_ctrl #(
    parameter int ARRAY_N = 8,
    parameter int DATA_W  = 64,
    parameter int DEPTH   = 64,
    localparam int ADDR_W = $clog2(DEPTH)
) (
    input  logic              clk_i,
    input  logic              rst_n_i,
    input  logic              test_mode_i,
    input  logic              gclk_active_i,   // Prevents ungated FIFO pop while gclk is off

    // Control & status (core_clk domain)
    input  logic              start_pulse_i,
    input  logic              mode_i,          // 0 = Compute, 1 = Weight Load
    input  logic [7:0]        num_rows_i,      // 1..64
    output logic              busy_o,
    output logic              done_pulse_o,
    output logic              active_bank_o,

    // Input Async FIFO interface (core_clk read side)
    input  logic              fifo_in_empty_i,
    input  logic [DATA_W-1:0] fifo_in_data_i,
    output logic              fifo_in_rinc_o,

    // Systolic Array interface
    output logic              array_en_o,
    output logic              array_weight_load_en_o,
    output logic              array_act_valid_o,
    output logic [DATA_W-1:0] array_data_o,
    input  logic              array_out_valid_i,
    input  logic [DATA_W-1:0] array_out_data_i,

    // Output Async FIFO interface (core_clk write side)
    input  logic              fifo_out_full_i,
    output logic              fifo_out_winc_o,
    output logic              fifo_out_last_o,
    output logic [DATA_W-1:0] fifo_out_data_o
);

    // -------------------------------------------------------------------------
    // FSM Definition
    // Case policy: plain `case` with explicit `default` recovery to ST_IDLE.
    // -------------------------------------------------------------------------
    typedef enum logic [2:0] {
        ST_IDLE        = 3'd0,
        ST_FILL_ACTIVE = 3'd1,
        ST_LOAD_WEIGHT = 3'd2,
        ST_COMPUTE     = 3'd3,
        ST_DRAIN       = 3'd4
    } state_e;

    state_e state_q, state_d;

    // Clamped tile row count (1..DEPTH)
    logic [ADDR_W:0] target_words;
    always_comb begin
        if (mode_i) begin
            target_words = (ADDR_W+1)'(ARRAY_N);
        end else if (num_rows_i == 8'd0) begin
            target_words = (ADDR_W+1)'(1);
        end else if (num_rows_i > 8'(DEPTH)) begin
            target_words = (ADDR_W+1)'(DEPTH);
        end else begin
            target_words = (ADDR_W+1)'(num_rows_i[ADDR_W:0]);
        end
    end

    // Latched job configuration
    logic            mode_q;
    logic [ADDR_W:0] tile_words_q;

    // Bank management
    logic            active_bank_q, active_bank_d;
    logic [ADDR_W:0] bank_wr_cnt_q [0:1];
    logic [ADDR_W:0] bank_wr_cnt_d [0:1];

    // Read & output drain counters
    logic [ADDR_W:0] rd_cnt_q, rd_cnt_d;
    logic [ADDR_W:0] out_cnt_q, out_cnt_d;

    // 1-cycle synchronous SRAM read alignment registers
    logic            sram_rd_valid_q;
    logic            sram_rd_is_weight_q;
    logic            sram_rd_bank_q;

    // Per-bank SRAM port signals
    logic              bank_cs   [0:1];
    logic              bank_we   [0:1];
    logic [ADDR_W-1:0] bank_addr [0:1];
    logic [DATA_W-1:0] bank_rdata[0:1];

    // Backpressure-aware pipeline advance
    logic pipe_advance;
    assign pipe_advance = !fifo_out_full_i;

    // -------------------------------------------------------------------------
    // Instantiate Ping-Pong SRAM Banks (Bank 0 & Bank 1)
    // -------------------------------------------------------------------------
    genvar b;
    generate
        for (b = 0; b < 2; b = b + 1) begin : gen_sram_bank
            sram_sp_wrapper #(
                .DATA_W (DATA_W),
                .DEPTH  (DEPTH)
            ) u_sram_bank (
                .clk_i      (clk_i),
                .rst_n_i    (rst_n_i),
                .test_mode_i(test_mode_i),
                .cs_i       (bank_cs[b]),
                .we_i       (bank_we[b]),
                .addr_i     (bank_addr[b]),
                .wdata_i    (fifo_in_data_i),
                .rdata_o    (bank_rdata[b])
            );
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Next-State, Bank Arbitration & Datapath Control
    // -------------------------------------------------------------------------
    logic            done_pulse_d;
    logic            sram_rd_req;
    logic            sram_rd_is_weight_d;
    logic [ADDR_W-1:0] sram_rd_addr;
    logic            standby_bank;
    logic            can_fill_standby;

    assign standby_bank     = ~active_bank_q;
    assign can_fill_standby = gclk_active_i && (!fifo_in_empty_i) && (bank_wr_cnt_q[standby_bank] < (ADDR_W+1)'(DEPTH));

    always_comb begin
        // Default assignments (no latches)
        state_d             = state_q;
        active_bank_d       = active_bank_q;
        bank_wr_cnt_d[0]    = bank_wr_cnt_q[0];
        bank_wr_cnt_d[1]    = bank_wr_cnt_q[1];
        rd_cnt_d            = rd_cnt_q;
        out_cnt_d           = out_cnt_q;
        done_pulse_d        = 1'b0;

        fifo_in_rinc_o      = 1'b0;
        sram_rd_req         = 1'b0;
        sram_rd_is_weight_d = 1'b0;
        sram_rd_addr        = '0;

        bank_cs[0]          = 1'b0;
        bank_we[0]          = 1'b0;
        bank_addr[0]        = '0;
        bank_cs[1]          = 1'b0;
        bank_we[1]          = 1'b0;
        bank_addr[1]        = '0;

        // Track completed output rows pushed to FIFO_OUT
        if (array_out_valid_i && pipe_advance) begin
            out_cnt_d = out_cnt_q + (ADDR_W+1)'(1);
        end

        case (state_q)
            ST_IDLE: begin
                // Pre-fill active_bank linearly up to DEPTH while idle.
                // Never spill to standby_bank in ST_IDLE (target_words may still
                // reflect the previous tile's CSR config before host updates CFG_DIM).
                if (gclk_active_i && !fifo_in_empty_i && (bank_wr_cnt_q[active_bank_q] < (ADDR_W+1)'(DEPTH))) begin
                    fifo_in_rinc_o               = 1'b1;
                    bank_cs[active_bank_q]       = 1'b1;
                    bank_we[active_bank_q]       = 1'b1;
                    bank_addr[active_bank_q]     = bank_wr_cnt_q[active_bank_q][ADDR_W-1:0];
                    bank_wr_cnt_d[active_bank_q] = bank_wr_cnt_q[active_bank_q] + (ADDR_W+1)'(1);
                end

                if (start_pulse_i) begin
                    rd_cnt_d  = '0;
                    out_cnt_d = '0;
                    if (bank_wr_cnt_d[active_bank_q] >= target_words) begin
                        if (mode_i) begin
                            state_d = ST_LOAD_WEIGHT;
                        end else begin
                            state_d = ST_COMPUTE;
                        end
                    end else begin
                        state_d = ST_FILL_ACTIVE;
                    end
                end
            end

            ST_FILL_ACTIVE: begin
                if (bank_wr_cnt_q[active_bank_q] >= tile_words_q) begin
                    if (mode_q) begin
                        state_d = ST_LOAD_WEIGHT;
                    end else begin
                        state_d = ST_COMPUTE;
                    end
                end else if (!fifo_in_empty_i) begin
                    fifo_in_rinc_o               = 1'b1;
                    bank_cs[active_bank_q]       = 1'b1;
                    bank_we[active_bank_q]       = 1'b1;
                    bank_addr[active_bank_q]     = bank_wr_cnt_q[active_bank_q][ADDR_W-1:0];
                    bank_wr_cnt_d[active_bank_q] = bank_wr_cnt_q[active_bank_q] + (ADDR_W+1)'(1);
                end
            end

            ST_LOAD_WEIGHT: begin
                // Read weights from row (ARRAY_N-1) down to 0 so vertical top->bottom
                // shifting lands row 0 in PE row 0 and row 7 in PE row 7.
                if (rd_cnt_q < tile_words_q) begin
                    sram_rd_req             = 1'b1;
                    sram_rd_is_weight_d     = 1'b1;
                    sram_rd_addr            = ADDR_W'(tile_words_q - (ADDR_W+1)'(1) - rd_cnt_q);
                    bank_cs[active_bank_q]  = 1'b1;
                    bank_we[active_bank_q]  = 1'b0;
                    bank_addr[active_bank_q]= sram_rd_addr;
                    rd_cnt_d                = rd_cnt_q + (ADDR_W+1)'(1);
                end else if (!sram_rd_valid_q) begin
                    // Last weight word shifted into PE array
                    done_pulse_d                 = 1'b1;
                    bank_wr_cnt_d[active_bank_q] = '0;
                    if (bank_wr_cnt_q[standby_bank] != '0) begin
                        active_bank_d = standby_bank;
                    end
                    state_d = ST_IDLE;
                end

                // Ping-Pong overlap: pre-fill standby bank while loading weights
                if (can_fill_standby) begin
                    fifo_in_rinc_o             = 1'b1;
                    bank_cs[standby_bank]      = 1'b1;
                    bank_we[standby_bank]      = 1'b1;
                    bank_addr[standby_bank]    = bank_wr_cnt_q[standby_bank][ADDR_W-1:0];
                    bank_wr_cnt_d[standby_bank]= bank_wr_cnt_q[standby_bank] + (ADDR_W+1)'(1);
                end
            end

            ST_COMPUTE: begin
                // Feed activations from active bank into systolic array
                if (pipe_advance) begin
                    if (rd_cnt_q < tile_words_q) begin
                        sram_rd_req              = 1'b1;
                        sram_rd_is_weight_d      = 1'b0;
                        sram_rd_addr             = rd_cnt_q[ADDR_W-1:0];
                        bank_cs[active_bank_q]   = 1'b1;
                        bank_we[active_bank_q]   = 1'b0;
                        bank_addr[active_bank_q] = sram_rd_addr;
                        rd_cnt_d                 = rd_cnt_q + (ADDR_W+1)'(1);
                    end else begin
                        state_d = ST_DRAIN;
                    end
                end

                // Ping-Pong overlap: pre-fill standby bank with next tile
                if (can_fill_standby) begin
                    fifo_in_rinc_o             = 1'b1;
                    bank_cs[standby_bank]      = 1'b1;
                    bank_we[standby_bank]      = 1'b1;
                    bank_addr[standby_bank]    = bank_wr_cnt_q[standby_bank][ADDR_W-1:0];
                    bank_wr_cnt_d[standby_bank]= bank_wr_cnt_q[standby_bank] + (ADDR_W+1)'(1);
                end
            end

            ST_DRAIN: begin
                // Continue pre-filling standby bank during pipeline drain
                if (can_fill_standby) begin
                    fifo_in_rinc_o             = 1'b1;
                    bank_cs[standby_bank]      = 1'b1;
                    bank_we[standby_bank]      = 1'b1;
                    bank_addr[standby_bank]    = bank_wr_cnt_q[standby_bank][ADDR_W-1:0];
                    bank_wr_cnt_d[standby_bank]= bank_wr_cnt_q[standby_bank] + (ADDR_W+1)'(1);
                end

                if (out_cnt_d >= tile_words_q) begin
                    done_pulse_d                 = 1'b1;
                    bank_wr_cnt_d[active_bank_q] = '0;
                    if (bank_wr_cnt_q[standby_bank] != '0) begin
                        active_bank_d = standby_bank;
                    end
                    state_d = ST_IDLE;
                end
            end

            default: begin
                state_d = ST_IDLE;
            end
        endcase
    end

    // -------------------------------------------------------------------------
    // Sequential State & Read-Alignment Registers
    // -------------------------------------------------------------------------
    logic done_pulse_q;

    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            state_q             <= ST_IDLE;
            mode_q              <= 1'b0;
            tile_words_q        <= (ADDR_W+1)'(ARRAY_N);
            active_bank_q       <= 1'b0;
            bank_wr_cnt_q[0]    <= '0;
            bank_wr_cnt_q[1]    <= '0;
            rd_cnt_q            <= '0;
            out_cnt_q           <= '0;
            done_pulse_q        <= 1'b0;
            sram_rd_valid_q     <= 1'b0;
            sram_rd_is_weight_q <= 1'b0;
            sram_rd_bank_q      <= 1'b0;
        end else begin
            state_q          <= state_d;
            active_bank_q    <= active_bank_d;
            bank_wr_cnt_q[0] <= bank_wr_cnt_d[0];
            bank_wr_cnt_q[1] <= bank_wr_cnt_d[1];
            rd_cnt_q         <= rd_cnt_d;
            out_cnt_q        <= out_cnt_d;
            done_pulse_q     <= done_pulse_d;

            if (state_q == ST_IDLE && start_pulse_i) begin
                mode_q       <= mode_i;
                tile_words_q <= target_words;
            end

            if (state_q == ST_LOAD_WEIGHT || pipe_advance) begin
                sram_rd_valid_q     <= sram_rd_req;
                sram_rd_is_weight_q <= sram_rd_is_weight_d;
                sram_rd_bank_q      <= active_bank_q;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Outputs
    // -------------------------------------------------------------------------
    assign busy_o                 = (state_q != ST_IDLE);
    assign done_pulse_o           = done_pulse_q;
    assign active_bank_o          = active_bank_q;

    assign array_en_o             = ((state_q == ST_COMPUTE) || (state_q == ST_DRAIN)) && pipe_advance;
    assign array_weight_load_en_o = sram_rd_valid_q && sram_rd_is_weight_q;
    assign array_act_valid_o      = sram_rd_valid_q && (!sram_rd_is_weight_q);
    assign array_data_o           = bank_rdata[sram_rd_bank_q];

    assign fifo_out_winc_o        = gclk_active_i && array_out_valid_i && pipe_advance;
    assign fifo_out_last_o        = fifo_out_winc_o && (out_cnt_d == tile_words_q);
    assign fifo_out_data_o        = array_out_data_i;

endmodule

`default_nettype wire
