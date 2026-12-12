`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_descrambler
//   - DP 8b/10b 主链路解扰器
//   - 与 dp_scrambler 共用 XOR 对称核心；包装成独立模块便于链路层例化
// -----------------------------------------------------------------------------
module dp_descrambler #(
    parameter int unsigned SPL = 4
) (
    input  logic                 clk,
    input  logic                 rst,
    input  logic                 enable,
    input  logic [SPL-1:0]       sr_reset,
    input  logic [SPL*8-1:0]     data_in,
    input  logic [SPL-1:0]       k_in,
    output logic [SPL*8-1:0]     data_out,
    output logic [SPL-1:0]       k_out,
    output logic [15:0]          lfsr_o
);

    dp_scrambler #(
        .SPL (SPL)
    ) u_scrambler (
        .clk      (clk),
        .rst      (rst),
        .enable   (enable),
        .sr_reset (sr_reset),
        .data_in  (data_in),
        .k_in     (k_in),
        .data_out (data_out),
        .k_out    (k_out),
        .lfsr_o   (lfsr_o)
    );

endmodule
