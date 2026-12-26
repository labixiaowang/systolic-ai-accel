`default_nettype none

// -----------------------------------------------------------------------------
// Module      : async_fifo
// Description : Dual-clock Gray-code asynchronous FIFO (Cummings style) with
//               2-FF pointer synchronizers and first-word fall-through (FWFT)
//               read data presentation.
//               DEPTH must be a power of two >= 2.
// -----------------------------------------------------------------------------
module async_fifo #(
    parameter int DATA_W = 64,
    parameter int DEPTH  = 16
) (
    // Write clock domain
    input  logic              wclk_i,
    input  logic              wrst_n_i,
    input  logic              winc_i,
    input  logic [DATA_W-1:0] wdata_i,
    output logic              wfull_o,

    // Read clock domain
    input  logic              rclk_i,
    input  logic              rrst_n_i,
    input  logic              rinc_i,
    output logic [DATA_W-1:0] rdata_o,
    output logic              rempty_o
);

    localparam int ADDR_W = $clog2(DEPTH);
    localparam int PTR_W  = ADDR_W + 1;

    // synthesis translate_off
    initial begin
        if (DEPTH < 2 || ((DEPTH & (DEPTH - 1)) != 0)) begin
            $fatal(1, "async_fifo: DEPTH (%0d) must be a power of 2 >= 2", DEPTH);
        end
    end
    // synthesis translate_on

    // -------------------------------------------------------------------------
    // Storage Array (register-file based for small CDC depth)
    // -------------------------------------------------------------------------
    logic [DATA_W-1:0] mem_q [0:DEPTH-1];

    // Write-domain pointers & synchronized read pointer
    logic [PTR_W-1:0]  wbin_q, wbin_d;
    logic [PTR_W-1:0]  wgray_q, wgray_d;
    logic [PTR_W-1:0]  wq1_rptr_q, wq2_rptr_q;
    logic [ADDR_W-1:0] waddr;
    logic              wfull_q, wfull_d;

    // Read-domain pointers & synchronized write pointer
    logic [PTR_W-1:0]  rbin_q, rbin_d;
    logic [PTR_W-1:0]  rgray_q, rgray_d;
    logic [PTR_W-1:0]  rq1_wptr_q, rq2_wptr_q;
    logic [ADDR_W-1:0] raddr;
    logic              rempty_q, rempty_d;

    // -------------------------------------------------------------------------
    // Write Clock Domain
    // -------------------------------------------------------------------------
    assign waddr   = wbin_q[ADDR_W-1:0];
    assign wfull_o = wfull_q;

    always_comb begin
        wbin_d  = wbin_q + {{(PTR_W-1){1'b0}}, (winc_i & ~wfull_q)};
        wgray_d = (wbin_d >> 1) ^ wbin_d;
        wfull_d = (wgray_d == {~wq2_rptr_q[PTR_W-1:PTR_W-2], wq2_rptr_q[PTR_W-3:0]});
    end

    always_ff @(posedge wclk_i or negedge wrst_n_i) begin
        if (!wrst_n_i) begin
            wbin_q  <= '0;
            wgray_q <= '0;
            wfull_q <= 1'b0;
        end else begin
            wbin_q  <= wbin_d;
            wgray_q <= wgray_d;
            wfull_q <= wfull_d;
        end
    end

    always_ff @(posedge wclk_i) begin
        if (winc_i && !wfull_q) begin
            mem_q[waddr] <= wdata_i;
        end
    end

    // 2-FF CDC synchronizer: rgray_q (rclk) -> wclk
    always_ff @(posedge wclk_i or negedge wrst_n_i) begin
        if (!wrst_n_i) begin
            wq1_rptr_q <= '0;
            wq2_rptr_q <= '0;
        end else begin
            wq1_rptr_q <= rgray_q;
            wq2_rptr_q <= wq1_rptr_q;
        end
    end

    // -------------------------------------------------------------------------
    // Read Clock Domain
    // -------------------------------------------------------------------------
    assign raddr    = rbin_q[ADDR_W-1:0];
    assign rdata_o  = mem_q[raddr];
    assign rempty_o = rempty_q;

    always_comb begin
        rbin_d   = rbin_q + {{(PTR_W-1){1'b0}}, (rinc_i & ~rempty_q)};
        rgray_d  = (rbin_d >> 1) ^ rbin_d;
        rempty_d = (rgray_d == rq2_wptr_q);
    end

    always_ff @(posedge rclk_i or negedge rrst_n_i) begin
        if (!rrst_n_i) begin
            rbin_q   <= '0;
            rgray_q  <= '0;
            rempty_q <= 1'b1;
        end else begin
            rbin_q   <= rbin_d;
            rgray_q  <= rgray_d;
            rempty_q <= rempty_d;
        end
    end

    // 2-FF CDC synchronizer: wgray_q (wclk) -> rclk
    always_ff @(posedge rclk_i or negedge rrst_n_i) begin
        if (!rrst_n_i) begin
            rq1_wptr_q <= '0;
            rq2_wptr_q <= '0;
        end else begin
            rq1_wptr_q <= wgray_q;
            rq2_wptr_q <= rq1_wptr_q;
        end
    end

endmodule

`default_nettype wire
