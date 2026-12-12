`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rx_pixel_unpack
//   - 把 DP 打包字节流恢复为 RGB 4:4:4 8bpc 像素
//   - 输入字节顺序：每组 LANES 个像素的 R0..R(N-1), G0..G(N-1), B0..B(N-1)
//   - 内部小 FIFO 吸收输入突发；每组凑齐 3*LANES 字节后输出 LANES 个像素
// -----------------------------------------------------------------------------
module dp_rx_pixel_unpack #(
    parameter int unsigned LANES = 1
) (
    input  logic        clk,
    input  logic        rst,

    input  logic        byte_valid,
    input  logic [7:0]  byte_data,
    output logic        byte_ready,

    output logic        pixel_valid,
    output logic [23:0] pixel
);

    localparam int unsigned GRP_BYTES = 3 * LANES;
    localparam int unsigned FIFO_DEPTH = 16;
    localparam int unsigned LANES_X2_I = 2 * LANES;
    localparam logic [3:0]  GRP_LAST  = GRP_BYTES[3:0] - 4'd1;
    localparam logic [3:0]  LANES_M1  = LANES[3:0] - 4'd1;
    localparam logic [3:0]  L_OFF     = LANES[3:0];
    localparam logic [3:0]  L2_OFF    = LANES_X2_I[3:0];

    logic [7:0]  fifo [0:FIFO_DEPTH-1];
    logic [3:0]  wr_ptr;
    logic [3:0]  rd_ptr;
    logic [3:0]  wr_ptr_p1;
    logic        fifo_full;
    logic        fifo_empty;
    logic [7:0]  fifo_data;

    logic [7:0]  grp_bytes [0:11];
    logic [3:0]  byte_cnt;
    logic [3:0]  out_idx;
    logic        group_ready;

    assign wr_ptr_p1   = wr_ptr + 4'd1;
    assign fifo_full   = (wr_ptr_p1 == rd_ptr);
    assign fifo_empty  = (wr_ptr == rd_ptr);
    assign fifo_data   = fifo[rd_ptr];
    assign byte_ready  = !fifo_full;

    assign pixel_valid = group_ready;
    assign pixel       = {grp_bytes[out_idx],
                          grp_bytes[L_OFF + out_idx],
                          grp_bytes[L2_OFF + out_idx]};

    logic fifo_rd;
    assign fifo_rd = !fifo_empty && !group_ready;

    always_ff @(posedge clk) begin
        if (rst) begin
            wr_ptr      <= 4'd0;
            rd_ptr      <= 4'd0;
            byte_cnt    <= 4'd0;
            out_idx     <= 4'd0;
            group_ready <= 1'b0;
            for (int unsigned i = 0; i < 12; i++) begin
                grp_bytes[i] <= 8'h00;
            end
        end else begin
            if (byte_valid && byte_ready) begin
                fifo[wr_ptr] <= byte_data;
                wr_ptr <= wr_ptr + 4'd1;
            end

            if (fifo_rd) begin
                grp_bytes[byte_cnt] <= fifo_data;
                rd_ptr <= rd_ptr + 4'd1;

                if (byte_cnt == GRP_LAST) begin
                    byte_cnt    <= 4'd0;
                    out_idx     <= 4'd0;
                    group_ready <= 1'b1;
                end else begin
                    byte_cnt <= byte_cnt + 4'd1;
                end
            end

            if (group_ready) begin
                if (out_idx == LANES_M1) begin
                    group_ready <= 1'b0;
                    out_idx     <= 4'd0;
                end else begin
                    out_idx <= out_idx + 4'd1;
                end
            end
        end
    end

endmodule
