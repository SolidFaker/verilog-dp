`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rx_line_unpack_ml
//   - 多 lane 行流解析：输入已 deskew 的 LANES 行符号，输出去掉 FS/FE/填充
//     后的数据行（每行最多 LANES 字节）
//   - row_len 给出本行有效字节数（最后一行可能不足 LANES）
//   - BS/BF/BF/BS 序列结束一行；随后进入 HBlank 抑制，直到 BE 行
//     （逐行 HBlank 的 VB-ID/Mvid/Maud/dummy 不得计入像素）
//   - line_start 可强制重同步
// -----------------------------------------------------------------------------
module dp_rx_line_unpack_ml #(
    parameter int unsigned LANES = 4
) (
    input  logic                    clk,
    input  logic                    rst,
    input  logic                    line_start,

    input  logic [15:0]             line_bytes,
    input  logic [LANES*8-1:0]      sym,
    input  logic [LANES-1:0]        k,
    input  logic                    row_valid,

    output logic [LANES*8-1:0]      row_bytes,
    output logic [2:0]              row_len,
    output logic                    row_bytes_valid,
    output logic                    line_done,
    output logic                    hblank_end
);

    import dp_kcodes_pkg::*;

    logic [15:0] byte_cnt;
    logic        skip_fill;
    logic [2:0]  bs_cnt;
    logic        line_done_r;
    logic        k_all;
    logic [15:0] rem;
    logic        data_row;
    logic        in_hblank;

    assign k_all = &k;
    assign rem   = line_bytes - byte_cnt;
    assign row_len = (rem >= LANES[15:0]) ? LANES[2:0] : rem[2:0];
    assign data_row = row_valid && !k_all && !skip_fill && !in_hblank &&
                      (bs_cnt == 3'd0) && (byte_cnt < line_bytes);
    assign row_bytes = sym;
    assign row_bytes_valid = data_row;
    assign line_done = line_done_r;
    // Combinational, aligned with the BE row itself (the HBlank parser starts
    // on the row after it).
    assign hblank_end = row_valid && in_hblank && k_all &&
                        (sym[7:0] == DP_CTRL_BE);

    always_ff @(posedge clk) begin
        if (rst) begin
            byte_cnt    <= 16'd0;
            skip_fill   <= 1'b0;
            bs_cnt      <= 3'd0;
            line_done_r <= 1'b0;
            in_hblank   <= 1'b0;
        end else begin
            line_done_r <= 1'b0;

            if (line_start) begin
                byte_cnt  <= 16'd0;
                skip_fill <= 1'b0;
                bs_cnt    <= 3'd0;
                in_hblank <= 1'b0;
            end else if (row_valid) begin
                if (in_hblank && k_all && (sym[7:0] == DP_CTRL_BE)) begin
                    in_hblank <= 1'b0;
                    byte_cnt  <= 16'd0;
                    skip_fill <= 1'b0;
                    bs_cnt    <= 3'd0;
                end
                if (data_row) begin
                    byte_cnt <= byte_cnt + {13'd0, row_len};
                end

                if (k_all) begin
                    if (sym[7:0] == DP_CTRL_FS) begin
                        skip_fill <= 1'b1;
                    end else if (sym[7:0] == DP_CTRL_FE) begin
                        skip_fill <= 1'b0;
                    end else if (sym[7:0] == DP_CTRL_BS) begin
                        if (bs_cnt == 3'd3) begin
                            bs_cnt      <= 3'd0;
                            skip_fill   <= 1'b0;
                            byte_cnt    <= 16'd0;
                            in_hblank   <= 1'b1;
                            line_done_r <= 1'b1;
                        end else begin
                            bs_cnt <= bs_cnt + 3'd1;
                        end
                    end else if (sym[7:0] == DP_CTRL_SR) begin
                        // SR/BF/BF/SR is a line boundary only inside an active
                        // line (byte_cnt != 0 or already counting).  The
                        // frame-start SR sequence arrives when the parser has
                        // just been reset and must not produce a line_done.
                        if ((byte_cnt != 16'd0) || (bs_cnt != 3'd0)) begin
                            if (bs_cnt == 3'd3) begin
                                bs_cnt      <= 3'd0;
                                skip_fill   <= 1'b0;
                                byte_cnt    <= 16'd0;
                                in_hblank   <= 1'b1;
                                line_done_r <= 1'b1;
                            end else begin
                                bs_cnt <= bs_cnt + 3'd1;
                            end
                        end
                    end else if (sym[7:0] == DP_CTRL_BF) begin
                        if (bs_cnt != 3'd0) begin
                            if (bs_cnt == 3'd3) begin
                                bs_cnt      <= 3'd0;
                                skip_fill   <= 1'b0;
                                byte_cnt    <= 16'd0;
                                in_hblank   <= 1'b1;
                                line_done_r <= 1'b1;
                            end else begin
                                bs_cnt <= bs_cnt + 3'd1;
                            end
                        end
                    end
                end
            end
        end
    end

endmodule
