`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rx_pixel_unpack_ml
//   - 多 lane 像素恢复，支持 RGB/YCbCr 4:4:4 8/10/12/16bpc
//   - 每个打包组由 BYTES_PER_LANE 个数据行组成；每 lane 的行字节按 MSB-first
//     拼接为该 lane 的比特流，再切分为 PIX_PER_LANE 个像素
//   - 双组缓冲：一组采集、另一组输出，采集与输出并行（吞吐由行率决定）
//   - line_bytes 用于感知行边界：行尾不足一组时立即冲刷尾组
//   - 每组输出 PIX_PER_LANE 拍，每拍 LANES 个像素（光栅顺序）
//   - FIFO 满且无读时置 overflow（sticky）
// -----------------------------------------------------------------------------
module dp_rx_pixel_unpack_ml #(
    parameter int unsigned LANES      = 4,
    parameter int unsigned BPC        = 8,
    parameter int unsigned FIFO_DEPTH = 32
) (
    input  logic                    clk,
    input  logic                    rst,

    input  logic [15:0]             line_bytes,  // bytes per active line
    input  logic                    line_start,  // resync at video start

    input  logic [LANES*8-1:0]      row_bytes,
    input  logic [2:0]              row_len,
    input  logic                    row_valid,

    output logic                    pixel_valid,
    output logic [LANES*3*BPC-1:0]  pixel,
    output logic [2:0]              pixel_count,

    // Sticky: a data row was dropped because the internal FIFO was full.
    output logic                    overflow
);

    localparam int unsigned PIXEL_W        = 3 * BPC;
    localparam int unsigned PIX_PER_LANE   = dp_color_pkg::pix_per_lane(BPC);
    localparam int unsigned STREAM_W       = PIX_PER_LANE * PIXEL_W;
    localparam int unsigned BYTES_PER_LANE = STREAM_W / 8;
    localparam int unsigned STREAM_TOP     = STREAM_W - 1;
    localparam int unsigned ADDR_W         = $clog2(FIFO_DEPTH);
    localparam int unsigned CNT_W          = $clog2(FIFO_DEPTH + 1);
    localparam int unsigned ROW_IDX_W      = (BYTES_PER_LANE <= 1) ? 1 : $clog2(BYTES_PER_LANE);
    localparam int unsigned SLOT_W         = (PIX_PER_LANE <= 1) ? 1 : $clog2(PIX_PER_LANE);
    localparam logic [ROW_IDX_W-1:0] ROW_LAST  = ROW_IDX_W'(BYTES_PER_LANE - 1);
    localparam logic [SLOT_W-1:0]    SLOT_LAST = SLOT_W'(PIX_PER_LANE - 1);
    localparam logic [2:0]           LEN_IDLE  = 3'd7;

    // Row FIFO
    logic [LANES*8-1:0] fifo_bytes [0:FIFO_DEPTH-1];
    logic [2:0]         fifo_len   [0:FIFO_DEPTH-1];
    logic [ADDR_W-1:0]  wr_ptr;
    logic [ADDR_W-1:0]  rd_ptr;
    logic [CNT_W-1:0]   count;
    logic               full;
    logic               empty;
    logic               fifo_wr;
    logic               fifo_rd;

    // Two group buffers: one being collected, one being output.
    logic [LANES*8-1:0] grp_rows [0:1][0:BYTES_PER_LANE-1];
    logic [2:0]         grp_lens [0:1][0:BYTES_PER_LANE-1];
    logic [1:0]         grp_ready;

    logic               wr_buf;
    logic               out_buf;
    logic               out_active;
    logic [ROW_IDX_W-1:0] row_cnt;
    logic [16:0]        line_byte_cnt;
    logic [SLOT_W-1:0]  slot;
    logic               overflow_r;

    logic [15:0]        this_len;
    logic [16:0]        total_next;
    logic               line_last;

    logic [STREAM_W-1:0] lane_stream [0:LANES-1];
    logic [2:0]          count_min;

    assign overflow    = overflow_r;
    assign full        = (count == CNT_W'(FIFO_DEPTH));
    assign empty       = (count == '0);
    assign this_len    = {13'd0, fifo_len[rd_ptr]};
    assign total_next  = line_byte_cnt + {1'b0, this_len};
    assign line_last   = (total_next >= {1'b0, line_bytes});
    assign fifo_rd     = !empty && !grp_ready[wr_buf];
    assign fifo_wr     = row_valid && (!full || fifo_rd);

    assign pixel_valid = out_active;
    assign pixel_count = count_min;

    // 每个 lane 的行字节按 MSB-first 拼接到当前输出组
    always_comb begin
        for (int unsigned l = 0; l < LANES; l++) begin
            lane_stream[l] = '0;
            for (int unsigned r = 0; r < BYTES_PER_LANE; r++) begin
                lane_stream[l][STREAM_TOP - 8 * r -: 8] =
                    grp_rows[out_buf][r][l*8 +: 8];
            end
        end
    end

    // 有效像素数取组内各数据行 row_len 的最小值（未使用行置 7）
    always_comb begin
        count_min = 3'(LANES);
        for (int unsigned r = 0; r < BYTES_PER_LANE; r++) begin
            if (grp_lens[out_buf][r] < count_min) begin
                count_min = grp_lens[out_buf][r];
            end
        end
    end

    // 当前拍输出 LANES 个像素：slot k 对应像素 k*LANES+l
    always_comb begin
        pixel = '0;
        for (int unsigned l = 0; l < LANES; l++) begin
            pixel[l*PIXEL_W +: PIXEL_W] =
                lane_stream[l][STREAM_TOP - slot*PIXEL_W -: PIXEL_W];
        end
    end

    // FIFO 写侧
    always_ff @(posedge clk) begin
        if (rst) begin
            wr_ptr     <= '0;
            overflow_r <= 1'b0;
        end else if (row_valid && full && !fifo_rd) begin
            overflow_r <= 1'b1;
        end else if (fifo_wr) begin
            fifo_bytes[wr_ptr] <= row_bytes;
            fifo_len[wr_ptr]   <= row_len;
            wr_ptr             <= wr_ptr + ADDR_W'(1);
        end
    end

    // FIFO 占用计数
    always_ff @(posedge clk) begin
        if (rst) begin
            count <= '0;
        end else if (fifo_wr && !fifo_rd) begin
            count <= count + CNT_W'(1);
        end else if (!fifo_wr && fifo_rd) begin
            count <= count - CNT_W'(1);
        end
    end

    // 采集 + 输出（共享组缓冲标志，单进程避免多驱动）
    always_ff @(posedge clk) begin
        if (rst || line_start) begin
            rd_ptr        <= '0;
            row_cnt       <= '0;
            line_byte_cnt <= 17'd0;
            wr_buf        <= 1'b0;
            out_buf       <= 1'b0;
            out_active    <= 1'b0;
            slot          <= '0;
            grp_ready     <= 2'b00;
            for (int unsigned b = 0; b < 2; b++) begin
                for (int unsigned r = 0; r < BYTES_PER_LANE; r++) begin
                    grp_rows[b][r] <= '0;
                    grp_lens[b][r] <= LEN_IDLE;
                end
            end
        end else begin
            // ---- output side ----
            if (out_active && (slot == SLOT_LAST)) begin
                out_active <= 1'b0;
                slot       <= '0;
                grp_ready[out_buf] <= 1'b0;
            end else if (out_active) begin
                slot <= slot + SLOT_W'(1);
            end

            if (!out_active) begin
                if (grp_ready[0]) begin
                    out_active <= 1'b1;
                    out_buf    <= 1'b0;
                    slot       <= '0;
                end else if (grp_ready[1]) begin
                    out_active <= 1'b1;
                    out_buf    <= 1'b1;
                    slot       <= '0;
                end
            end

            // ---- collector side ----
            if (fifo_rd) begin
                grp_rows[wr_buf][row_cnt] <= fifo_bytes[rd_ptr];
                grp_lens[wr_buf][row_cnt] <= fifo_len[rd_ptr];
                rd_ptr        <= rd_ptr + ADDR_W'(1);
                line_byte_cnt <= total_next;

                if ((row_cnt == ROW_LAST) || line_last) begin
                    grp_ready[wr_buf] <= 1'b1;
                    if (!grp_ready[!wr_buf] &&
                        !(out_active && (out_buf == !wr_buf))) begin
                        wr_buf        <= !wr_buf;
                        row_cnt       <= '0;
                        line_byte_cnt <= 17'd0;
                        for (int unsigned r = 0; r < BYTES_PER_LANE; r++) begin
                            grp_lens[!wr_buf][r] <= LEN_IDLE;
                        end
                    end
                end else begin
                    row_cnt <= row_cnt + ROW_IDX_W'(1);
                end
            end

            // Deferred buffer switch when the completed group could not be
            // handed off in the completion cycle.
            if (!fifo_rd && grp_ready[wr_buf] && !grp_ready[!wr_buf] &&
                !(out_active && (out_buf == !wr_buf))) begin
                wr_buf        <= !wr_buf;
                row_cnt       <= '0;
                line_byte_cnt <= 17'd0;
                for (int unsigned r = 0; r < BYTES_PER_LANE; r++) begin
                    grp_lens[!wr_buf][r] <= LEN_IDLE;
                end
            end
        end
    end

endmodule
