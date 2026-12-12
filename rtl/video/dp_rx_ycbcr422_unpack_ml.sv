`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rx_ycbcr422_unpack_ml
//   - YCbCr 4:2:2 多 lane 像素恢复，支持 8/10/12/16bpc
//   - 每 BYTES_PER_LANE 个数据行组成一个打包组，恢复每 lane 的 chunk 流
//   - 每个 chunk 含两个样本（Cb+Y 或 Cr+Y）；按像素对重组为 {Cb,Cr,Y}
//   - 每组输出 CHUNKS_PER_LANE 拍，每拍 LANES 个像素（光栅顺序）
//   - row_len 最小值按像素对向下取整，避免输出不完整色度对
// -----------------------------------------------------------------------------
module dp_rx_ycbcr422_unpack_ml #(
    parameter int unsigned LANES      = 4,
    parameter int unsigned BPC        = 8,
    parameter int unsigned FIFO_DEPTH = 32
) (
    input  logic                    clk,
    input  logic                    rst,

    input  logic [LANES*8-1:0]      row_bytes,
    input  logic [2:0]              row_len,
    input  logic                    row_valid,

    output logic                    pixel_valid,
    output logic [LANES*3*BPC-1:0]  pixel,
    output logic [2:0]              pixel_count
);

    localparam int unsigned PIXEL_W        = 3 * BPC;
    localparam int unsigned CHUNK_W        = 2 * BPC;
    localparam int unsigned CHUNKS_PER_LANE = ((BPC == 10) || (LANES == 1)) ? 2 : 1;
    localparam int unsigned GROUP_CHUNKS   = LANES * CHUNKS_PER_LANE;
    localparam int unsigned STREAM_W       = CHUNKS_PER_LANE * CHUNK_W;
    localparam int unsigned BYTES_PER_LANE = STREAM_W / 8;
    localparam int unsigned STREAM_TOP     = STREAM_W - 1;
    localparam int unsigned ADDR_W         = $clog2(FIFO_DEPTH);
    localparam int unsigned CNT_W          = $clog2(FIFO_DEPTH + 1);
    localparam int unsigned ROW_IDX_W      = (BYTES_PER_LANE <= 1) ? 1 : $clog2(BYTES_PER_LANE);
    localparam int unsigned SLOT_W         = (CHUNKS_PER_LANE <= 1) ? 1 : $clog2(CHUNKS_PER_LANE);
    localparam logic [ROW_IDX_W-1:0] ROW_LAST  = ROW_IDX_W'(BYTES_PER_LANE - 1);
    localparam logic [SLOT_W-1:0]    SLOT_LAST = SLOT_W'(CHUNKS_PER_LANE - 1);

    typedef enum logic [1:0] {
        ST_COLLECT,
        ST_EXTRACT,
        ST_OUT
    } state_t;

    state_t state_q;

    logic [LANES*8-1:0] fifo_bytes [0:FIFO_DEPTH-1];
    logic [2:0]         fifo_len   [0:FIFO_DEPTH-1];
    logic [ADDR_W-1:0]  wr_ptr;
    logic [ADDR_W-1:0]  rd_ptr;
    logic [CNT_W-1:0]   count;
    logic               full;
    logic               empty;
    logic               fifo_wr;
    logic               fifo_rd;

    logic [LANES*8-1:0]   grp_rows [0:BYTES_PER_LANE-1];
    logic [2:0]           grp_lens [0:BYTES_PER_LANE-1];
    logic [ROW_IDX_W-1:0] row_cnt;
    logic [SLOT_W-1:0]    slot;

    logic [STREAM_W-1:0] lane_stream [0:LANES-1];
    logic [CHUNK_W-1:0]  chunk_data  [0:GROUP_CHUNKS-1];
    logic [2:0]          min_len;
    logic [2:0]          valid_count;

    assign full    = (count == CNT_W'(FIFO_DEPTH));
    assign empty   = (count == '0);
    assign fifo_rd = (state_q == ST_COLLECT) && !empty;
    assign fifo_wr = row_valid && (!full || fifo_rd);

    assign pixel_valid = (state_q == ST_OUT) && (valid_count != 3'd0);
    assign pixel_count = valid_count;

    // 每个 lane 的字节流按 MSB-first 拼接
    always_comb begin
        for (int unsigned l = 0; l < LANES; l++) begin
            lane_stream[l] = '0;
            for (int unsigned r = 0; r < BYTES_PER_LANE; r++) begin
                lane_stream[l][STREAM_TOP - 8 * r -: 8] =
                    grp_rows[r][l*8 +: 8];
            end
        end
    end

    // 从各 lane 流中取回全局 chunk（chunk c 位于 lane c%LANES 的第 c/LANES 个）
    always_comb begin
        for (int unsigned l = 0; l < LANES; l++) begin
            for (int unsigned j = 0; j < CHUNKS_PER_LANE; j++) begin
                chunk_data[j * LANES + l] =
                    lane_stream[l][STREAM_TOP - j*CHUNK_W -: CHUNK_W];
            end
        end
    end

    // 行有效长度最小值；4:2:2 的像素对需要两个 lane 的 chunk 都有效
    always_comb begin
        min_len = 3'(LANES);
        for (int unsigned r = 0; r < BYTES_PER_LANE; r++) begin
            if (grp_lens[r] < min_len) begin
                min_len = grp_lens[r];
            end
        end
        if (LANES == 1) begin
            valid_count = min_len;
        end else begin
            valid_count = {min_len[2:1], 1'b0};
        end
    end

    // 当前拍输出 LANES 个像素；像素对共享 Cb/Cr
    always_comb begin
        int unsigned pix_idx;
        int unsigned pair_idx;
        logic [BPC-1:0] cb, cr, y;
        pixel = '0;
        for (int unsigned l = 0; l < LANES; l++) begin
            pix_idx  = slot * LANES + l;
            pair_idx = pix_idx / 2;
            cb = chunk_data[2*pair_idx][2*BPC-1 -: BPC];
            cr = chunk_data[2*pair_idx + 1][2*BPC-1 -: BPC];
            y  = chunk_data[pix_idx][BPC-1:0];
            pixel[l*PIXEL_W +: PIXEL_W] = {cb, cr, y};
        end
    end

    // FIFO 写侧
    always_ff @(posedge clk) begin
        if (rst) begin
            wr_ptr <= '0;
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

    // 读侧分组与输出状态机
    always_ff @(posedge clk) begin
        if (rst) begin
            state_q  <= ST_COLLECT;
            rd_ptr   <= '0;
            row_cnt  <= '0;
            slot     <= '0;
            for (int unsigned r = 0; r < BYTES_PER_LANE; r++) begin
                grp_rows[r] <= '0;
                grp_lens[r] <= 3'd0;
            end
        end else begin
            case (state_q)
                ST_COLLECT: begin
                    if (fifo_rd) begin
                        grp_rows[row_cnt] <= fifo_bytes[rd_ptr];
                        grp_lens[row_cnt] <= fifo_len[rd_ptr];
                        rd_ptr <= rd_ptr + ADDR_W'(1);
                        if (row_cnt == ROW_LAST) begin
                            row_cnt <= '0;
                            slot    <= '0;
                            state_q <= ST_EXTRACT;
                        end else begin
                            row_cnt <= row_cnt + ROW_IDX_W'(1);
                        end
                    end
                end

                ST_EXTRACT: begin
                    state_q <= ST_OUT;
                end

                ST_OUT: begin
                    if (slot == SLOT_LAST) begin
                        slot    <= '0;
                        state_q <= ST_COLLECT;
                    end else begin
                        slot <= slot + SLOT_W'(1);
                    end
                end

                default: state_q <= ST_COLLECT;
            endcase
        end
    end

endmodule
