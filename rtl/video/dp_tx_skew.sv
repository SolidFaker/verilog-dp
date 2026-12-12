`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_skew
//   - 发送端 lane 间偏斜：lane l 相对 lane0 延迟 l*SKEW 个符号行
//   - DP 8b/10b 增强帧要求相邻 lane 2 个 LS_Clk 偏斜，默认 SKEW=2
//   - 行级接口（每 lane 每拍一个 8-bit 符号 + k + valid）
// -----------------------------------------------------------------------------
module dp_tx_skew #(
    parameter int unsigned LANES = 4,
    parameter int unsigned SKEW  = 2
) (
    input  logic                    clk,
    input  logic                    rst,

    input  logic [LANES*8-1:0]      sym_in,
    input  logic [LANES-1:0]        k_in,
    input  logic [LANES-1:0]        valid_in,

    output logic [LANES*8-1:0]      sym_out,
    output logic [LANES-1:0]        k_out,
    output logic [LANES-1:0]        valid_out
);

    genvar gl;
    generate
        for (gl = 0; gl < LANES; gl++) begin : g_lane
            if ((gl == 0) || (SKEW == 0)) begin : g_no_delay
                assign sym_out[gl*8 +: 8] = sym_in[gl*8 +: 8];
                assign k_out[gl]          = k_in[gl];
                assign valid_out[gl]      = valid_in[gl];
            end else begin : g_delay
                localparam int D = gl * SKEW;

                logic [7:0] sr_sym [0:D-1];
                logic       sr_k   [0:D-1];
                logic       sr_v   [0:D-1];

                always_ff @(posedge clk) begin
                    if (rst) begin
                        for (int unsigned i = 0; i < D; i++) begin
                            sr_sym[i] <= 8'h00;
                            sr_k[i]   <= 1'b0;
                            sr_v[i]   <= 1'b0;
                        end
                    end else begin
                        sr_sym[0] <= sym_in[gl*8 +: 8];
                        sr_k[0]   <= k_in[gl];
                        sr_v[0]   <= valid_in[gl];

                        for (int unsigned i = 1; i < D; i++) begin
                            sr_sym[i] <= sr_sym[i-1];
                            sr_k[i]   <= sr_k[i-1];
                            sr_v[i]   <= sr_v[i-1];
                        end
                    end
                end

                assign sym_out[gl*8 +: 8] = sr_sym[D-1];
                assign k_out[gl]          = sr_k[D-1];
                assign valid_out[gl]      = sr_v[D-1];
            end
        end
    endgenerate

endmodule
