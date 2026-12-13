`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_pixel_pack
//   - RGB/YCbCr 4:4:4 像素到 DP 打包字节流，支持 8/10/12/16bpc
//   - 每个 lane 的比特流按分量顺序 R,G,B（YCbCr 4:4:4 为 Cr,Y,Cb）
//     串联，分量 MSB 先发送；字节按 MSB-first 填装
//   - 一组包含 LANES * PIX_PER_LANE 个像素，输出
//     BYTES_PER_LANE 行、每行 LANES 字节（lane0..laneN 顺序）
//   - 与 DP 2.0 Table 2-11..2-19 的 1/2/4 lane 映射一致
//   - 输出为单字节流；上游需按 pixel_ready 节流
// -----------------------------------------------------------------------------
module dp_tx_pixel_pack #(
    parameter int unsigned LANES = 1,
    parameter int unsigned BPC   = 8,
    parameter int unsigned PPC   = 1
) (
    input  logic              clk,
    input  logic              rst,

    input  logic              pixel_valid,
    output logic              pixel_ready,
    input  logic [PPC*48-1:0] pixel,    // up to PPC pixels, pixel 0 in LSBs
    input  logic [2:0]        pixel_count,

    // One row of LANES bytes per cycle (BYTES_PER_LANE cycles per group).
    output logic              out_valid,
    output logic [LANES*8-1:0] out_data,
    input  logic              out_ready
);

    localparam int unsigned PIXEL_W        = 3 * BPC;
    localparam int unsigned PIX_PER_LANE   = dp_color_pkg::pix_per_lane(BPC);
    localparam int unsigned GROUP_PIX      = LANES * PIX_PER_LANE;
    localparam int unsigned STREAM_W       = PIX_PER_LANE * PIXEL_W;
    localparam int unsigned BYTES_PER_LANE = STREAM_W / 8;
    localparam int unsigned GRP_BYTES      = LANES * BYTES_PER_LANE;
    localparam int unsigned PIX_IDX_W      = (GROUP_PIX <= 1) ? 1 : $clog2(GROUP_PIX);
    localparam int unsigned OUT_IDX_W      = (BYTES_PER_LANE <= 1) ? 1 : $clog2(BYTES_PER_LANE);
    localparam logic [PIX_IDX_W-1:0] PIX_LAST = PIX_IDX_W'(GROUP_PIX - 1);
    localparam logic [OUT_IDX_W-1:0] OUT_LAST = OUT_IDX_W'(BYTES_PER_LANE - 1);
    localparam int unsigned STREAM_TOP     = STREAM_W - 1;

    logic [PIXEL_W-1:0] pix_buf  [0:GROUP_PIX-1];
    logic [STREAM_W-1:0] lane_stream [0:LANES-1];
    logic [7:0]         grp_bytes [0:GRP_BYTES-1];
    logic [GRP_BYTES*8-1:0] grp_packed;
    logic [PIX_IDX_W-1:0] pix_cnt;
    logic [OUT_IDX_W-1:0] out_idx;
    logic               out_valid_r;

    assign pixel_ready = !out_valid_r;
    assign out_valid   = out_valid_r;
    always_comb begin
        for (int unsigned i = 0; i < GRP_BYTES; i++) begin
            grp_packed[i*8 +: 8] = grp_bytes[i];
        end
    end
    assign out_data    = grp_packed[out_idx*LANES*8 +: LANES*8];

    // 每个 lane 的比特流：slot0（该 lane 的第一个像素）位于最高位
    always_comb begin
        for (int unsigned l = 0; l < LANES; l++) begin
            lane_stream[l] = '0;
            for (int unsigned k = 0; k < PIX_PER_LANE; k++) begin
                lane_stream[l][(PIX_PER_LANE - 1 - k) * PIXEL_W +: PIXEL_W] =
                    pix_buf[k * LANES + l];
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
                for (int unsigned i = 0; i < PPC; i++) begin
                    int unsigned idx;
                    idx = pix_cnt + i;
                    if (i < pixel_count) begin
                        for (int unsigned r = 0; r < PPC + 1; r++) begin
                            if (idx >= GROUP_PIX) idx = idx - GROUP_PIX;
                        end
                        pix_buf[idx[PIX_IDX_W-1:0]] <= pixel[i*48 +: PIXEL_W];
                    end
                end
                if ((pix_cnt + pixel_count) >= GROUP_PIX) begin
                    pix_cnt     <= '0;
                    out_idx     <= '0;
                    out_valid_r <= 1'b1;
                end else begin
                    pix_cnt <= pix_cnt + pixel_count;
                end
            end
        end
    end

endmodule
