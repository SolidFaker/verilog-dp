`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_training
//   - DP 8b/10b 链路训练图样发送：TPS1/TPS2/TPS3/TPS4
//   - TPS1–TPS3 由 8b/10b 编码器产生，训练期间不加扰
//   - TPS4 直接输出 CP2520 Pattern 3 的 252 个 10-bit 符号（编码后形式）
//   - 每 lane 图样相同；tx_en 按 lane_count 屏蔽未用 lane
//   - 图样切换时复位序列相位与编码器不一致性，并插入 2 拍启动间隔
// -----------------------------------------------------------------------------
module dp_tx_training #(
    parameter int unsigned LANES = 4,
    parameter int unsigned SPL   = 4
) (
    input  logic                    clk,
    input  logic                    rst,

    input  logic [2:0]              pattern,     // 0=off, 1=TPS1, 2=TPS2, 3=TPS3, 4=TPS4
    input  logic [2:0]              lane_count,  // 1 / 2 / 4
    input  logic                    start,       // 重新开始图样序列

    // Pre-8b/10b link interface (the DP IP does not contain 8b/10b):
    //   tx_data8/tx_k: scrambled/pattern data and K flag (TPS1..TPS3)
    //   tx_raw:        raw 10-bit TPS4 symbols (bypasses 8b/10b)
    output logic [LANES*SPL*8-1:0]  tx_data8,
    output logic [LANES*SPL-1:0]    tx_k,
    output logic [LANES*SPL*10-1:0] tx_raw,
    output logic                    tx_raw_sel,
    output logic                    tx_disp_rst,
    output logic [LANES-1:0]        tx_en
);

    import dp_kcodes_pkg::*;
    import dp_tps_pkg::*;

    localparam logic [7:0] D10_2      = 8'h4A;
    localparam logic [7:0] D11_6      = 8'hCB;
    localparam logic [7:0] D30_3      = 8'h7E;
    localparam logic [7:0] TPS4_LEN_8 = DP_TPS4_LEN[7:0];

    logic [2:0]  pattern_q;
    logic        active;
    logic        disp_rst;
    logic        warmup;
    logic [7:0]  sym_idx;
    logic [7:0]  seq_len;

    logic [SPL*8-1:0]  gen_data;
    logic [SPL-1:0]    gen_k;
    logic [SPL*10-1:0] tps4_sym;
    logic              enc_disp;
    logic              enc_k_err;
    logic              unused_enc;

    logic [LANES-1:0] lane_mask;

    assign active   = (pattern != 3'd0);
    assign disp_rst = rst | ~active | (pattern != pattern_q) | start;

    // 图样周期长度
    always_comb begin
        seq_len = 8'd1;
        case (pattern)
            3'd2:    seq_len = 8'd10;
            3'd3:    seq_len = 8'd34;
            3'd4:    seq_len = 8'd252;
            default: seq_len = 8'd1;
        endcase
    end

    // 索引按图样周期回绕；SPL <= 4，一次减法足够
    function automatic logic [7:0] tps_advance(
        input logic [7:0] idx,
        input logic [7:0] len
    );
        logic [8:0] sum;
        sum = {1'b0, idx} + SPL[8:0];
        if (len <= 8'd1) begin
            return 8'd0;
        end else if (sum >= {1'b0, len}) begin
            return sum[7:0] - len;
        end else begin
            return sum[7:0];
        end
    endfunction

    function automatic logic [7:0] tps2_data(input logic [7:0] idx);
        case (idx)
            8'd0, 8'd2: return DP_CH_K28_5;
            8'd1, 8'd3: return D11_6;
            default:    return D10_2;
        endcase
    endfunction

    function automatic logic tps2_k(input logic [7:0] idx);
        return (idx == 8'd0) || (idx == 8'd2);
    endfunction

    function automatic logic [7:0] tps3_data(input logic [7:0] idx);
        if (idx <= 8'd3) begin
            return DP_CH_K28_5;
        end else if (idx <= 8'd11) begin
            return D10_2;
        end else if (idx <= 8'd13) begin
            return DP_CH_K28_5;
        end else begin
            return D30_3;
        end
    endfunction

    function automatic logic tps3_k(input logic [7:0] idx);
        return (idx <= 8'd3) || ((idx >= 8'd12) && (idx <= 8'd13));
    endfunction

    // TPS1–TPS3 的 8-bit 符号与 K 标志
    always_comb begin
        logic [8:0] sum_c;
        logic [8:0] len_c;
        logic [7:0] idx_c;

        gen_data = '0;
        gen_k    = '0;
        idx_c    = 8'd0;
        sum_c    = '0;
        len_c    = {1'b0, seq_len};

        for (int unsigned s = 0; s < SPL; s++) begin
            sum_c = {1'b0, sym_idx} + {5'b0, s[3:0]};
            idx_c = (sum_c >= len_c) ? (sum_c[7:0] - seq_len) : sum_c[7:0];

            case (pattern)
                3'd1: begin
                    gen_data[s*8 +: 8] = D10_2;
                    gen_k[s]           = 1'b0;
                end
                3'd2: begin
                    gen_data[s*8 +: 8] = tps2_data(idx_c);
                    gen_k[s]           = tps2_k(idx_c);
                end
                3'd3: begin
                    gen_data[s*8 +: 8] = tps3_data(idx_c);
                    gen_k[s]           = tps3_k(idx_c);
                end
                default: begin
                    gen_data[s*8 +: 8] = D10_2;
                    gen_k[s]           = 1'b0;
                end
            endcase
        end
    end

    // TPS4 直接查表，每个 lane 相同
    always_comb begin
        logic [8:0] sum_c;
        logic [7:0] idx_c;

        tps4_sym = '0;

        for (int unsigned s = 0; s < SPL; s++) begin
            sum_c = {1'b0, sym_idx} + {5'b0, s[3:0]};
            idx_c = (sum_c >= {1'b0, TPS4_LEN_8}) ?
                    (sum_c[7:0] - TPS4_LEN_8) : sum_c[7:0];
            tps4_sym[s*10 +: 10] = DP_TPS4_SYM[idx_c];
        end
    end

    // No 8b/10b in the IP: expose the pre-encoded data/K and the raw TPS4
    // symbols; the GT/PHY model performs 8b/10b (except for raw TPS4).
    always_comb begin
        tx_data8 = '0;
        tx_k     = '0;
        tx_raw   = '0;
        for (int unsigned l = 0; l < LANES; l++) begin
            tx_data8[l*SPL*8 +: SPL*8] = gen_data;
            tx_k[l*SPL +: SPL]         = gen_k;
            tx_raw[l*SPL*10 +: SPL*10] = tps4_sym;
        end
    end

    assign tx_raw_sel  = (pattern == 3'd4);
    assign tx_disp_rst = disp_rst;

    always_comb begin
        lane_mask = '0;
        for (int unsigned l = 0; l < LANES; l++) begin
            lane_mask[l] = (l < lane_count);
        end
    end

    assign tx_en = (active && !warmup && !disp_rst) ? lane_mask : '0;

    always_ff @(posedge clk) begin
        if (rst) begin
            pattern_q <= 3'd0;
            sym_idx   <= 8'd0;
            warmup    <= 1'b1;
        end else begin
            pattern_q <= pattern;

            if (disp_rst) begin
                sym_idx <= 8'd0;
                warmup  <= 1'b1;
            end else if (warmup) begin
                // 等编码器输出第一组符号后再置 tx_en
                warmup <= 1'b0;
            end else begin
                sym_idx <= tps_advance(sym_idx, seq_len);
            end
        end
    end


endmodule
