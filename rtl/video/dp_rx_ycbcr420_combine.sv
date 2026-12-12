`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rx_ycbcr420_combine
//   - YCbCr 4:2:0 行缓存：偶行缓存 Cb、奇行缓存 Cr
//   - 偶行输出 {当前 Cb, 缓存 Cr, Y}；奇行输出 {缓存 Cb, 当前 Cr, Y}
//   - x/y 来自 RX 帧控制器；每行按 x 写入/读取对应位置
//   - 首行/首帧中缺失的色度分量输出 0（缓存初值）
// -----------------------------------------------------------------------------
module dp_rx_ycbcr420_combine #(
    parameter int unsigned LANES    = 4,
    parameter int unsigned BPC      = 8,
    parameter int unsigned H_ACTIVE = 1920
) (
    input  logic                    clk,
    input  logic                    rst,

    input  logic                    pix_valid,
    input  logic [15:0]             x,
    input  logic                    y_parity,
    input  logic [LANES*3*BPC-1:0]  pix_data,
    input  logic [2:0]              pix_count,

    output logic                    out_valid,
    output logic [LANES*3*BPC-1:0]  out_data,
    output logic [2:0]              out_count
);

    localparam int unsigned PIXEL_W = 3 * BPC;
    localparam int unsigned IDX_W   = (H_ACTIVE <= 1) ? 1 : $clog2(H_ACTIVE);

    logic [BPC-1:0] buf_cb [0:H_ACTIVE-1];
    logic [BPC-1:0] buf_cr [0:H_ACTIVE-1];

    logic even_line;

    assign out_valid = pix_valid;
    assign out_count = pix_count;
    assign even_line = ~y_parity;

    // 当前组各像素组合输出（组合读缓存，x 对齐）
    always_comb begin
        logic [15:0] idx_full;
        logic [IDX_W-1:0] idx;
        logic [BPC-1:0] cb_cur, cr_cur, y_cur, cb_buf, cr_buf;
        out_data = '0;
        for (int unsigned l = 0; l < LANES; l++) begin
            idx_full = x + 16'(l);
            idx      = IDX_W'(idx_full);
            cb_cur   = pix_data[l*PIXEL_W + 2*BPC +: BPC];
            cr_cur   = pix_data[l*PIXEL_W + BPC +: BPC];
            y_cur    = pix_data[l*PIXEL_W +: BPC];
            cb_buf   = (idx_full < 16'(H_ACTIVE)) ? buf_cb[idx] : BPC'(0);
            cr_buf   = (idx_full < 16'(H_ACTIVE)) ? buf_cr[idx] : BPC'(0);
            if (even_line) begin
                out_data[l*PIXEL_W +: PIXEL_W] = {cb_cur, cr_buf, y_cur};
            end else begin
                out_data[l*PIXEL_W +: PIXEL_W] = {cb_buf, cr_cur, y_cur};
            end
        end
    end

    // 行缓存：复位清空；有效像素按行奇偶写入 Cb/Cr 对应位置
    always_ff @(posedge clk) begin
        if (rst) begin
            for (int unsigned i = 0; i < H_ACTIVE; i++) begin
                buf_cb[i] <= BPC'(0);
                buf_cr[i] <= BPC'(0);
            end
        end else if (pix_valid) begin
            for (int unsigned l = 0; l < LANES; l++) begin
                if ((x + 16'(l)) < 16'(H_ACTIVE)) begin
                    if (even_line) begin
                        buf_cb[IDX_W'(x + 16'(l))] <=
                            pix_data[l*PIXEL_W + 2*BPC +: BPC];
                    end else begin
                        buf_cr[IDX_W'(x + 16'(l))] <=
                            pix_data[l*PIXEL_W + BPC +: BPC];
                    end
                end
            end
        end
    end

endmodule
