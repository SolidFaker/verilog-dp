`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_defs_pkg
//   - 工程级常量、类型与纯函数
//   - 所有位宽/规模参数由本包或模块参数推导，禁止魔数
// -----------------------------------------------------------------------------
package dp_defs_pkg;

    /* verilator lint_off UNUSEDPARAM */
    localparam int unsigned DP_MAX_LANES = 4;
    localparam int unsigned DP_MAX_SPL   = 4;
    localparam int unsigned DP_SYM_W     = 10;
    localparam int unsigned DP_BYTE_W    = 8;

    // DP 链路速率编码（与 PHY 抽象层 cfg_rate_sel 一致）
    typedef enum logic [1:0] {
        DP_RATE_RBR  = 2'd0,
        DP_RATE_HBR  = 2'd1,
        DP_RATE_HBR2 = 2'd2,
        DP_RATE_HBR3 = 2'd3
    } dp_rate_t;

    // lane 数配置编码（与 PHY 抽象层 cfg_lane_count 一致）
    typedef enum logic [1:0] {
        DP_LANES_1 = 2'd0,
        DP_LANES_2 = 2'd1,
        DP_LANES_4 = 2'd2
    } dp_lane_sel_t;

    // 把编码转换为实际 lane 数
    function automatic int unsigned dp_lane_count(input dp_lane_sel_t sel);
        case (sel)
            DP_LANES_1: return 1;
            DP_LANES_2: return 2;
            DP_LANES_4: return 4;
            default:    return 1;
        endcase
    endfunction

    // 把速率编码转换为每 lane 线速率（单位：10 Mbps，便于整数表示）
    // RBR=162, HBR=270, HBR2=540, HBR3=810
    function automatic int unsigned dp_rate_mbps_x10(input dp_rate_t rate);
        case (rate)
            DP_RATE_RBR:  return 162;
            DP_RATE_HBR:  return 270;
            DP_RATE_HBR2: return 540;
            DP_RATE_HBR3: return 810;
            default:      return 162;
        endcase
    endfunction

    /* verilator lint_on UNUSEDPARAM */

endpackage
