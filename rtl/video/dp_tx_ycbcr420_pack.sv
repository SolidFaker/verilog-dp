`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_ycbcr420_pack
//   - YCbCr 4:2:0 像素到 DP 打包字节流，支持 8/10/12bpc、1/2/4 lane
//   - 输入像素为 {Cb, Cr, Y}；偶数 x 的色度代表 2x2 块
//   - line_parity=0（偶行）发送 Cb，line_parity=1（奇行）发送 Cr
//   - 每个像素对产生样本 [Y_odd, Y_even, C]，按 lane 轮转并 MSB-first 打包
//   - 与 DP 2.0 Table 2-35..2-52 的偶/奇行映射一致
// -----------------------------------------------------------------------------
module dp_tx_ycbcr420_pack #(
    parameter int unsigned LANES = 4,
    parameter int unsigned BPC   = 8
) (
    input  logic              clk,
    input  logic              rst,
    input  logic              line_parity,

    input  logic              pixel_valid,
    output logic              pixel_ready,
    input  logic [3*BPC-1:0]  pixel,       // {Cb, Cr, Y}

    output logic              out_valid,
    output logic [7:0]        out_byte,
    input  logic              out_ready
);

    localparam int unsigned PIXEL_W        = 3 * BPC;
    localparam int unsigned PAIRS_PER_LANE = dp_color_pkg::pix_per_lane(BPC);
    localparam int unsigned GROUP_PAIRS    = LANES * PAIRS_PER_LANE;
    localparam int unsigned GROUP_PIX      = 2 * GROUP_PAIRS;
    localparam int unsigned PAIR_W         = 3 * BPC;
    localparam int unsigned STREAM_W       = PAIRS_PER_LANE * PAIR_W;
    localparam int unsigned BYTES_PER_LANE = STREAM_W / 8;
    localparam int unsigned GRP_BYTES      = LANES * BYTES_PER_LANE;
    localparam int unsigned STREAM_TOP     = STREAM_W - 1;
    localparam int unsigned PIX_IDX_W      = (GROUP_PIX <= 1) ? 1 : $clog2(GROUP_PIX);
    localparam int unsigned OUT_IDX_W      = (GRP_BYTES <= 1) ? 1 : $clog2(GRP_BYTES);
    localparam logic [PIX_IDX_W-1:0] PIX_LAST = PIX_IDX_W'(GROUP_PIX - 1);
    localparam logic [OUT_IDX_W-1:0] OUT_LAST = OUT_IDX_W'(GRP_BYTES - 1);

    logic [PIXEL_W-1:0]  pix_buf     [0:GROUP_PIX-1];
    logic [PAIR_W-1:0]   pair_word   [0:GROUP_PAIRS-1];
    logic [STREAM_W-1:0] lane_stream [0:LANES-1];
    logic [7:0]          grp_bytes   [0:GRP_BYTES-1];
    logic [PIX_IDX_W-1:0] pix_cnt;
    logic [OUT_IDX_W-1:0] out_idx;
    logic                out_valid_r;

    assign pixel_ready = !out_valid_r;
    assign out_valid   = out_valid_r;
    assign out_byte    = grp_bytes[out_idx];

    // 像素对 -> [Y_odd, Y_even, C]；色度取偶数像素，按行奇偶选 Cb/Cr
    always_comb begin
        for (int unsigned p = 0; p < GROUP_PAIRS; p++) begin
            if (line_parity) begin
                pair_word[p] = {pix_buf[2*p+1][BPC-1:0],
                                pix_buf[2*p][BPC-1:0],
                                pix_buf[2*p][2*BPC-1 -: BPC]};
            end else begin
                pair_word[p] = {pix_buf[2*p+1][BPC-1:0],
                                pix_buf[2*p][BPC-1:0],
                                pix_buf[2*p][3*BPC-1 -: BPC]};
            end
        end
    end

    always_comb begin
        for (int unsigned l = 0; l < LANES; l++) begin
            lane_stream[l] = '0;
            for (int unsigned k = 0; k < PAIRS_PER_LANE; k++) begin
                lane_stream[l][(PAIRS_PER_LANE - 1 - k) * PAIR_W +: PAIR_W] =
                    pair_word[k * LANES + l];
            end
        end
    end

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
