`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_8b10b_enc_lanes
//   - Optional external 8b/10b encoder for LANES parallel lanes.
//   - Used when the PHY/GT does NOT provide 8b/10b internally.
//   - data/k are the pre-encoded link symbols (post-scrambler); sym is 10-bit.
//   - The valid is registered with the encoder (1 cycle).
// -----------------------------------------------------------------------------
module dp_8b10b_enc_lanes #(
    parameter int unsigned LANES = 4
) (
    input  logic                 clk,
    input  logic                 rst,
    input  logic                 disp_rst,
    input  logic                 valid_in,
    input  logic [LANES*8-1:0]   data,
    input  logic [LANES-1:0]     k,
    output logic [LANES*10-1:0]  sym,
    output logic                 valid_out
);

    logic valid_q;

    always_ff @(posedge clk or posedge rst) begin
        if (rst) valid_q <= 1'b0;
        else     valid_q <= valid_in;
    end

    assign valid_out = valid_q;

    genvar gl;
    generate
        for (gl = 0; gl < LANES; gl++) begin : g_enc
            /* verilator lint_off PINCONNECTEMPTY */
            dp_8b10b_enc #(
                .SPL (1)
            ) u_enc (
                .clk      (clk),
                .rst      (rst),
                .disp_rst (disp_rst),
                .data     (data[gl*8 +: 8]),
                .k        (k[gl]),
                .sym      (sym[gl*10 +: 10]),
                .disparity(),
                .k_err    ()
            );
            /* verilator lint_on PINCONNECTEMPTY */
        end
    endgenerate

endmodule
