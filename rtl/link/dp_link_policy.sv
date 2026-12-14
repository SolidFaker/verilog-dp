`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_link_policy
//   - 源端链路训练策略：PHY 速率/lane 配置 + 单次训练 + 回退
//   - 初始速率/lane 取源端与宿端能力的较小值
//   - 失败回退：先在当前 lane 数下降速，全部速率失败后 lane 数减半并回到最高速率
//   - 1 lane + RBR 仍失败则上报错误
// -----------------------------------------------------------------------------
module dp_link_policy #(
    parameter int unsigned SRC_MAX_RATE     = 3, // 0=RBR,1=HBR,2=HBR2,3=HBR3
    parameter int unsigned SRC_MAX_LANES    = 4,
    parameter int unsigned CFG_TIMEOUT_CLKS = 100000,
    parameter int unsigned CLK_HZ = 100_000_000,
    parameter int unsigned RD_SCALE = 1,
    parameter int unsigned CR_MAX_TRIES = 5,
    parameter int unsigned EQ_MAX_TRIES = 5,
    // The video datapath is built for a fixed lane count, so runtime lane
    // reduction is disabled by default; rate fallback still applies.
    parameter bit          ALLOW_LANE_FALLBACK = 1'b0
) (
    input  logic         clk,
    input  logic         rst,

    input  logic         start,
    input  logic [1:0]   sink_max_rate,
    input  logic [2:0]   sink_max_lanes,
    input  logic         sink_tps3,
    input  logic         sink_tps4,

    output logic [1:0]   rate_sel,
    output logic [2:0]   lane_count,
    output logic         cfg_req,
    output logic [1:0]   cfg_rate_sel,
    output logic [1:0]   cfg_lane_count,
    input  logic         cfg_ack,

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

    typedef enum logic [2:0] {
        ST_IDLE,
        ST_CFG,
        ST_TRAIN_START,
        ST_TRAIN,
        ST_FALLBACK
    } state_t;

    state_t state_q;

    logic [1:0] rate_q;
    logic [2:0] lane_q;
    logic [1:0] max_rate_q;

    logic [31:0] cfg_wait;
    logic        done_r;
    logic        error_r;

    logic       train_start;
    logic       train_busy;
    logic       train_done;
    logic       train_error;

    assign busy      = (state_q != ST_IDLE);
    assign rate_sel  = rate_q;
    assign lane_count= lane_q;
    assign cfg_rate_sel  = rate_q;
    assign done      = done_r;
    assign error     = error_r;

    function automatic logic [1:0] min_rate(
        input logic [1:0] a,
        input logic [1:0] b
    );
        return (a < b) ? a : b;
    endfunction

    function automatic logic [2:0] min_lanes(
        input logic [2:0] a,
        input logic [2:0] b
    );
        logic [2:0] m;
        m = (a < b) ? a : b;
        if (m >= 3'd4) begin
            return 3'd4;
        end else if (m >= 3'd2) begin
            return 3'd2;
        end else begin
            return 3'd1;
        end
    endfunction

    function automatic logic [1:0] lane_cfg(input logic [2:0] n);
        case (n)
            3'd1:    return 2'd0;
            3'd2:    return 2'd1;
            default: return 2'd2;
        endcase
    endfunction

    assign cfg_lane_count = lane_cfg(lane_q);

    dp_link_train_tx #(
        .CLK_HZ       (CLK_HZ),
        .RD_SCALE     (RD_SCALE),
        .CR_MAX_TRIES (CR_MAX_TRIES),
        .EQ_MAX_TRIES (EQ_MAX_TRIES)
    ) u_train (
        .clk             (clk),
        .rst             (rst),
        .start           (train_start),
        .rate_sel        (rate_q),
        .lane_count      (lane_q),
        .sink_tps3       (sink_tps3),
        .sink_tps4       (sink_tps4),
        .busy            (train_busy),
        .done            (train_done),
        .error           (train_error),
        .pattern         (pattern),
        .scramble_disable(scramble_disable),
        .aux_start       (aux_start),
        .aux_write       (aux_write),
        .aux_i2c         (aux_i2c),
        .aux_addr        (aux_addr),
        .aux_len         (aux_len),
        .aux_wdata       (aux_wdata),
        .aux_busy        (aux_busy),
        .aux_done        (aux_done),
        .aux_error       (aux_error),
        .aux_rdata       (aux_rdata),
        .aux_rlen        (aux_rlen)
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            state_q     <= ST_IDLE;
            rate_q      <= 2'd0;
            lane_q      <= 3'd1;
            max_rate_q  <= 2'd0;
            cfg_wait    <= 32'd0;
            cfg_req     <= 1'b0;
            train_start <= 1'b0;
            done_r      <= 1'b0;
            error_r     <= 1'b0;
        end else begin
            cfg_req     <= 1'b0;
            train_start <= 1'b0;
            done_r      <= 1'b0;
            error_r     <= 1'b0;

            case (state_q)
                ST_IDLE: begin
                    if (start) begin
                        if (min_lanes(SRC_MAX_LANES[2:0], sink_max_lanes) !=
                            SRC_MAX_LANES[2:0]) begin
                            error_r <= 1'b1;
                            state_q <= ST_IDLE;
                        end else begin
                            max_rate_q  <= min_rate(SRC_MAX_RATE[1:0], sink_max_rate);
                            rate_q      <= min_rate(SRC_MAX_RATE[1:0], sink_max_rate);
                            lane_q      <= SRC_MAX_LANES[2:0];
                            cfg_wait    <= 32'd0;
                            state_q     <= ST_CFG;
                        end
                    end
                end

                ST_CFG: begin
                    if (cfg_ack) begin
                        cfg_req  <= 1'b0;
                        cfg_wait <= 32'd0;
                        state_q  <= ST_TRAIN_START;
                    end else if (cfg_wait >= CFG_TIMEOUT_CLKS) begin
                        cfg_req  <= 1'b0;
                        cfg_wait <= 32'd0;
                        state_q  <= ST_FALLBACK;
                    end else begin
                        cfg_req  <= 1'b1;
                        cfg_wait <= cfg_wait + 32'd1;
                    end
                end

                ST_TRAIN_START: begin
                    train_start <= 1'b1;
                    state_q     <= ST_TRAIN;
                end

                ST_TRAIN: begin
                    if (train_done) begin
                        if (train_error) begin
                            state_q <= ST_FALLBACK;
                        end else begin
                            done_r  <= 1'b1;
                            state_q <= ST_IDLE;
                        end
                    end
                end

                ST_FALLBACK: begin
                    if (rate_q != 2'd0) begin
                        rate_q  <= rate_q - 2'd1;
                        state_q <= ST_CFG;
                    end else if (ALLOW_LANE_FALLBACK && (lane_q > 3'd1)) begin
                        lane_q  <= lane_q >> 1;
                        rate_q  <= max_rate_q;
                        state_q <= ST_CFG;
                    end else begin
                        error_r <= 1'b1;
                        state_q <= ST_IDLE;
                    end
                end

                default: state_q <= ST_IDLE;
            endcase
        end
    end

    // train_busy 仅用于调试/覆盖；避免 lint 告警
    /* verilator lint_off UNUSEDSIGNAL */
    logic unused_train_busy;
    assign unused_train_busy = train_busy;
    /* verilator lint_on UNUSEDSIGNAL */

endmodule
