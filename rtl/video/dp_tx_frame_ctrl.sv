`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_frame_ctrl
//   - 帧级发送序列控制：逐行启动 TU pack、帧末启动 VBlank 序列
//   - 行 N 的 TU 发射与行 N+1 的像素装载重叠：
//     第 N 行像素接收完毕后，只需等待该行字节装载完成（line_loaded）且
//     TU pack 有空闲行缓冲（input_ready），即可启动下一行；
//     仅帧末最后一行需要等待整行发射结束（tu_line_done）后才进入 VBlank
//   - 像素接口由 x/y + pixel_valid 提供；pixel_ready 由像素打包器反压
//   - 不生成完整 VTG（行/场消隐时间由上层或 TU/blank 序列填充）
// -----------------------------------------------------------------------------
module dp_tx_frame_ctrl #(
    parameter int unsigned H_ACTIVE = 1920,
    parameter int unsigned V_ACTIVE = 1080
) (
    input  logic        clk,
    input  logic        rst,
    input  logic        start,

    input  logic        pixel_ready,
    input  logic [2:0]  pixel_count,
    input  logic        tu_line_done,
    input  logic        tu_idle,
    input  logic        input_ready,
    input  logic        blank_done,
    input  logic        last_bs_row,

    output logic [15:0] x,
    output logic [15:0] y,
    output logic        pixel_valid,
    output logic        line_start,
    output logic        blank_start,
    output logic        frame_done,
    output logic        busy,
    output logic        last_line
);

    localparam logic [15:0] H_LAST = H_ACTIVE[15:0] - 16'd1;
    localparam logic [15:0] V_LAST = V_ACTIVE[15:0] - 16'd1;

    typedef enum logic [2:0] {
        ST_IDLE,
        ST_LINE_START,
        ST_ACTIVE,
        ST_WAIT_BUF,
        ST_WAIT_LINE,
        ST_VBLANK_START,
        ST_VBLANK_WAIT
    } state_t;

    state_t state_q;

    logic [15:0] x_q, y_q;
    logic        done_r;

    assign x           = x_q;
    assign y           = y_q;
    assign pixel_valid = (state_q == ST_ACTIVE);
    // Only start a line when the TU pack has a free line buffer
    assign line_start  = (state_q == ST_LINE_START) && input_ready;
    assign blank_start = (state_q == ST_VBLANK_START) ||
                         ((state_q == ST_WAIT_LINE) && last_bs_row);
    assign frame_done  = done_r;
    assign busy        = (state_q != ST_IDLE);
    assign last_line   = (y_q == V_LAST);

    always_ff @(posedge clk) begin
        if (rst) begin
            state_q <= ST_IDLE;
            x_q     <= 16'd0;
            y_q     <= 16'd0;
            done_r  <= 1'b0;
        end else begin
            done_r <= 1'b0;

            case (state_q)
                ST_IDLE: begin
                    if (start) begin
                        x_q     <= 16'd0;
                        y_q     <= 16'd0;
                        state_q <= ST_LINE_START;
                    end
                end

                ST_LINE_START: begin
                    // line_start is asserted combinationally only when the TU
                    // pack can accept a new line; proceed once it is issued.
                    if (input_ready)
                        state_q <= ST_ACTIVE;
                end

                ST_ACTIVE: begin
                    if (pixel_ready) begin
                        if ((x_q + pixel_count) >= H_ACTIVE[15:0]) begin
                            x_q     <= 16'd0;
                            // Last line must fully drain (emit) before VBlank;
                            // earlier lines only wait for their bytes to load.
                            state_q <= (y_q == V_LAST) ? ST_WAIT_LINE
                                                       : ST_WAIT_BUF;
                        end else begin
                            x_q <= x_q + pixel_count;
                        end
                    end
                end

                ST_WAIT_BUF: begin
                    // The current line's bytes are fully loaded (writer idle)
                    // once a buffer is free again; then start line N+1 while
                    // the previous line's TU emission continues in parallel.
                    if (input_ready) begin
                        y_q     <= y_q + 16'd1;
                        state_q <= ST_LINE_START;
                    end
                end

                ST_WAIT_LINE: begin
                    // Start VBlank on the last BS row so the VB-ID directly
                    // follows the BS sequence (no gap).
                    if (last_bs_row)
                        state_q <= ST_VBLANK_WAIT;
                    else if (tu_line_done && tu_idle)
                        state_q <= ST_VBLANK_START;
                end

                ST_VBLANK_START: begin
                    state_q <= ST_VBLANK_WAIT;
                end

                ST_VBLANK_WAIT: begin
                    if (blank_done) begin
                        done_r  <= 1'b1;
                        state_q <= ST_IDLE;
                    end
                end

                default: state_q <= ST_IDLE;
            endcase
        end
    end

endmodule
