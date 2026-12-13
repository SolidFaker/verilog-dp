`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_link_train_tx
//   - DP 8b/10b 源端单次链路训练（CR + EQ）
//   - 通过 AUX master 写 LINK_BW_SET/LANE_COUNT_SET/TRAINING_*，轮询 lane 状态
//   - CR：TPS1 + 关闭加扰；EQ：优先 TPS4，其次 TPS3/TPS2
//   - 解析 ADJUST_REQUEST，更新 drive setting 后重写；失败按次数上报
//   - 训练结束/中止时写 TRAINING_PATTERN_SET=0，恢复加扰
//   - 速率/lane 回退不在此模块内，由 dp_link_policy 负责
// -----------------------------------------------------------------------------
module dp_link_train_tx #(
    parameter int unsigned CLK_HZ     = 100_000_000,
    parameter int unsigned RD_SCALE   = 1, // 仿真加速：1=真实时间，100=快 100 倍
    parameter int unsigned CR_MAX_TRIES = 5,
    parameter int unsigned EQ_MAX_TRIES = 5
) (
    input  logic         clk,
    input  logic         rst,

    input  logic         start,
    input  logic [1:0]   rate_sel,
    input  logic [2:0]   lane_count,
    input  logic         sink_tps3,
    input  logic         sink_tps4,

    output logic         busy,
    output logic         done,
    output logic         error,
    output logic [2:0]   pattern,
    output logic         scramble_disable,

    output logic         aux_start,
    output logic         aux_write,
    output logic         aux_i2c,
    output logic [19:0]  aux_addr,
    output logic [4:0]   aux_len,
    output logic [127:0] aux_wdata,
    input  logic         aux_busy,
    input  logic         aux_done,
    input  logic         aux_error,
    input  logic [127:0] aux_rdata,
    input  logic [4:0]   aux_rlen
);

    localparam logic [3:0] CR_MAX_4 = CR_MAX_TRIES[3:0];
    localparam logic [3:0] EQ_MAX_4 = EQ_MAX_TRIES[3:0];
    localparam int unsigned US_TO_CLKS = CLK_HZ / 1_000_000;

    typedef enum logic [3:0] {
        ST_IDLE,
        ST_RD_INT,
        ST_WR_CFG,
        ST_WR_TPS1,
        ST_WAIT_CR,
        ST_RD_CR,
        ST_EVAL_CR,
        ST_WR_EQ,
        ST_WAIT_EQ,
        ST_RD_EQ,
        ST_EVAL_EQ,
        ST_WR_OFF,
        ST_OK,
        ST_FAIL
    } state_t;

    state_t state_q;

    logic [1:0]  rate_q;
    logic [2:0]  lane_q;
    logic        tps3_q;

    logic [2:0]  pattern_q;
    logic [2:0]  eq_pat;
    logic        abort_q;
    logic        tps4_tried;
    logic [3:0]  tries;
    logic [31:0] wait_cnt;
    logic [31:0] cr_wait_clks;
    logic [31:0] eq_wait_clks;
    logic        aux_pending;
    logic [47:0] status_q;
    logic [7:0]  drive_set [0:3];

    logic        done_r;
    logic        error_r;

    assign busy              = (state_q != ST_IDLE);
    assign done              = done_r;
    assign error             = error_r;
    assign pattern           = pattern_q;
    assign scramble_disable  = (pattern_q == 3'd1) ||
                               (pattern_q == 3'd2) ||
                               (pattern_q == 3'd3);

    // AUX 请求头：地址 + 长度-1 + 长度从 1 开始
    function automatic logic [7:0] rate_code(input logic [1:0] r);
        case (r)
            2'd0:    return 8'h06; // RBR
            2'd1:    return 8'h0A; // HBR
            2'd2:    return 8'h14; // HBR2
            2'd3:    return 8'h1E; // HBR3
            default: return 8'h06;
        endcase
    endfunction

    function automatic logic [7:0] lane_code(input logic [2:0] n);
        case (n)
            3'd1:    return 8'h01;
            3'd2:    return 8'h02;
            3'd4:    return 8'h04;
            default: return 8'h01;
        endcase
    endfunction

    function automatic logic [7:0] pattern_byte(input logic [2:0] p);
        case (p)
            3'd1:    return 8'h21; // TPS1 + SCRAMBLING_DISABLE
            3'd2:    return 8'h22; // TPS2 + SCRAMBLING_DISABLE
            3'd3:    return 8'h23; // TPS3 + SCRAMBLING_DISABLE
            3'd4:    return 8'h07; // TPS4（加扰）
            default: return 8'h00;
        endcase
    endfunction

    function automatic int unsigned us_to_clks(input int unsigned us);
        return (us * US_TO_CLKS) / RD_SCALE;
    endfunction

    // DPCD 0x0000E：EQ 阶段链路状态读取间隔
    function automatic int unsigned eq_interval_us(input logic [6:0] sel);
        case (sel)
            7'd0:    return 400;
            7'd1:    return 4000;
            7'd2:    return 8000;
            7'd3:    return 12000;
            7'd4:    return 16000;
            default: return 400;
        endcase
    endfunction

    logic [3:0] lane_mask;
    logic [3:0] cr_bits;
    logic [3:0] eq_bits;
    logic [3:0] lock_bits;

    always_comb begin
        lane_mask = 4'b0000;
        for (int unsigned l = 0; l < 4; l++) begin
            lane_mask[l] = (l < lane_q);
        end
    end

    // status_q 字节 0..5 = DPCD 0x202..0x207
    assign cr_bits   = {status_q[12], status_q[8], status_q[4], status_q[0]};
    assign eq_bits   = {status_q[13], status_q[9], status_q[5], status_q[1]};
    assign lock_bits = {status_q[14], status_q[10], status_q[6], status_q[2]};

    logic cr_ok;
    logic eq_ok;
    logic adj_diff;
    logic [15:0] adj_bytes;

    assign adj_bytes = {status_q[47:40], status_q[39:32]};

    // 组合状态判断
    always_comb begin
        cr_ok = ((cr_bits & lane_mask) == lane_mask);
        eq_ok = ((eq_bits & lane_mask) == lane_mask) &&
                ((lock_bits & lane_mask) == lane_mask) &&
                status_q[16];
    end

    function automatic logic [3:0] adj_of(input logic [15:0] adj, input int unsigned l);
        case (l)
            0:       return adj[3:0];
            1:       return adj[7:4];
            2:       return adj[11:8];
            default: return adj[15:12];
        endcase
    endfunction

    always_comb begin
        adj_diff = 1'b0;
        for (int unsigned l = 0; l < 4; l++) begin
            if ((l < lane_q) && (adj_of(adj_bytes, l) != drive_set[l][3:0])) begin
                adj_diff = 1'b1;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state_q      <= ST_IDLE;
            rate_q       <= 2'd0;
            lane_q       <= 3'd1;
            tps3_q       <= 1'b0;
            pattern_q    <= 3'd0;
            eq_pat       <= 3'd2;
            abort_q      <= 1'b0;
            tps4_tried   <= 1'b0;
            tries        <= 4'd0;
            wait_cnt     <= 32'd0;
            cr_wait_clks <= 32'd0;
            eq_wait_clks <= 32'd0;
            aux_pending  <= 1'b0;
            status_q     <= '0;
            done_r       <= 1'b0;
            error_r      <= 1'b0;
            for (int unsigned l = 0; l < 4; l++) begin
                drive_set[l] <= 8'h00;
            end
        end else begin
            done_r <= 1'b0;
            error_r <= 1'b0;
            aux_start <= 1'b0;
            aux_write <= 1'b0;
            aux_i2c   <= 1'b0;

            case (state_q)
                ST_IDLE: begin
                    if (start) begin
                        rate_q    <= rate_sel;
                        lane_q    <= lane_count;
                        tps3_q    <= sink_tps3;
                        pattern_q <= 3'd1;
                        eq_pat    <= sink_tps4 ? 3'd4 :
                                      (sink_tps3 ? 3'd3 : 3'd2);
                        abort_q   <= 1'b0;
                        tps4_tried<= 1'b0;
                        tries     <= 4'd0;
                        cr_wait_clks <= us_to_clks(100);
                        eq_wait_clks <= us_to_clks(400);
                        for (int unsigned l = 0; l < 4; l++) begin
                            drive_set[l] <= 8'h00;
                        end
                        state_q <= ST_RD_INT;
                    end
                end

                ST_RD_INT: begin
                    // 读 DPCD 0x0000E，决定 EQ 阶段状态轮询间隔；失败则用默认值
                    if (!aux_pending) begin
                        aux_addr    <= 20'h0000E;
                        aux_len     <= 5'd1;
                        aux_write   <= 1'b0;
                        aux_start   <= 1'b1;
                        aux_pending <= 1'b1;
                    end else if (aux_done) begin
                        aux_pending <= 1'b0;
                        if (!aux_error) begin
                            eq_wait_clks <= us_to_clks(eq_interval_us(aux_rdata[6:0]));
                        end
                        state_q <= ST_WR_CFG;
                    end
                end

                ST_WR_CFG: begin
                    if (!aux_pending) begin
                        // Write LINK_BW_SET/LANE_COUNT_SET plus TPS=0,
                        // lane-set=0, DOWNSPREAD_CTRL=0 (no SSC) and
                        // MAIN_LINK_CHANNEL_CODING_SET=01h (8b/10b).
                        aux_addr    <= 20'h00100;
                        aux_len     <= 5'd9;
                        aux_wdata   <= {8'h01, 8'h00, 8'h00, 8'h00,
                                        8'h00, 8'h00, 8'h00,
                                        (lane_code(lane_q) | 8'h80), rate_code(rate_q)};
                        aux_write   <= 1'b1;
                        aux_start   <= 1'b1;
                        aux_pending <= 1'b1;
                    end else if (aux_done) begin
                        aux_pending <= 1'b0;
                        if (aux_error) begin
                            abort_q <= 1'b1;
                            state_q <= ST_WR_OFF;
                        end else begin
                            state_q <= ST_WR_TPS1;
                        end
                    end
                end

                ST_WR_TPS1: begin
                    if (!aux_pending) begin
                        aux_addr  <= 20'h00102;
                        aux_len   <= 5'd5;
                        aux_wdata <= {88'h0,
                                      drive_set[3], drive_set[2],
                                      drive_set[1], drive_set[0],
                                      pattern_byte(3'd1)};
                        aux_write   <= 1'b1;
                        aux_start   <= 1'b1;
                        aux_pending <= 1'b1;
                    end else if (aux_done) begin
                        aux_pending <= 1'b0;
                        wait_cnt    <= 32'd0;
                        if (aux_error) begin
                            abort_q <= 1'b1;
                            state_q <= ST_WR_OFF;
                        end else begin
                            state_q <= ST_WAIT_CR;
                        end
                    end
                end

                ST_WAIT_CR: begin
                    if (wait_cnt >= cr_wait_clks) begin
                        wait_cnt <= 32'd0;
                        state_q  <= ST_RD_CR;
                    end else begin
                        wait_cnt <= wait_cnt + 32'd1;
                    end
                end

                ST_RD_CR: begin
                    if (!aux_pending) begin
                        aux_addr    <= 20'h00202;
                        aux_len     <= 5'd6;
                        aux_write   <= 1'b0;
                        aux_start   <= 1'b1;
                        aux_pending <= 1'b1;
                    end else if (aux_done) begin
                        aux_pending <= 1'b0;
                        if (aux_error) begin
                            abort_q <= 1'b1;
                            state_q <= ST_WR_OFF;
                        end else begin
                            status_q <= aux_rdata[47:0];
                            state_q  <= ST_EVAL_CR;
                        end
                    end
                end

                ST_EVAL_CR: begin
                    if (cr_ok) begin
                        tries  <= 4'd0;
                        state_q <= ST_WR_EQ;
                    end else if (tries >= (CR_MAX_4 - 4'd1)) begin
                        abort_q <= 1'b1;
                        state_q <= ST_WR_OFF;
                    end else begin
                        tries <= tries + 4'd1;
                        if (adj_diff) begin
                            for (int unsigned l = 0; l < 4; l++) begin
                                if (l < lane_q) begin
                                    drive_set[l] <= {4'h0, adj_of(adj_bytes, l)};
                                end
                            end
                            state_q <= ST_WR_TPS1;
                        end else begin
                            wait_cnt <= 32'd0;
                            state_q  <= ST_WAIT_CR;
                        end
                    end
                end

                ST_WR_EQ: begin
                    if (!aux_pending) begin
                        aux_addr  <= 20'h00102;
                        aux_len   <= 5'd5;
                        aux_wdata <= {88'h0,
                                      drive_set[3], drive_set[2],
                                      drive_set[1], drive_set[0],
                                      pattern_byte(eq_pat)};
                        aux_write   <= 1'b1;
                        aux_start   <= 1'b1;
                        aux_pending <= 1'b1;
                    end else if (aux_done) begin
                        aux_pending <= 1'b0;
                        wait_cnt    <= 32'd0;
                        if (aux_error) begin
                            abort_q <= 1'b1;
                            state_q <= ST_WR_OFF;
                        end else begin
                            // DPCD 写完成后再切换发送图样，避免宿端短时错配
                            pattern_q <= eq_pat;
                            state_q   <= ST_WAIT_EQ;
                        end
                    end
                end

                ST_WAIT_EQ: begin
                    if (wait_cnt >= eq_wait_clks) begin
                        wait_cnt <= 32'd0;
                        state_q  <= ST_RD_EQ;
                    end else begin
                        wait_cnt <= wait_cnt + 32'd1;
                    end
                end

                ST_RD_EQ: begin
                    if (!aux_pending) begin
                        aux_addr    <= 20'h00202;
                        aux_len     <= 5'd6;
                        aux_write   <= 1'b0;
                        aux_start   <= 1'b1;
                        aux_pending <= 1'b1;
                    end else if (aux_done) begin
                        aux_pending <= 1'b0;
                        if (aux_error) begin
                            abort_q <= 1'b1;
                            state_q <= ST_WR_OFF;
                        end else begin
                            status_q <= aux_rdata[47:0];
                            state_q  <= ST_EVAL_EQ;
                        end
                    end
                end

                ST_EVAL_EQ: begin
                    if (eq_ok) begin
                        abort_q <= 1'b0;
                        state_q <= ST_WR_OFF;
                    end else if (tries >= (EQ_MAX_4 - 4'd1)) begin
                        abort_q <= 1'b1;
                        state_q <= ST_WR_OFF;
                    end else begin
                        tries <= tries + 4'd1;
                        if (adj_diff) begin
                            for (int unsigned l = 0; l < 4; l++) begin
                                if (l < lane_q) begin
                                    drive_set[l] <= {4'h0, adj_of(adj_bytes, l)};
                                end
                            end
                            state_q <= ST_WR_EQ;
                        end else if ((eq_pat == 3'd4) && !tps4_tried &&
                                     tps3_q) begin
                            // TPS4 失败后退到 TPS3
                            tps4_tried <= 1'b1;
                            eq_pat     <= 3'd3;
                            state_q    <= ST_WR_EQ;
                        end else begin
                            wait_cnt <= 32'd0;
                            state_q  <= ST_WAIT_EQ;
                        end
                    end
                end

                ST_WR_OFF: begin
                    pattern_q <= 3'd0;
                    if (!aux_pending) begin
                        aux_addr    <= 20'h00102;
                        aux_len     <= 5'd1;
                        aux_wdata   <= 128'h0;
                        aux_write   <= 1'b1;
                        aux_start   <= 1'b1;
                        aux_pending <= 1'b1;
                    end else if (aux_done) begin
                        aux_pending <= 1'b0;
                        if (aux_error || abort_q) begin
                            state_q <= ST_FAIL;
                        end else begin
                            state_q <= ST_OK;
                        end
                    end
                end

                ST_OK: begin
                    done_r  <= 1'b1;
                    state_q <= ST_IDLE;
                end

                ST_FAIL: begin
                    error_r <= 1'b1;
                    done_r  <= 1'b1;
                    state_q <= ST_IDLE;
                end

                default: state_q <= ST_IDLE;
            endcase
        end
    end

    /* verilator lint_off UNUSEDSIGNAL */
    logic unused_aux;
    assign unused_aux = aux_busy ^ (^aux_rlen) ^ (^aux_rdata[127:48]) ^ (^status_q);
    /* verilator lint_on UNUSEDSIGNAL */

endmodule
