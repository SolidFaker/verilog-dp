`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_ssc_model
//   - 可选 SSC 仿真模型：三角波下扩频
//   - 输出当前 ppm 偏移（0 .. -SPREAD_PPM）与 stall 脉冲
//   - stall 表示名义固定时钟下需要插入一个额外周期来模拟频率降低
//   - PERIOD = CLK_HZ / MOD_KHZ，三角波一个周期
// -----------------------------------------------------------------------------
module dp_ssc_model #(
    parameter int unsigned SPREAD_PPM = 5000,
    parameter int unsigned MOD_KHZ    = 30,
    parameter int unsigned CLK_HZ     = 270_000_000
) (
    input  logic               clk,
    input  logic               rst,
    input  logic               enable,

    output logic signed [15:0] ppm,
    output logic               stall
);

    localparam int unsigned PERIOD = CLK_HZ / (MOD_KHZ * 1000);
    localparam int unsigned HALF   = PERIOD / 2;

    logic [31:0] tri_cnt;
    logic [31:0] frac;
    logic [31:0] magnitude;
    logic [31:0] frac_next;

    always_comb begin
        if (tri_cnt < HALF) begin
            magnitude = (SPREAD_PPM * tri_cnt) / HALF;
        end else begin
            magnitude = (SPREAD_PPM * (PERIOD - tri_cnt)) / HALF;
        end
        ppm = -$signed({1'b0, magnitude[14:0]});
    end

    assign frac_next = frac + magnitude;
    assign stall     = enable && (frac_next >= 32'd1_000_000);

    always_ff @(posedge clk) begin
        if (rst) begin
            tri_cnt  <= 32'd0;
            frac <= 32'd0;
        end else if (!enable) begin
            tri_cnt  <= 32'd0;
            frac <= 32'd0;
        end else begin
            if (tri_cnt == (PERIOD - 1)) begin
                tri_cnt <= 32'd0;
            end else begin
                tri_cnt <= tri_cnt + 32'd1;
            end
            if (frac_next >= 32'd1_000_000) begin
                frac <= frac_next - 32'd1_000_000;
            end else begin
                frac <= frac_next;
            end
        end
    end

endmodule
