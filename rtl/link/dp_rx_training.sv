`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rx_training
//   - DP 8b/10b 链路训练图样检查（TPS1–TPS4）
//   - 每 lane 独立完成 8b/10b 解码、图样相位跟踪、锁定与错误检测
//   - TPS1 → CR_DONE；TPS2/TPS3/TPS4 → EQ_DONE + SYMBOL_LOCKED
//   - 每时钟只检查该 lane 字的第 0 个符号，相位按 SPL 步进；锁定时间
//     以符号计是 SPL 倍，但每时钟逻辑只需 1 个比较器
//   - 训练图样改变时复位本 lane 的相位/锁定；模式 0 时保持状态供源端读取
// -----------------------------------------------------------------------------
module dp_rx_training #(
    parameter int unsigned LANES        = 4,
    parameter int unsigned SPL          = 4,
    parameter int unsigned CR_LOCK_SYMS = 64,
    parameter int unsigned EQ_LOCK_SYMS = 128,
    parameter int unsigned SYM_LOCK_SYMS = 16,
    parameter int unsigned ADJ_WIN_SYMS = 256,
    parameter int unsigned ADJ_ERR_THRESH = 16
) (
    input  logic                    clk,
    input  logic                    rst,

    input  logic [2:0]              pattern,     // 0=off, 1=TPS1, 2=TPS2, 3=TPS3, 4=TPS4
    input  logic [2:0]              lane_count,  // 1 / 2 / 4

    // Pre-8b/10b decoded data/K + GT error flags, plus the raw 10-bit link
    // symbols for TPS4 (which are not 8b/10b codes).
    input  logic [LANES*SPL*8-1:0]  rx_data,
    input  logic [LANES*SPL-1:0]    rx_k,
    input  logic [LANES-1:0]        rx_code_err,
    input  logic [LANES-1:0]        rx_disp_err,
    input  logic [LANES*SPL*10-1:0] rx_raw,
    input  logic [LANES-1:0]        rx_valid,

    output logic [LANES-1:0]        cr_done,
    output logic [LANES-1:0]        eq_done,
    output logic [LANES-1:0]        symbol_locked,
    output logic                    align_done,
    output logic [LANES*4-1:0]      adjust_req
);

    import dp_kcodes_pkg::*;
    import dp_tps_pkg::*;

    localparam logic [7:0] D10_2 = 8'h4A;
    localparam logic [7:0] D11_6 = 8'hCB;
    localparam logic [7:0] D30_3 = 8'h7E;

    localparam logic [15:0] CR_LOCK_16  = CR_LOCK_SYMS[15:0];
    localparam logic [15:0] EQ_LOCK_16  = EQ_LOCK_SYMS[15:0];
    localparam logic [15:0] SYM_LOCK_16 = SYM_LOCK_SYMS[15:0];
    localparam logic [15:0] WIN_LAST_16 = ADJ_WIN_SYMS[15:0] - 16'd1;
    localparam logic [15:0] THRESH_16   = ADJ_ERR_THRESH[15:0];
    // SPL=1: hold the expected phase on mismatch so the TX pattern advances
    // and the RX searches for alignment.  SPL>1: keep the original +1 search.
    localparam logic [15:0] MISMATCH_STEP = (SPL == 1) ? 16'd0 : 16'd1;

    logic [2:0] pattern_q;
    logic       pattern_change;

    assign pattern_change = (pattern != pattern_q);


    logic [LANES-1:0] enabled;

    always_comb begin
        enabled = '0;
        for (int unsigned l = 0; l < LANES; l++) begin
            enabled[l] = (l < lane_count);
        end
    end

    function automatic logic [7:0] pattern_len(input logic [2:0] pat);
        case (pat)
            3'd2:    return 8'd10;
            3'd3:    return 8'd34;
            3'd4:    return 8'd252;
            default: return 8'd1;
        endcase
    endfunction

    function automatic logic [7:0] exp_data(
        input logic [2:0] pat,
        input logic [7:0] ph
    );
        case (pat)
            3'd1: return D10_2;
            3'd2: begin
                case (ph)
                    8'd0, 8'd2: return DP_CH_K28_5;
                    8'd1, 8'd3: return D11_6;
                    default:    return D10_2;
                endcase
            end
            3'd3: begin
                if (ph <= 8'd3) begin
                    return DP_CH_K28_5;
                end else if (ph <= 8'd11) begin
                    return D10_2;
                end else if (ph <= 8'd13) begin
                    return DP_CH_K28_5;
                end else begin
                    return D30_3;
                end
            end
            default: return D10_2;
        endcase
    endfunction

    function automatic logic exp_k(
        input logic [2:0] pat,
        input logic [7:0] ph
    );
        case (pat)
            3'd2: return (ph == 8'd0) || (ph == 8'd2);
            3'd3: return (ph <= 8'd3) || ((ph >= 8'd12) && (ph <= 8'd13));
            default: return 1'b0;
        endcase
    endfunction

    function automatic logic [7:0] phase_next(
        input logic [7:0]  ph,
        input logic [15:0] step,
        input logic [7:0]  len
    );
        logic [15:0] sum;
        sum = {8'h00, ph} + step;
        if (len <= 8'd1) begin
            return 8'd0;
        end else if (sum >= {8'h00, len}) begin
            return sum[7:0] - len;
        end else begin
            return sum[7:0];
        end
    endfunction

    function automatic logic sym_match(
        input logic [2:0] pat,
        input logic [7:0] ph,
        input logic [9:0] raw,
        input logic [7:0] data,
        input logic       k,
        input logic       err
    );
        if (pat == 3'd4) begin
            return (raw == DP_TPS4_SYM[ph]);
        end else if (pat == 3'd0) begin
            return 1'b0;
        end else begin
            return !err && (data == exp_data(pat, ph)) && (k == exp_k(pat, ph));
        end
    endfunction

    logic [7:0]  phase [0:LANES-1];
    logic [15:0] run   [0:LANES-1];
    logic [15:0] win_cnt [0:LANES-1];
    logic [15:0] err_cnt [0:LANES-1];
    logic [1:0]  adj_vs [0:LANES-1];
    logic [1:0]  adj_pe [0:LANES-1];
    logic [3:0]  miss_cnt [0:LANES-1];
    logic [15:0] err_run_vid [0:LANES-1];
    localparam logic [15:0] LOSS_SYMS = 16'd1024;
    logic [LANES-1:0] locked_q;
    logic [LANES-1:0] eq_q;
    logic [LANES-1:0] cr_q;

    assign cr_done       = cr_q;
    assign eq_done       = eq_q;
    assign symbol_locked = locked_q;

    always_comb begin
        adjust_req = '0;
        for (int unsigned l = 0; l < LANES; l++) begin
            adjust_req[l*4 +: 4] = {adj_pe[l], adj_vs[l]};
        end
    end

    always_comb begin
        align_done = 1'b0;
        if (lane_count != 3'd0) begin
            align_done = 1'b1;
            for (int unsigned l = 0; l < LANES; l++) begin
                if ((l < lane_count) && !eq_q[l]) begin
                    align_done = 1'b0;
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            pattern_q <= 3'd0;
            for (int unsigned l = 0; l < LANES; l++) begin
                phase[l]   <= 8'd0;
                run[l]     <= 16'd0;
                win_cnt[l] <= 16'd0;
                err_cnt[l] <= 16'd0;
                adj_vs[l]  <= 2'd0;
                adj_pe[l]  <= 2'd0;
                miss_cnt[l]<= 4'd0;
            end
            locked_q <= '0;
            eq_q     <= '0;
            cr_q     <= '0;
        end else begin
            pattern_q <= pattern;

            if (pattern_change) begin
                for (int unsigned l = 0; l < LANES; l++) begin
                    phase[l]    <= 8'd0;
                    run[l]      <= 16'd0;
                    miss_cnt[l] <= 4'd0;
                    err_run_vid[l] <= 16'd0;
                end
                if (pattern == 3'd1) begin
                    cr_q     <= '0;
                    eq_q     <= '0;
                    locked_q <= '0;
                    for (int unsigned l = 0; l < LANES; l++) begin
                        win_cnt[l] <= 16'd0;
                        err_cnt[l] <= 16'd0;
                        adj_vs[l]  <= 2'd0;
                        adj_pe[l]  <= 2'd0;
                    end
                end else if (pattern >= 3'd2) begin
                    eq_q     <= '0;
                    locked_q <= '0;
                end
            end else if (pattern != 3'd0) begin
                for (int unsigned l = 0; l < LANES; l++) begin
                    if (enabled[l] && rx_valid[l]) begin
                        // 错误窗口评估：EQ 阶段错误过多则提升电压摆幅，再提升预加重
                        if (win_cnt[l] == WIN_LAST_16) begin
                            if ((pattern >= 3'd2) && (err_cnt[l] > THRESH_16)) begin
                                if (adj_vs[l] != 2'd3) begin
                                    adj_vs[l] <= adj_vs[l] + 2'd1;
                                end else if (adj_pe[l] != 2'd3) begin
                                    adj_pe[l] <= adj_pe[l] + 2'd1;
                                end
                            end
                            win_cnt[l] <= 16'd0;
                            err_cnt[l] <= 16'd0;
                        end else begin
                            win_cnt[l] <= win_cnt[l] + 16'd1;
                        end

                        if (sym_match(pattern, phase[l],
                                      rx_raw[l*SPL*10 +: 10],
                                      rx_data[l*SPL*8 +: 8],
                                      rx_k[l*SPL],
                                      rx_code_err[l] | rx_disp_err[l])) begin
                            miss_cnt[l] <= 4'd0;
                            if (run[l] != 16'hFFFF) begin
                                run[l] <= run[l] + 16'd1;
                            end
                            if ((run[l] + 16'd1) >= SYM_LOCK_16) begin
                                locked_q[l] <= 1'b1;
                            end
                            if ((pattern == 3'd1) &&
                                ((run[l] + 16'd1) >= CR_LOCK_16)) begin
                                cr_q[l] <= 1'b1;
                            end
                            if ((pattern >= 3'd2) &&
                                ((run[l] + 16'd1) >= EQ_LOCK_16)) begin
                                eq_q[l] <= 1'b1;
                            end
                            phase[l] <= phase_next(phase[l], SPL[15:0],
                                                   pattern_len(pattern));
                        end else begin
                            run[l] <= 16'd0;
                            if (miss_cnt[l] != 4'hF)
                                miss_cnt[l] <= miss_cnt[l] + 4'd1;
                            if ((miss_cnt[l] + 4'd1) >= 4'd8) begin
                                locked_q[l] <= 1'b0;
                                if (pattern == 3'd1) begin
                                    cr_q[l] <= 1'b0;
                                end else begin
                                    eq_q[l] <= 1'b0;
                                end
                            end
                            if (err_cnt[l] != 16'hFFFF) begin
                                err_cnt[l] <= err_cnt[l] + 16'd1;
                            end
                            phase[l] <= phase_next(phase[l], MISMATCH_STEP,
                                                   pattern_len(pattern));
                        end
                    end
                end
            end else begin
                // Normal video operation: keep monitoring symbol validity so
                // a sustained loss of lock drops align_done / lane status.
                for (int unsigned l = 0; l < LANES; l++) begin
                    if (enabled[l] && rx_valid[l]) begin
                        if (rx_code_err[l] || rx_disp_err[l]) begin
                            if (err_run_vid[l] != 16'hFFFF)
                                err_run_vid[l] <= err_run_vid[l] + 16'd1;
                            if ((err_run_vid[l] + 16'd1) >= LOSS_SYMS) begin
                                locked_q[l] <= 1'b0;
                                eq_q[l]     <= 1'b0;
                                cr_q[l]     <= 1'b0;
                            end
                        end else begin
                            err_run_vid[l] <= 16'd0;
                        end
                    end
                end
            end
        end
    end

endmodule
