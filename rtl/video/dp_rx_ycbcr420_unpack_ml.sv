`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rx_ycbcr420_unpack_ml
//   - YCbCr 4:2:0 多 lane 解包，支持 8/10/12bpc
//   - 每 PAIRS_PER_LANE 个 pair-word 组成一组；每个 pair-word 恢复 Y_odd、
//     Y_even 与一个色度分量（偶行 Cb / 奇行 Cr）
//   - 每 group 输出 2*PAIRS_PER_LANE 拍，每拍 LANES 个像素（光栅顺序）
//   - 未传输的色度分量置 0，由下游行缓存与相邻行组合
// -----------------------------------------------------------------------------
module dp_rx_ycbcr420_unpack_ml #(
    parameter int unsigned LANES      = 4,
    parameter int unsigned BPC        = 8,
    parameter int unsigned FIFO_DEPTH = 32
) (
    input  logic                    clk,
    input  logic                    rst,
    input  logic                    line_parity,

    input  logic [LANES*8-1:0]      row_bytes,
    input  logic [2:0]              row_len,
    input  logic                    row_valid,

    output logic                    pixel_valid,
    output logic [LANES*3*BPC-1:0]  pixel,
    output logic [2:0]              pixel_count
);

    localparam int unsigned PIXEL_W        = 3 * BPC;
    localparam int unsigned PAIRS_PER_LANE = dp_color_pkg::pix_per_lane(BPC);
    localparam int unsigned GROUP_PAIRS    = LANES * PAIRS_PER_LANE;
    localparam int unsigned PAIR_W         = 3 * BPC;
    localparam int unsigned STREAM_W       = PAIRS_PER_LANE * PAIR_W;
    localparam int unsigned BYTES_PER_LANE = STREAM_W / 8;
    localparam int unsigned STREAM_TOP     = STREAM_W - 1;
    localparam int unsigned ADDR_W         = $clog2(FIFO_DEPTH);
    localparam int unsigned CNT_W          = $clog2(FIFO_DEPTH + 1);
    localparam int unsigned ROW_IDX_W      = (BYTES_PER_LANE <= 1) ? 1 : $clog2(BYTES_PER_LANE);
    localparam int unsigned SLOT_W         = (2*PAIRS_PER_LANE <= 1) ? 1 : $clog2(2*PAIRS_PER_LANE);
    localparam int unsigned PAIR_IDX_W     = (GROUP_PAIRS <= 1) ? 1 : $clog2(GROUP_PAIRS);
    localparam logic [ROW_IDX_W-1:0] ROW_LAST  = ROW_IDX_W'(BYTES_PER_LANE - 1);
    localparam logic [SLOT_W-1:0]    SLOT_LAST = SLOT_W'(2*PAIRS_PER_LANE - 1);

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
    logic [PAIR_W-1:0]   pair_word   [0:GROUP_PAIRS-1];
    logic [2:0]          count_min;

    assign full    = (count == CNT_W'(FIFO_DEPTH));
    assign empty   = (count == '0);
    assign fifo_rd = (state_q == ST_COLLECT) && !empty;
    assign fifo_wr = row_valid && (!full || fifo_rd);

    assign pixel_valid = (state_q == ST_OUT);
    assign pixel_count = count_min;

    always_comb begin
        for (int unsigned l = 0; l < LANES; l++) begin
            lane_stream[l] = '0;
            for (int unsigned r = 0; r < BYTES_PER_LANE; r++) begin
                lane_stream[l][STREAM_TOP - 8 * r -: 8] =
                    grp_rows[r][l*8 +: 8];
            end
        end
        for (int unsigned l = 0; l < LANES; l++) begin
            for (int unsigned k = 0; k < PAIRS_PER_LANE; k++) begin
                pair_word[k * LANES + l] =
                    lane_stream[l][STREAM_TOP - k*PAIR_W -: PAIR_W];
            end
        end
    end

    always_comb begin
        count_min = 3'(LANES);
        for (int unsigned r = 0; r < BYTES_PER_LANE; r++) begin
            if (grp_lens[r] < count_min) begin
                count_min = grp_lens[r];
            end
        end
    end

    always_comb begin
        int unsigned g;
        logic [PAIR_IDX_W-1:0] pair;
        logic [PAIR_W-1:0] w;
        logic [BPC-1:0] y, c;
        pixel = '0;
        for (int unsigned l = 0; l < LANES; l++) begin
            g    = (int'(slot) / 2) * (2*LANES) +
                   (int'(slot) % 2) * LANES + l;
            pair = PAIR_IDX_W'(g / 2);
            w    = pair_word[pair];
            y    = (g % 2 == 0) ? w[2*BPC-1 -: BPC] : w[3*BPC-1 -: BPC];
            c    = w[BPC-1:0];
            if (line_parity) begin
                pixel[l*PIXEL_W +: PIXEL_W] = {BPC'(0), c, y};
            end else begin
                pixel[l*PIXEL_W +: PIXEL_W] = {c, BPC'(0), y};
            end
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
