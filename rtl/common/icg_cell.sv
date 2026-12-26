`default_nettype none

// -----------------------------------------------------------------------------
// Module      : icg_cell
// Description : Latch-based Integrated Clock Gating (ICG) wrapper with DFT
//               test_en bypass. Define USE_FOUNDRY_ICG during 55nm synthesis
//               to bind directly to the foundry CLKGATETST standard cell.
//               Note: en_i must be driven by a registered signal in clk_i
//               domain to guarantee glitch-free setup timing.
// -----------------------------------------------------------------------------
module icg_cell (
    input  logic clk_i,
    input  logic en_i,
    input  logic test_en_i,
    output logic gclk_o
);

`ifdef USE_FOUNDRY_ICG
    // 55nm foundry standard cell hook (replace cell name with target PDK cell)
    CLKGATETST_X4 u_foundry_icg (
        .CK (clk_i),
        .E  (en_i),
        .SE (test_en_i),
        .GCK(gclk_o)
    );
`else
    // Deliberate active-low transparent latch for behavioral/RTL simulation
    // and pre-foundry synthesis (waived by instance name in lint_waivers.csv)
    logic en_latched_q;

    always_latch begin
        if (!clk_i) begin
            en_latched_q <= en_i | test_en_i;
        end
    end

    assign gclk_o = clk_i & en_latched_q;
`endif

endmodule

`default_nettype wire
