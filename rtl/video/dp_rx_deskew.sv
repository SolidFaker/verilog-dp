`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rx_deskew
//   - 多 lane 符号对齐：每 lane 一个小 FIFO，按 FS 符号建立公共相位
//   - 未锁定时：保留头部为 FS 的 lane，推进其他 lane，直到所有 lane 头部
//     同时为 FS；随后每拍同时弹出所有 lane，保持对齐
//   - 锁定前的数据行会被丢弃，只输出对齐后的行
// -----------------------------------------------------------------------------
module dp_rx_deskew #(
    parameter int unsigned LANES = 4,
    parameter int unsigned DEPTH = 16
) (
    input  logic                    clk,
    input  logic                    rst,

    input  logic [LANES*8-1:0]      sym_in,
    input  logic [LANES-1:0]        k_in,
    input  logic [LANES-1:0]        valid_in,

    output logic [LANES*8-1:0]      sym_out,
    output logic [LANES-1:0]        k_out,
    output logic                    valid_out,
    output logic                    locked
);

    import dp_kcodes_pkg::*;

    localparam int unsigned ADDR_W = $clog2(DEPTH);
    localparam int unsigned CNT_W  = $clog2(DEPTH + 1);
    localparam logic [CNT_W-1:0] DEPTH_C = DEPTH[CNT_W-1:0];

    logic [7:0]  mem_sym [0:LANES-1][0:DEPTH-1];
    logic        mem_k   [0:LANES-1][0:DEPTH-1];
    logic [ADDR_W-1:0] wr_ptr [0:LANES-1];
    logic [ADDR_W-1:0] rd_ptr [0:LANES-1];
    logic [CNT_W-1:0]  count  [0:LANES-1];

    logic [LANES-1:0] nonempty;
    logic [LANES-1:0] head_is_fs;
    logic [LANES-1:0] pop_mask;
    logic             all_nonempty;
    logic             all_fs;
    logic             any_fs;
    logic             aligned_now;

    logic [LANES*8-1:0] head_sym;
    logic [LANES-1:0]   head_k;
    logic [LANES*8-1:0] out_sym_r;
    logic [LANES-1:0]   out_k_r;
    logic               out_valid_r;
    logic               locked_r;

    assign locked    = locked_r;
    assign sym_out   = out_sym_r;
    assign k_out     = out_k_r;
    assign valid_out = out_valid_r;

    always_comb begin
        nonempty   = '0;
        head_is_fs = '0;
        head_sym   = '0;
        head_k     = '0;

        for (int unsigned l = 0; l < LANES; l++) begin
            nonempty[l] = (count[l] != '0);
            head_sym[l*8 +: 8] = mem_sym[l][rd_ptr[l]];
            head_k[l]          = mem_k[l][rd_ptr[l]];
            head_is_fs[l]      = nonempty[l] && head_k[l] &&
                                 (mem_sym[l][rd_ptr[l]] == DP_CTRL_FS);
        end

        all_nonempty = &nonempty;
        all_fs       = all_nonempty && (&head_is_fs);
        any_fs       = |head_is_fs;

        // 读出/推进决策
        pop_mask = '0;
        if (!locked_r) begin
            if (all_fs) begin
                pop_mask = '1;
            end else if (any_fs) begin
                for (int unsigned l = 0; l < LANES; l++) begin
                    pop_mask[l] = nonempty[l] && !head_is_fs[l];
                end
            end else begin
                pop_mask = nonempty;
            end
        end else if (all_nonempty) begin
            pop_mask = '1;
        end

        aligned_now = (!locked_r && all_fs) || (locked_r && all_nonempty);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            for (int unsigned l = 0; l < LANES; l++) begin
                wr_ptr[l] <= '0;
                rd_ptr[l] <= '0;
                count[l]  <= '0;
            end
            out_sym_r   <= '0;
            out_k_r     <= '0;
            out_valid_r <= 1'b0;
            locked_r    <= 1'b0;
        end else begin
            out_sym_r   <= head_sym;
            out_k_r     <= head_k;
            out_valid_r <= aligned_now;
            if (all_fs) begin
                locked_r <= 1'b1;
            end

            for (int unsigned l = 0; l < LANES; l++) begin
                // 弹出
                if (pop_mask[l]) begin
                    rd_ptr[l] <= rd_ptr[l] + 1'b1;
                end

                // 写入：FIFO 未满，或在弹出的同一拍腾出空间
                if (valid_in[l] &&
                    ((count[l] < DEPTH_C) ||
                     (pop_mask[l] && (count[l] == DEPTH_C)))) begin
                    mem_sym[l][wr_ptr[l]] <= sym_in[l*8 +: 8];
                    mem_k[l][wr_ptr[l]]   <= k_in[l];
                    wr_ptr[l] <= wr_ptr[l] + 1'b1;
                end

                // 计数净变化
                if (pop_mask[l] && !valid_in[l]) begin
                    count[l] <= count[l] - 1'b1;
                end else if (!pop_mask[l] && valid_in[l] &&
                             (count[l] < DEPTH_C)) begin
                    count[l] <= count[l] + 1'b1;
                end
            end
        end
    end

endmodule
