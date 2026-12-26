`default_nettype none

// -----------------------------------------------------------------------------
// Module      : sram_sp_wrapper
// Description : Single-port synchronous-read SRAM wrapper (64-bit x 64 = 512 B).
//               - Default mode: synthesizable register-file array (works in
//                 VCS, Verilator, DC/Genus, DFT, Innovus/ICC2).
//               - Foundry mode (+define+USE_FOUNDRY_SRAM): instantiates a
//                 55nm foundry SRAM macro with a Shift-Left DFT test_mode_i
//                 bypass register to eliminate ATPG shadow logic (Risk R1).
// -----------------------------------------------------------------------------
module sram_sp_wrapper #(
    parameter int DATA_W = 64,
    parameter int DEPTH  = 64,
    localparam int ADDR_W = $clog2(DEPTH)
) (
    input  logic              clk_i,
    input  logic              rst_n_i,
    input  logic              test_mode_i,
    input  logic              cs_i,
    input  logic              we_i,
    input  logic [ADDR_W-1:0] addr_i,
    input  logic [DATA_W-1:0] wdata_i,
    output logic [DATA_W-1:0] rdata_o
);

`ifdef USE_FOUNDRY_SRAM
    logic [DATA_W-1:0] macro_rdata;
    logic [DATA_W-1:0] dft_bypass_q;

    // 55nm Foundry Single-Port SRAM Macro stub (replace with vendor macro)
    sram_sp_64x64_55nm u_foundry_sram (
        .CLK  (clk_i),
        .CEN  (~cs_i | test_mode_i),
        .WEN  (~we_i),
        .A    (addr_i),
        .D    (wdata_i),
        .Q    (macro_rdata)
    );

    // DFT bypass flop preserves controllability/observability of shadow logic
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            dft_bypass_q <= '0;
        end else if (test_mode_i) begin
            dft_bypass_q <= wdata_i ^ {{(DATA_W-ADDR_W-2){1'b0}}, cs_i, we_i, addr_i};
        end
    end

    assign rdata_o = test_mode_i ? dft_bypass_q : macro_rdata;
`else
    logic [DATA_W-1:0] mem_q [0:DEPTH-1];
    logic [DATA_W-1:0] rdata_q;

    // Keep test_mode_i referenced cleanly in regfile mode
    logic unused_test_mode;
    assign unused_test_mode = test_mode_i;

    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            rdata_q <= '0;
        end else if (cs_i) begin
            if (we_i) begin
                mem_q[addr_i] <= wdata_i;
            end else begin
                rdata_q <= mem_q[addr_i];
            end
        end
    end

    assign rdata_o = rdata_q;
`endif

endmodule

`default_nettype wire
