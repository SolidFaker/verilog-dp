`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_fifo
//   - 通用同步 FIFO（单时钟）
//   - 组合读数据（show-ahead）；full/empty/level
//   - 同时读写时 level 保持不变
// -----------------------------------------------------------------------------
module dp_fifo #(
    parameter int unsigned WIDTH = 8,
    parameter int unsigned DEPTH = 16
) (
    input  logic             clk,
    input  logic             rst,

    input  logic             wr_en,
    input  logic [WIDTH-1:0] wr_data,
    output logic             full,

    input  logic             rd_en,
    output logic [WIDTH-1:0] rd_data,
    output logic             empty,

    output logic [31:0]      level
);

    initial begin
        if ((DEPTH < 2) || ((DEPTH & (DEPTH - 1)) != 0))
            $error("dp_fifo: DEPTH must be a power of two >= 2");
    end
    localparam int unsigned ADDR_W = $clog2(DEPTH);
    localparam int unsigned CNT_W  = $clog2(DEPTH + 1);
    localparam logic [CNT_W-1:0] DEPTH_C = DEPTH[CNT_W-1:0];

    logic [WIDTH-1:0] mem [0:DEPTH-1];
    logic [ADDR_W-1:0] wr_ptr;
    logic [ADDR_W-1:0] rd_ptr;
    logic [CNT_W-1:0]  count;

    assign full    = (count == DEPTH_C);
    assign empty   = (count == '0);
    assign rd_data = mem[rd_ptr];
    assign level   = {{(32-CNT_W){1'b0}}, count};

    logic do_wr;
    logic do_rd;
    assign do_wr = wr_en && !full;
    assign do_rd = rd_en && !empty;

    always_ff @(posedge clk) begin
        if (rst) begin
            wr_ptr <= '0;
            rd_ptr <= '0;
            count  <= '0;
        end else begin
            if (do_wr) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= wr_ptr + 1'b1;
            end

            if (do_rd) begin
                rd_ptr <= rd_ptr + 1'b1;
            end

            if (do_wr && !do_rd) begin
                count <= count + 1'b1;
            end else if (!do_wr && do_rd) begin
                count <= count - 1'b1;
            end
        end
    end

endmodule
