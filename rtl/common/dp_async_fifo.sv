`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_async_fifo
//   - 双时钟异步 FIFO（Cummings 风格 gray 指针同步）
//   - 读侧 show-ahead：rd_data 组合来自 mem[rd_ptr]，empty 有效时数据无效
//   - 深度 = 2^ADDR_W；wrst/rrst 为各域复位（本工程均接系统 rst）
//   - level 为读域看到的已用条目数（gray->binary 后相减）
// -----------------------------------------------------------------------------
module dp_async_fifo #(
    parameter int unsigned WIDTH  = 24,
    parameter int unsigned ADDR_W = 12
) (
    // Write domain
    input  logic              wclk,
    input  logic              wrst,
    input  logic              wr_en,
    input  logic [WIDTH-1:0]  wr_data,
    output logic              full,
    output logic              overflow,   // sticky write-when-full

    // Read domain
    input  logic              rclk,
    input  logic              rrst,
    input  logic              rd_en,
    output logic [WIDTH-1:0]  rd_data,
    output logic              empty,
    output logic [ADDR_W:0]   level
);

    localparam int unsigned DEPTH = (1 << ADDR_W);

    initial begin
        if (ADDR_W < 2)
            $error("dp_async_fifo: ADDR_W must be >= 2");
    end

    logic [WIDTH-1:0] mem [0:DEPTH-1];

    logic [ADDR_W:0] wr_bin, wr_gray, wr_bin_next, wr_gray_next;
    logic [ADDR_W:0] rd_bin, rd_gray, rd_bin_next, rd_gray_next;

    // Write-domain synchronizers for the read pointer
    logic [ADDR_W:0] rd_gray_w1, rd_gray_w2;
    // Read-domain synchronizers for the write pointer
    logic [ADDR_W:0] wr_gray_r1, wr_gray_r2;

    logic overflow_r;

    function automatic logic [ADDR_W:0] bin2gray(input logic [ADDR_W:0] b);
        return b ^ (b >> 1);
    endfunction

    function automatic logic [ADDR_W:0] gray2bin(input logic [ADDR_W:0] g);
        logic [ADDR_W:0] b;
        b = g;
        for (int unsigned i = 1; i <= ADDR_W; i++) begin
            b = b ^ (g >> i);
        end
        return b;
    endfunction

    // -------------------------------------------------------------------------
    // Write side
    // -------------------------------------------------------------------------
    assign wr_bin_next  = wr_bin + 1'b1;
    assign wr_gray_next = bin2gray(wr_bin_next);

    always_ff @(posedge wclk or posedge wrst) begin
        if (wrst) begin
            wr_bin  <= '0;
            wr_gray <= '0;
            overflow_r <= 1'b0;
        end else begin
            if (wr_en && !full) begin
                wr_bin  <= wr_bin_next;
                wr_gray <= wr_gray_next;
            end
            if (wr_en && full)
                overflow_r <= 1'b1;
        end
    end

    always_ff @(posedge wclk or posedge wrst) begin
        if (wrst) begin
            rd_gray_w1 <= '0;
            rd_gray_w2 <= '0;
        end else begin
            rd_gray_w1 <= rd_gray;
            rd_gray_w2 <= rd_gray_w1;
        end
    end

    always_ff @(posedge wclk) begin
        if (wr_en && !full)
            mem[wr_bin[ADDR_W-1:0]] <= wr_data;
    end

    assign full     = (wr_gray_next ==
                       {~rd_gray_w2[ADDR_W:ADDR_W-1], rd_gray_w2[ADDR_W-2:0]});
    assign overflow = overflow_r;

    // -------------------------------------------------------------------------
    // Read side
    // -------------------------------------------------------------------------
    assign empty    = (rd_gray == wr_gray_r2);
    assign rd_data  = mem[rd_bin[ADDR_W-1:0]];

    assign rd_bin_next  = rd_bin + 1'b1;
    assign rd_gray_next = bin2gray(rd_bin_next);

    always_ff @(posedge rclk or posedge rrst) begin
        if (rrst) begin
            rd_bin  <= '0;
            rd_gray <= '0;
        end else begin
            if (rd_en && !empty) begin
                rd_bin  <= rd_bin_next;
                rd_gray <= rd_gray_next;
            end
        end
    end

    always_ff @(posedge rclk or posedge rrst) begin
        if (rrst) begin
            wr_gray_r1 <= '0;
            wr_gray_r2 <= '0;
        end else begin
            wr_gray_r1 <= wr_gray;
            wr_gray_r2 <= wr_gray_r1;
        end
    end

    assign level = gray2bin(wr_gray_r2) - rd_bin;

endmodule
