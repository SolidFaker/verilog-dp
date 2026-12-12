`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_video_timing_pkg
//   - v1 验收分辨率时序预设（CEA-861 风格）
//   - 供 dp_vtg / 帧级视频路径参数化使用
//   - 像素时钟仅作记录；VTG 按像素时钟计数，不依赖绝对频率
// -----------------------------------------------------------------------------
package dp_video_timing_pkg;

    // 1080p60（CEA-861）
    localparam int unsigned P1080_H_ACTIVE = 1920;
    localparam int unsigned P1080_H_FP     = 88;
    localparam int unsigned P1080_H_SYNC   = 44;
    localparam int unsigned P1080_H_BP     = 148;
    localparam int unsigned P1080_V_ACTIVE = 1080;
    localparam int unsigned P1080_V_FP     = 4;
    localparam int unsigned P1080_V_SYNC   = 5;
    localparam int unsigned P1080_V_BP     = 36;
    localparam int unsigned P1080_H_TOTAL  = 2200;
    localparam int unsigned P1080_V_TOTAL  = 1125;
    localparam int unsigned P1080_CLK_KHZ  = 148500;

    // 4K30（CEA-861 3840x2160p30）
    localparam int unsigned P4K30_H_ACTIVE = 3840;
    localparam int unsigned P4K30_H_FP     = 176;
    localparam int unsigned P4K30_H_SYNC   = 88;
    localparam int unsigned P4K30_H_BP     = 296;
    localparam int unsigned P4K30_V_ACTIVE = 2160;
    localparam int unsigned P4K30_V_FP     = 8;
    localparam int unsigned P4K30_V_SYNC   = 10;
    localparam int unsigned P4K30_V_BP     = 72;
    localparam int unsigned P4K30_H_TOTAL  = 4400;
    localparam int unsigned P4K30_V_TOTAL  = 2250;
    localparam int unsigned P4K30_CLK_KHZ  = 297000;

    // 4K60（CEA-861 3840x2160p60）
    localparam int unsigned P4K60_H_ACTIVE = 3840;
    localparam int unsigned P4K60_H_FP     = 176;
    localparam int unsigned P4K60_H_SYNC   = 88;
    localparam int unsigned P4K60_H_BP     = 296;
    localparam int unsigned P4K60_V_ACTIVE = 2160;
    localparam int unsigned P4K60_V_FP     = 8;
    localparam int unsigned P4K60_V_SYNC   = 10;
    localparam int unsigned P4K60_V_BP     = 72;
    localparam int unsigned P4K60_H_TOTAL  = 4400;
    localparam int unsigned P4K60_V_TOTAL  = 2250;
    localparam int unsigned P4K60_CLK_KHZ  = 594000;

endpackage
