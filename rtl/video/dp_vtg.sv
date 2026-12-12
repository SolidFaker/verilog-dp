`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_vtg
//   - 通用视频时序发生器（逐行光栅）
//   - 参数为 CEA/CVT 风格的前肩/同步/后肩；支持同步极性
//   - de 在有效像素区为 1；x/y 为当前像素坐标
//   - frame_start 在 (0,0) 处单拍脉冲
// -----------------------------------------------------------------------------
module dp_vtg #(
    parameter int unsigned H_ACTIVE = 1920,
    parameter int unsigned H_FP     = 88,
    parameter int unsigned H_SYNC   = 44,
    parameter int unsigned H_BP     = 148,
    parameter int unsigned V_ACTIVE = 1080,
    parameter int unsigned V_FP     = 4,
    parameter int unsigned V_SYNC   = 5,
    parameter int unsigned V_BP     = 36,
    parameter bit          H_POL    = 1'b1,
    parameter bit          V_POL    = 1'b1
) (
    input  logic        clk,
    input  logic        rst,
    input  logic        enable,

    output logic        hsync,
    output logic        vsync,
    output logic        de,
    output logic [15:0] x,
    output logic [15:0] y,
    output logic        frame_start
);

    localparam int unsigned H_TOTAL = H_ACTIVE + H_FP + H_SYNC + H_BP;
    localparam int unsigned V_TOTAL = V_ACTIVE + V_FP + V_SYNC + V_BP;

    localparam int unsigned H_SYNC_BEG_I = H_ACTIVE + H_FP;
    localparam int unsigned H_SYNC_END_I = H_ACTIVE + H_FP + H_SYNC;
    localparam int unsigned V_SYNC_BEG_I = V_ACTIVE + V_FP;
    localparam int unsigned V_SYNC_END_I = V_ACTIVE + V_FP + V_SYNC;

    localparam logic [15:0] H_ACT_16   = H_ACTIVE[15:0];
    localparam logic [15:0] V_ACT_16   = V_ACTIVE[15:0];
    localparam logic [15:0] H_LAST_16  = H_TOTAL[15:0] - 16'd1;
    localparam logic [15:0] V_LAST_16  = V_TOTAL[15:0] - 16'd1;
    localparam logic [15:0] H_SYNC_BEG = H_SYNC_BEG_I[15:0];
    localparam logic [15:0] H_SYNC_END = H_SYNC_END_I[15:0];
    localparam logic [15:0] V_SYNC_BEG = V_SYNC_BEG_I[15:0];
    localparam logic [15:0] V_SYNC_END = V_SYNC_END_I[15:0];

    logic [15:0] h_cnt;
    logic [15:0] v_cnt;
    logic        hsync_act;
    logic        vsync_act;

    assign hsync_act = (h_cnt >= H_SYNC_BEG) && (h_cnt < H_SYNC_END);
    assign vsync_act = (v_cnt >= V_SYNC_BEG) && (v_cnt < V_SYNC_END);

    assign hsync = (hsync_act == H_POL);
    assign vsync = (vsync_act == V_POL);
    assign de    = (h_cnt < H_ACT_16) && (v_cnt < V_ACT_16);
    assign x     = h_cnt;
    assign y     = v_cnt;
    assign frame_start = (h_cnt == 16'd0) && (v_cnt == 16'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            h_cnt <= 16'd0;
            v_cnt <= 16'd0;
        end else if (enable) begin
            if (h_cnt == H_LAST_16) begin
                h_cnt <= 16'd0;
                if (v_cnt == V_LAST_16) begin
                    v_cnt <= 16'd0;
                end else begin
                    v_cnt <= v_cnt + 16'd1;
                end
            end else begin
                h_cnt <= h_cnt + 16'd1;
            end
        end
    end

endmodule
