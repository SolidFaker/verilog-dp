// -----------------------------------------------------------------------------
// dp_phy_model
//   - 行为级 PHY 模型（仅仿真，不可综合）
//   - 实现 docs/02 的厂商无关 PHY 接口：配置握手 + 并行符号环回
//   - 支持每 lane 的时钟级偏斜；速率切换仅模拟握手，不改变时钟频率
//   - 不模拟模拟特性（CDR、均衡、SSC、眼图）
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module dp_phy_model #(
    parameter int unsigned LANES      = 4,
    parameter int unsigned SPL        = 4,
    parameter int unsigned SKEW_CLKS  = 0,
    parameter int unsigned CLK_HALF_NS = 5
) (
    input  logic                        refclk,
    input  logic                        phy_rst,
    input  logic                        cfg_clk,
    input  logic                        cfg_rst,

    input  logic [1:0]                  cfg_rate_sel,
    input  logic [1:0]                  cfg_lane_count,
    input  logic                        cfg_rate_req,
    output logic                        cfg_rate_ack,
    output logic                        cfg_rate_busy,
    output logic                        cfg_pll_lock,
    output logic                        cfg_tx_ready,
    output logic                        cfg_rx_ready,
    output logic [LANES-1:0]            cfg_rx_cdr_lock,
    output logic [LANES-1:0]            cfg_rx_sym_align,
    output logic [LANES-1:0]            cfg_rx_pol,

    output logic                        tx_clk,
    output logic                        tx_rst,
    output logic                        rx_clk,
    output logic                        rx_rst,

    input  logic [LANES*SPL*10-1:0]     tx_data,
    input  logic [LANES-1:0]            tx_en,
    input  logic [LANES-1:0]            tx_pol,
    input  logic [LANES*2-1:0]          tx_vs,
    input  logic [LANES*2-1:0]          tx_pe,

    output logic [LANES*SPL*10-1:0]     rx_data,
    output logic [LANES-1:0]            rx_valid
);

    logic tx_clk_r;
    logic rx_clk_r;
    logic ready;

    logic [2:0] cfg_wait;
    logic       cfg_busy;
    logic       cfg_ack;

    logic [LANES*SPL*10-1:0] pipe_q [0:SKEW_CLKS];
    logic [LANES-1:0]        valid_q [0:SKEW_CLKS];

    // 行为级时钟（频率与实际速率无关；符号级测试不依赖绝对频率）
    initial tx_clk_r = 1'b0;
    initial rx_clk_r = 1'b0;
    always #(CLK_HALF_NS) tx_clk_r = ~tx_clk_r;
    always #(CLK_HALF_NS) rx_clk_r = ~rx_clk_r;

    assign tx_clk = tx_clk_r;
    assign rx_clk = rx_clk_r;

    // 配置握手：req -> busy -> ack
    always_ff @(posedge cfg_clk) begin
        if (cfg_rst) begin
            cfg_busy <= 1'b0;
            cfg_ack  <= 1'b0;
            cfg_wait <= 3'd0;
            ready    <= 1'b0;
        end else begin
            cfg_ack <= 1'b0;

            if (cfg_rate_req && !cfg_busy) begin
                cfg_busy <= 1'b1;
                cfg_wait <= 3'd0;
                ready    <= 1'b0;
            end else if (cfg_busy) begin
                if (cfg_wait == 3'd3) begin
                    cfg_busy <= 1'b0;
                    cfg_ack  <= 1'b1;
                    ready    <= 1'b1;
                end else begin
                    cfg_wait <= cfg_wait + 3'd1;
                end
            end
        end
    end

    assign cfg_rate_ack  = cfg_ack;
    assign cfg_rate_busy = cfg_busy;
    assign cfg_pll_lock  = ready;
    assign cfg_tx_ready  = ready;
    assign cfg_rx_ready  = ready;

    assign tx_rst = phy_rst | ~ready;
    assign rx_rst = phy_rst | ~ready;

    // 符号环回：按 lane/symbol 原样传递，支持时钟级偏斜
    always_ff @(posedge tx_clk_r) begin
        if (phy_rst) begin
            for (int unsigned k = 0; k <= SKEW_CLKS; k++) begin
                pipe_q[k]  <= '0;
                valid_q[k] <= '0;
            end
        end else begin
            pipe_q[0]  <= tx_data;
            valid_q[0] <= tx_en;

            for (int unsigned k = 1; k <= SKEW_CLKS; k++) begin
                pipe_q[k]  <= pipe_q[k-1];
                valid_q[k] <= valid_q[k-1];
            end
        end
    end

    assign rx_data  = pipe_q[SKEW_CLKS];
    assign rx_valid = valid_q[SKEW_CLKS];

    // 模型内所有 lane 均已对齐/锁定
    assign cfg_rx_cdr_lock  = {LANES{ready}};
    assign cfg_rx_sym_align = {LANES{ready}};
    assign cfg_rx_pol       = '0;

    // refclk / tx_pol / tx_vs / tx_pe 在行为模型内不参与功能
    logic unused_refclk;
    assign unused_refclk = refclk;
    logic unused_tuning;
    assign unused_tuning = ^tx_pol ^ ^tx_vs ^ ^tx_pe;

endmodule
