`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_ycbcr422_pack
//   - YCbCr 4:2:2 像素到 DP 打包字节流，支持 8/10/12/16bpc
//   - 输入每个像素为 {Cb, Cr, Y}；同属一个像素对的 Cb/Cr 应相同，
//     打包器使用偶数像素的色度（4:2:2 子采样）
//   - 样本流顺序：Cb0,Y0,Cr0,Y1,Cb2,Y2,Cr2,Y3,...
//     每 2 个样本为一个 chunk，chunk 按 c mod LANES 分配 lane
//   - 每 lane 累积 CHUNKS_PER_LANE 个 chunk 后按 MSB-first 输出整字节
//   - 与 DP 2.0 Table 2-23..2-31 的 1/2/4 lane 映射一致
// -----------------------------------------------------------------------------
module dp_tx_ycbcr422_pack #(
    parameter int unsigned LANES = 1,
    parameter int unsigned BPC   = 8
) (
    input  logic              clk,
    input  logic              rst,

    input  logic              pixel_valid,
    output logic              pixel_ready,
    input  logic [3*BPC-1:0]  pixel,       // {Cb[BPC-1:0], Cr[BPC-1:0], Y[BPC-1:0]}

    output logic              out_valid,
    output logic [7:0]        out_byte,
    input  logic              out_ready
);

    localparam int unsigned PIXEL_W        = 3 * BPC;
    localparam int unsigned CHUNK_W        = 2 * BPC;
    // 使每 lane 的 chunk 比特数为整字节；同时保证每组 chunk 数为偶数
    // （凑成完整像素对）。10bpc 需要 2 个 chunk；1 lane 始终需要 2 个。
    localparam int unsigned CHUNKS_PER_LANE = ((BPC == 10) || (LANES == 1)) ? 2 : 1;
    localparam int unsigned GROUP_CHUNKS   = LANES * CHUNKS_PER_LANE;
    localparam int unsigned GROUP_PIX      = GROUP_CHUNKS;
    localparam int unsigned STREAM_W       = CHUNKS_PER_LANE * CHUNK_W;
    localparam int unsigned BYTES_PER_LANE = STREAM_W / 8;
    localparam int unsigned GRP_BYTES      = LANES * BYTES_PER_LANE;
    localparam int unsigned STREAM_TOP     = STREAM_W - 1;
    localparam int unsigned PIX_IDX_W      = (GROUP_PIX <= 1) ? 1 : $clog2(GROUP_PIX);
    localparam int unsigned OUT_IDX_W      = (GRP_BYTES <= 1) ? 1 : $clog2(GRP_BYTES);
    localparam logic [PIX_IDX_W-1:0] PIX_LAST = PIX_IDX_W'(GROUP_PIX - 1);
    localparam logic [OUT_IDX_W-1:0] OUT_LAST = OUT_IDX_W'(GRP_BYTES - 1);

    logic [PIXEL_W-1:0]  pix_buf     [0:GROUP_PIX-1];
    logic [CHUNK_W-1:0]  chunk_data  [0:GROUP_CHUNKS-1];
    logic [STREAM_W-1:0] lane_stream [0:LANES-1];
    logic [7:0]          grp_bytes   [0:GRP_BYTES-1];
    logic [PIX_IDX_W-1:0] pix_cnt;
    logic [OUT_IDX_W-1:0] out_idx;
    logic                out_valid_r;

    assign pixel_ready = !out_valid_r;
    assign out_valid   = out_valid_r;
    assign out_byte    = grp_bytes[out_idx];

    // chunk：偶数像素取 Cb+Y，奇数像素取前一个像素的 Cr + 当前 Y
    always_comb begin
        for (int unsigned i = 0; i < GROUP_CHUNKS; i++) begin
            if ((i % 2) == 0) begin
                chunk_data[i] = {pix_buf[i][3*BPC-1 -: BPC],
                                 pix_buf[i][BPC-1:0]};
            end else begin
                chunk_data[i] = {pix_buf[i-1][2*BPC-1 -: BPC],
                                 pix_buf[i][BPC-1:0]};
            end
        end
    end

    // 每个 lane 的 chunk 按时间顺序拼接，最早的在最高位
    always_comb begin
        for (int unsigned l = 0; l < LANES; l++) begin
            lane_stream[l] = '0;
            for (int unsigned j = 0; j < CHUNKS_PER_LANE; j++) begin
                lane_stream[l][(CHUNKS_PER_LANE - 1 - j) * CHUNK_W +: CHUNK_W] =
                    chunk_data[j * LANES + l];
            end
        end
    end

    // 按行输出：第 r 行依次为 lane0..laneN 的第 r 个字节
    always_comb begin
        for (int unsigned i = 0; i < GRP_BYTES; i++) begin
            grp_bytes[i] = 8'h00;
        end
        for (int unsigned r = 0; r < BYTES_PER_LANE; r++) begin
            for (int unsigned l = 0; l < LANES; l++) begin
                grp_bytes[r * LANES + l] =
                    lane_stream[l][STREAM_TOP - 8 * r -: 8];
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            pix_cnt     <= '0;
            out_idx     <= '0;
            out_valid_r <= 1'b0;
            for (int unsigned i = 0; i < GROUP_PIX; i++) begin
                pix_buf[i] <= '0;
            end
        end else begin
            if (out_valid_r && out_ready) begin
                if (out_idx == OUT_LAST) begin
                    out_idx     <= '0;
                    out_valid_r <= 1'b0;
                    pix_cnt     <= '0;
                end else begin
                    out_idx <= out_idx + OUT_IDX_W'(1);
                end
            end

            if (!out_valid_r && pixel_valid && pixel_ready) begin
                pix_buf[pix_cnt] <= pixel;
                if (pix_cnt == PIX_LAST) begin
                    pix_cnt     <= '0;
                    out_idx     <= '0;
                    out_valid_r <= 1'b1;
                end else begin
                    pix_cnt <= pix_cnt + PIX_IDX_W'(1);
                end
            end
        end
    end

endmodule
