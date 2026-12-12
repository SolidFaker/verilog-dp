`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_tu_pack
//   - 单行视频数据的 TU 打包（8b/10b SST，固定 TU 结构）
//   - 双缓冲：行 N+1 的字节装载与行 N 的 TU 发射重叠，避免 1080p 下
//     “装载+发射”串行时间超过源行周期导致输入 FIFO 溢出
//   - 每个 TU：VALID_ROWS 行有效数据 + FS + 填充 0 + FE
//   - 行末最后一个 TU 截断，随后发送 BS/BF/BF/BS 序列
// -----------------------------------------------------------------------------
module dp_tx_tu_pack #(
    parameter int unsigned LANES      = 1,
    parameter int unsigned LINE_BYTES = 16,
    parameter int unsigned TU_SIZE    = 64,
    parameter int unsigned VALID_ROWS = 48,
    parameter int unsigned FIFO_DEPTH = 16384
) (
    input  logic        clk,
    input  logic        rst,

    input  logic        line_start,
    input  logic        byte_valid,
    input  logic [7:0]  byte_data,
    output logic        byte_ready,
    output logic        input_ready,   // a free line buffer is available
    output logic        idle,          // no line loading/ready/emitting

    output logic [LANES*8-1:0] sym,
    output logic [LANES-1:0]   k,
    output logic               row_valid,
    output logic               line_done
);

    import dp_kcodes_pkg::*;

    localparam int unsigned LINE_BYTES_16 = LINE_BYTES[15:0];
    localparam int unsigned LANES_16      = LANES[15:0];
    localparam logic [6:0]  TU_SIZE_7     = TU_SIZE[6:0];
    localparam logic [6:0]  VALID_ROWS_7  = VALID_ROWS[6:0];
    localparam logic [6:0]  TU_LAST_7     = TU_SIZE_7 - 7'd1;

    typedef enum logic [1:0] {
        ST_IDLE,
        ST_EMIT,
        ST_BS
    } state_t;

    state_t state_q;

    logic [7:0]  line_buf [0:1][0:LINE_BYTES-1];
    logic        buf_ready [0:1];
    logic        emit_busy [0:1];

    // Writer side
    logic        wr_sel;
    logic        wr_active;
    logic [15:0] wr_cnt;

    // Emitter side
    logic        rd_sel;
    logic [15:0] rd_cnt;
    logic [6:0]  tu_row;
    logic [1:0]  bs_idx;
    logic        line_done_r;

    logic [15:0] rd_left;
    logic        last_data_row;
    logic [15:0] l16;
    logic [15:0] rd_sum;

    assign byte_ready  = wr_active && (wr_cnt < LINE_BYTES_16);
    assign input_ready = !wr_active && !buf_ready[wr_sel] && !emit_busy[wr_sel];

    assign line_done   = line_done_r;
    assign idle        = (state_q == ST_IDLE) && !wr_active &&
                         !buf_ready[0] && !buf_ready[1] &&
                         !emit_busy[0] && !emit_busy[1];
    assign row_valid   = (state_q == ST_EMIT) || (state_q == ST_BS);
    assign rd_left     = LINE_BYTES_16 - rd_cnt;
    assign last_data_row = (rd_left <= LANES_16);

    // 行内数据符号：按 lane 从当前发射缓冲取字节，越界补 0
    always_comb begin
        sym    = '0;
        k      = '0;
        l16    = 16'd0;
        rd_sum = '0;

        if (state_q == ST_EMIT) begin
            if (tu_row < VALID_ROWS_7) begin
                for (int unsigned l = 0; l < LANES; l++) begin
                    l16    = l[15:0];
                    rd_sum = rd_cnt + l16;
                    if (rd_sum < LINE_BYTES_16) begin
                        sym[l*8 +: 8] = line_buf[rd_sel][rd_sum];
                    end
                end
                k = '0;
            end else if (tu_row == VALID_ROWS_7) begin
                for (int unsigned l = 0; l < LANES; l++) begin
                    sym[l*8 +: 8] = DP_CTRL_FS;
                end
                k = '1;
            end else if (tu_row == TU_LAST_7) begin
                for (int unsigned l = 0; l < LANES; l++) begin
                    sym[l*8 +: 8] = DP_CTRL_FE;
                end
                k = '1;
            end else begin
                sym = '0;
                k   = '0;
            end
        end else if (state_q == ST_BS) begin
            if ((bs_idx == 2'd0) || (bs_idx == 2'd3)) begin
                for (int unsigned l = 0; l < LANES; l++) begin
                    sym[l*8 +: 8] = DP_CTRL_BS;
                end
            end else begin
                for (int unsigned l = 0; l < LANES; l++) begin
                    sym[l*8 +: 8] = DP_CTRL_BF;
                end
            end
            k = '1;
        end
    end

    // -------------------------------------------------------------------------
    // Writer + emitter (single process: shares buf_ready/emit_busy flags;
    // the writer only ever touches the free buffer, the emitter the busy one)
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            wr_sel        <= 1'b0;
            wr_active     <= 1'b0;
            wr_cnt        <= 16'd0;
            buf_ready[0]  <= 1'b0;
            buf_ready[1]  <= 1'b0;
            state_q       <= ST_IDLE;
            rd_sel        <= 1'b0;
            rd_cnt        <= 16'd0;
            tu_row        <= 7'd0;
            bs_idx        <= 2'd0;
            line_done_r   <= 1'b0;
            emit_busy[0]  <= 1'b0;
            emit_busy[1]  <= 1'b0;
        end else begin
            line_done_r   <= 1'b0;

            // ---- Writer: load a line into a free buffer ----
            if (!wr_active) begin
                if (line_start && !buf_ready[wr_sel] && !emit_busy[wr_sel]) begin
                    wr_active <= 1'b1;
                    wr_cnt    <= 16'd0;
                end
            end else if (byte_valid && byte_ready) begin
                line_buf[wr_sel][wr_cnt] <= byte_data;
                if ((wr_cnt + 16'd1) == LINE_BYTES_16) begin
                    wr_active     <= 1'b0;
                    buf_ready[wr_sel] <= 1'b1;
                    wr_sel        <= ~wr_sel;
                end else begin
                    wr_cnt <= wr_cnt + 16'd1;
                end
            end

            // ---- Emitter: serialize a ready line into TU rows ----
            case (state_q)
                ST_IDLE: begin
                    if (buf_ready[rd_sel]) begin
                        emit_busy[rd_sel] <= 1'b1;
                        rd_cnt  <= 16'd0;
                        tu_row  <= 7'd0;
                        bs_idx  <= 2'd0;
                        state_q <= ST_EMIT;
                    end
                end

                ST_EMIT: begin
                    if (tu_row < VALID_ROWS_7) begin
                        if (!last_data_row) begin
                            rd_cnt <= rd_cnt + LANES_16;
                            tu_row <= tu_row + 7'd1;
                        end else begin
                            rd_cnt  <= LINE_BYTES_16;
                            state_q <= ST_BS;
                            bs_idx  <= 2'd0;
                        end
                    end else if (tu_row == VALID_ROWS_7) begin
                        tu_row <= tu_row + 7'd1; // FS
                    end else if (tu_row == TU_LAST_7) begin
                        tu_row <= 7'd0;          // FE
                    end else begin
                        tu_row <= tu_row + 7'd1; // 填充
                    end
                end

                ST_BS: begin
                    if (bs_idx == 2'd3) begin
                        bs_idx       <= 2'd0;
                        line_done_r  <= 1'b1;
                        buf_ready[rd_sel] <= 1'b0;
                        emit_busy[rd_sel] <= 1'b0;
                        rd_sel       <= ~rd_sel;
                        state_q      <= ST_IDLE;
                    end else begin
                        bs_idx <= bs_idx + 2'd1;
                    end
                end

                default: state_q <= ST_IDLE;
            endcase
        end
    end

endmodule
