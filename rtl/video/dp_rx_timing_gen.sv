`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rx_timing_gen
//   - 根据 MSA 字段再生视频时序
//   - HStart/VStart 定义为相对 HSync/VSync 前沿的有效起始位置；
//     再生时把同步前沿放在计数器 0，DE 窗口由 MSA 决定
//   - 输出 hsync/vsync/de/x/y/frame_start/in_vblank
// -----------------------------------------------------------------------------
module dp_rx_timing_gen (
    input  logic        clk,
    input  logic        rst,
    input  logic        enable,
    input  logic        pix_en,

    input  logic [15:0] h_total,
    input  logic [15:0] v_total,
    input  logic [15:0] h_start,
    input  logic [15:0] v_start,
    input  logic [15:0] h_width,
    input  logic [15:0] v_height,
    input  logic [14:0] h_sync_width,
    input  logic [14:0] v_sync_width,
    input  logic        hsp,
    input  logic        vsp,

    output logic        hsync,
    output logic        vsync,
    output logic        de,
    output logic        in_vblank,
    output logic [15:0] x,
    output logic [15:0] y,
    output logic        frame_start
);

    logic [15:0] h_cnt;
    logic [15:0] v_cnt;
    logic [15:0] h_end;
    logic [15:0] v_end;
    logic [15:0] hsw_16;
    logic [15:0] vsw_16;
    logic        hsync_act;
    logic        vsync_act;
    logic        h_active;
    logic        v_active;
    logic [15:0] h_last;
    logic [15:0] v_last;

    assign hsw_16 = {1'b0, h_sync_width};
    assign vsw_16 = {1'b0, v_sync_width};
    assign h_end  = h_start + h_width;
    assign v_end  = v_start + v_height;

    assign hsync_act = (h_cnt < hsw_16);
    assign vsync_act = (v_cnt < vsw_16);
    assign h_active  = (h_cnt >= h_start) && (h_cnt < h_end);
    assign v_active  = (v_cnt >= v_start) && (v_cnt < v_end);

    assign hsync = (hsync_act == hsp);
    assign vsync = (vsync_act == vsp);
    assign de    = h_active && v_active;
    assign in_vblank = !v_active;
    assign x     = h_cnt;
    assign y     = v_cnt;
    assign frame_start = (h_cnt == 16'd0) && (v_cnt == 16'd0);

    // 防止非法 MSA 造成永远不递增（尺寸为 0 时保持）
    assign h_last = (h_total == 16'd0) ? 16'd0 : (h_total - 16'd1);
    assign v_last = (v_total == 16'd0) ? 16'd0 : (v_total - 16'd1);

    always_ff @(posedge clk) begin
        if (rst) begin
            h_cnt <= 16'd0;
            v_cnt <= 16'd0;
        end else if (enable && pix_en) begin
            if (h_cnt >= h_last) begin
                h_cnt <= 16'd0;
                if (v_cnt >= v_last) begin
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
