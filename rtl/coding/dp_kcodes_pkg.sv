`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_kcodes_pkg
//   - DP 8b/10b 控制字符（SST 非 FEC 模式）
//   - 8-bit 字符值按 HGF EDCBA 表示，与 8b/10b 编码器输入一致
//   - 10-bit 码值由编码器表产生，不在本包中硬编码
// -----------------------------------------------------------------------------
package dp_kcodes_pkg;

    import dp_defs_pkg::*;

    /* verilator lint_off UNUSEDPARAM */

    // 8b/10b 特殊字符的 8-bit 值（HGF EDCBA）
    localparam logic [7:0] DP_CH_K23_7 = 8'hF7;
    localparam logic [7:0] DP_CH_K27_7 = 8'hFB;
    localparam logic [7:0] DP_CH_K28_0 = 8'h1C;
    localparam logic [7:0] DP_CH_K28_1 = 8'h3C;
    localparam logic [7:0] DP_CH_K28_2 = 8'h5C;
    localparam logic [7:0] DP_CH_K28_3 = 8'h7C;
    localparam logic [7:0] DP_CH_K28_4 = 8'h9C;
    localparam logic [7:0] DP_CH_K28_5 = 8'hBC;
    localparam logic [7:0] DP_CH_K28_6 = 8'hDC;
    localparam logic [7:0] DP_CH_K28_7 = 8'hFC;
    localparam logic [7:0] DP_CH_K29_7 = 8'hFD;
    localparam logic [7:0] DP_CH_K30_7 = 8'hFE;

    // SST 非 FEC 模式的控制符号别名（Table 3-9）
    localparam logic [7:0] DP_CTRL_FE  = DP_CH_K23_7;
    localparam logic [7:0] DP_CTRL_BE  = DP_CH_K27_7;
    localparam logic [7:0] DP_CTRL_SR  = DP_CH_K28_0;
    localparam logic [7:0] DP_CTRL_CP  = DP_CH_K28_1;
    localparam logic [7:0] DP_CTRL_SS  = DP_CH_K28_2;
    localparam logic [7:0] DP_CTRL_BF  = DP_CH_K28_3;
    localparam logic [7:0] DP_CTRL_BS  = DP_CH_K28_5;
    localparam logic [7:0] DP_CTRL_EOC = DP_CH_K28_6;
    localparam logic [7:0] DP_CTRL_SE  = DP_CH_K29_7;
    localparam logic [7:0] DP_CTRL_FS  = DP_CH_K30_7;

    // 是否为合法的 8b/10b K 字符
    function automatic logic dp_is_k_char(input logic [7:0] ch);
        case (ch)
            DP_CH_K23_7,
            DP_CH_K27_7,
            DP_CH_K28_0,
            DP_CH_K28_1,
            DP_CH_K28_2,
            DP_CH_K28_3,
            DP_CH_K28_4,
            DP_CH_K28_5,
            DP_CH_K28_6,
            DP_CH_K28_7,
            DP_CH_K29_7,
            DP_CH_K30_7: return 1'b1;
            default:     return 1'b0;
        endcase
    endfunction

    /* verilator lint_on UNUSEDPARAM */

endpackage
