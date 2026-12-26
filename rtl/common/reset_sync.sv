`default_nettype none

// -----------------------------------------------------------------------------
// Module      : reset_sync
// Description : Asynchronous-assert, synchronous-deassert active-low reset
//               synchronizer with Shift-Left DFT test_mode bypass.
//               When test_mode_i == 1'b1, raw rst_n_i is muxed directly to
//               rst_n_o so scan chains can hold reset inactive during shift.
// -----------------------------------------------------------------------------
module reset_sync #(
    parameter int SYNC_STAGES = 2
) (
    input  logic clk_i,
    input  logic rst_n_i,
    input  logic test_mode_i,
    output logic rst_n_o
);

    // synthesis translate_off
    initial begin
        if (SYNC_STAGES < 2) begin
            $fatal(1, "reset_sync: SYNC_STAGES (%0d) must be >= 2", SYNC_STAGES);
        end
    end
    // synthesis translate_on

    logic [SYNC_STAGES-1:0] sync_q;

    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            sync_q <= '0;
        end else begin
            sync_q <= {sync_q[SYNC_STAGES-2:0], 1'b1};
        end
    end

    assign rst_n_o = test_mode_i ? rst_n_i : sync_q[SYNC_STAGES-1];

endmodule

`default_nettype wire
