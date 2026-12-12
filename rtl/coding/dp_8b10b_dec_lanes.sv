`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_8b10b_dec_lanes
//   - Optional external 8b/10b decoder for LANES parallel lanes (GT model).
//   - Used when the PHY/GT does not provide 8b/10b internally; the DP IP itself
//     does not contain 8b/10b.
// -----------------------------------------------------------------------------
module dp_8b10b_dec_lanes #(
    parameter int unsigned LANES = 4
) (
    input  logic                 clk,
    input  logic                 rst,
    input  logic                 valid_in,
    input  logic                 rd_rst,
    input  logic [LANES*10-1:0]  sym,
    output logic [LANES*8-1:0]   data,
    output logic [LANES-1:0]     k,
    output logic [LANES-1:0]     code_err,
    output logic [LANES-1:0]     disp_err,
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
        for (gl = 0; gl < LANES; gl++) begin : g_dec
            /* verilator lint_off PINCONNECTEMPTY */
            dp_8b10b_dec #(
                .SPL (1)
            ) u_dec (
                .clk      (clk),
                .rst      (rst),
                .disp_rst (1'b0),
                .rd_rst   (rd_rst),
                .sym      (sym[gl*10 +: 10]),
                .data     (data[gl*8 +: 8]),
                .k        (k[gl]),
                .code_err (code_err[gl]),
                .disp_err (disp_err[gl]),
                .disparity()
            );
            /* verilator lint_on PINCONNECTEMPTY */
        end
    endgenerate

endmodule
