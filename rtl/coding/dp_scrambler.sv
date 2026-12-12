`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_scrambler
//   - DP 8b/10b 主链路每 lane 加扰/解扰核心（XOR 对称）
//   - SPL 个符号/时钟；数据加扰，K 符号旁路但 LFSR 推进
//   - sr_reset 为每符号复位脉冲：SR 符号所在符号位置 1
//   - enable=0 时旁路并保持 LFSR（链路训练期间）
//   - 输出寄存 1 拍；LFSR 状态与输出同拍更新
// -----------------------------------------------------------------------------
module dp_scrambler #(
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

    import dp_scrambler_pkg::*;

    logic [15:0] lfsr_q;
    logic [15:0] lfsr_d;
    logic [15:0] lfsr_s;
    logic [SPL*8-1:0] data_d;
    logic [SPL*8-1:0] data_q;
    logic [SPL-1:0]   k_q;

    // 组合：按符号顺序推进 LFSR；SR 在当前符号结束后载入种子
    always_comb begin
        lfsr_s = lfsr_q;
        data_d = data_in;

        for (int unsigned s = 0; s < SPL; s++) begin
            if (enable) begin
                if (!k_in[s]) begin
                    data_d[s*8 +: 8] = dp_scramble_byte(data_in[s*8 +: 8], lfsr_s[15:8]);
                end

                if (sr_reset[s]) begin
                    lfsr_s = DP_SCRAMBLER_SEED;
                end else begin
                    lfsr_s = dp_lfsr_advance8(lfsr_s);
                end
            end else begin
                // 训练期间：数据旁路，LFSR 保持；SR 仍复位种子
                if (sr_reset[s]) begin
                    lfsr_s = DP_SCRAMBLER_SEED;
                end
            end
        end

        lfsr_d = lfsr_s;
    end

    // 时序：寄存 LFSR 与输出数据
    always_ff @(posedge clk) begin
        if (rst) begin
            lfsr_q <= DP_SCRAMBLER_SEED;
            data_q <= '0;
            k_q    <= '0;
        end else begin
            lfsr_q <= lfsr_d;
            data_q <= data_d;
            k_q    <= k_in;
        end
    end

    assign data_out = data_q;
    assign k_out    = k_q;
    assign lfsr_o   = lfsr_q;

endmodule
