`default_nettype none

// -----------------------------------------------------------------------------
// Module      : pe_int8
// Description : Weight-Stationary (WS) INT8 Processing Element.
//               - Weight Load mode (weight_load_en_i=1): shifts 8-bit signed
//                 weight vertically top -> bottom.
//               - Compute mode (en_i=1): registers activation left -> right
//                 and accumulates INT8 * INT8 into INT32 partial sum flowing
//                 top -> bottom. Holding en_i=0 freezes pipeline cleanly for
//                 lossless backpressure.
// -----------------------------------------------------------------------------
module pe_int8 #(
    parameter int DATA_W = 8,
    parameter int PSUM_W = 32
) (
    input  logic                     clk_i,
    input  logic                     rst_n_i,
    input  logic                     en_i,
    input  logic                     weight_load_en_i,
    input  logic signed [DATA_W-1:0] weight_in_i,
    output logic signed [DATA_W-1:0] weight_out_o,
    input  logic signed [DATA_W-1:0] act_in_i,
    output logic signed [DATA_W-1:0] act_out_o,
    input  logic signed [PSUM_W-1:0] psum_in_i,
    output logic signed [PSUM_W-1:0] psum_out_o
);

    logic signed [DATA_W-1:0]     w_q;
    logic signed [DATA_W-1:0]     act_out_q;
    logic signed [PSUM_W-1:0]     psum_out_q;
    logic signed [2*DATA_W-1:0]   prod;
    logic signed [PSUM_W-1:0]     mac_sum;

    assign prod         = act_in_i * w_q;
    assign mac_sum      = psum_in_i + {{(PSUM_W - 2*DATA_W){prod[2*DATA_W-1]}}, prod};
    assign weight_out_o = w_q;
    assign act_out_o    = act_out_q;
    assign psum_out_o   = psum_out_q;

    // Weight register (vertical shift during weight load)
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            w_q <= '0;
        end else if (weight_load_en_i) begin
            w_q <= weight_in_i;
        end
    end

    // Datapath pipeline registers (activation & partial sum)
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            act_out_q  <= '0;
            psum_out_q <= '0;
        end else if (en_i) begin
            act_out_q  <= act_in_i;
            psum_out_q <= mac_sum;
        end
    end

endmodule

`default_nettype wire
