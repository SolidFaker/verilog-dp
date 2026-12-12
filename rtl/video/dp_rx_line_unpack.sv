`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rx_line_unpack
//   - 从 1-lane 8b/10b 符号行流中恢复视频字节流
//   - 识别 TU 结构：FS 后丢弃填充，FE 后恢复；BS/BF/BF/BS 序列结束一行
//   - 按 line_bytes 截断最后一个数据行的零填充
//   - 当前仅支持 LANES=1；多 lane 版本在后续扩展
// -----------------------------------------------------------------------------
module dp_rx_line_unpack #(
    parameter int unsigned LANES = 1
) (
    input  logic        clk,
    input  logic        rst,

    input  logic [15:0] line_bytes,
    input  logic [LANES*8-1:0] sym,
    input  logic [LANES-1:0]   k,
    input  logic               row_valid,

    output logic        byte_valid,
    output logic [7:0]  byte_data,
    output logic        line_done
);

    import dp_kcodes_pkg::*;

    logic [15:0] byte_cnt;
    logic        skip_fill;
    logic [2:0]  bs_cnt;
    logic        line_done_r;

    assign line_done = line_done_r;
    assign byte_valid = row_valid && (k[0] == 1'b0) &&
                        !skip_fill && (bs_cnt == 3'd0) &&
                        (byte_cnt < line_bytes);
    assign byte_data = sym[7:0];

    always_ff @(posedge clk) begin
        if (rst) begin
            byte_cnt    <= 16'd0;
            skip_fill   <= 1'b0;
            bs_cnt      <= 3'd0;
            line_done_r <= 1'b0;
        end else begin
            line_done_r <= 1'b0;

            if (row_valid) begin
                if (byte_valid) begin
                    byte_cnt <= byte_cnt + 16'd1;
                end

                if (k[0] == 1'b1) begin
                    if (sym[7:0] == DP_CTRL_FS) begin
                        skip_fill <= 1'b1;
                    end else if (sym[7:0] == DP_CTRL_FE) begin
                        skip_fill <= 1'b0;
                    end else if (sym[7:0] == DP_CTRL_BS) begin
                        if (bs_cnt == 3'd3) begin
                            bs_cnt      <= 3'd0;
                            skip_fill   <= 1'b0;
                            byte_cnt    <= 16'd0;
                            line_done_r <= 1'b1;
                        end else begin
                            bs_cnt <= bs_cnt + 3'd1;
                        end
                    end else if (sym[7:0] == DP_CTRL_BF) begin
                        if (bs_cnt != 3'd0) begin
                            if (bs_cnt == 3'd3) begin
                                bs_cnt      <= 3'd0;
                                skip_fill   <= 1'b0;
                                byte_cnt    <= 16'd0;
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
