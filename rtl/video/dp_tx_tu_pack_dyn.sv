`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_tu_pack_dyn
//   - 流式 TU 打包：字节边收边发，按 FIFO 水位动态选择每 TU 的有效行数
//   - 每个 TU：valid_rows 行数据 + FS + 填充 0 + FE；行末最后 TU 截断后 BS
//   - valid_rows = min(floor(fifo_level / LANES), TU_SIZE-2)，至少 1
//   - 输入 1 字节/拍；byte_ready 在 FIFO 满且本拍无数据行弹出时反压
//   - line_end 在最后一个字节被接收后置位；FIFO 排空后结束该行
// -----------------------------------------------------------------------------
module dp_tx_tu_pack_dyn #(
    parameter int unsigned LANES      = 4,
    parameter int unsigned TU_SIZE    = 64,
    parameter int unsigned FIFO_DEPTH = 256
) (
    input  logic        clk,
    input  logic        rst,

    input  logic        line_start,
    input  logic        byte_valid,
    input  logic [7:0]  byte_data,
    output logic        byte_ready,
    input  logic        line_end,

    output logic [LANES*8-1:0] sym,
    output logic [LANES-1:0]   k,
    output logic [2:0]         row_len,
    output logic               row_valid,
    output logic               line_done
);

    import dp_kcodes_pkg::*;

    localparam int unsigned ADDR_W = $clog2(FIFO_DEPTH);
    localparam int unsigned CNT_W  = $clog2(FIFO_DEPTH + 1);
    localparam logic [CNT_W-1:0] DEPTH_C     = FIFO_DEPTH[CNT_W-1:0];
    localparam logic [6:0]       TU_MAX_VALID = TU_SIZE[6:0] - 7'd2;
    localparam logic [6:0]       TU_LAST_ROW  = TU_SIZE[6:0] - 7'd1;
    localparam logic [CNT_W-1:0] TU_MAX_VALID_C = CNT_W'(TU_MAX_VALID);

    typedef enum logic [2:0] {
        ST_IDLE,
        ST_WAIT,
        ST_DATA,
        ST_FS,
        ST_FILL,
        ST_FE,
        ST_BS
    } state_t;

    state_t state_q;

    logic [7:0]  fifo [0:FIFO_DEPTH-1];
    logic [ADDR_W-1:0] wr_ptr, rd_ptr;
    logic [CNT_W-1:0]  count;

    logic [6:0] rows_left;
    logic [6:0] tu_row;
    logic [1:0] bs_idx;
    logic       line_end_seen;
    logic       done_r;

    logic [2:0] pop_n;
    logic [CNT_W-1:0] count_after;
    logic [6:0] vt;
    logic       last_now;

    assign line_done  = done_r;
    assign row_valid  = (state_q == ST_DATA) || (state_q == ST_FS) ||
                        (state_q == ST_FILL) || (state_q == ST_FE) ||
                        (state_q == ST_BS);
    assign count_after = count - {{(CNT_W-3){1'b0}}, pop_n};

    // 有效行数：FIFO 水位 / LANES，限制在 [1, TU_MAX_VALID]
    always_comb begin
        logic [CNT_W-1:0] q;
        q = count / LANES[CNT_W-1:0];
        if (q == '0) begin
            vt = 7'd1;
        end else if (q > TU_MAX_VALID_C) begin
            vt = TU_MAX_VALID;
        end else begin
            vt = 7'(q);
        end
    end

    always_comb begin
        pop_n = '0;
        if (state_q == ST_DATA) begin
            if (count >= LANES[CNT_W-1:0]) begin
                pop_n = LANES[2:0];
            end else begin
                pop_n = count[2:0];
            end
        end
    end

    assign last_now = (state_q == ST_DATA) && (rows_left == 7'd1) &&
                      line_end_seen && (count_after == '0);
    assign byte_ready = (count < DEPTH_C) || (state_q == ST_DATA);

    // 输出符号
    always_comb begin
        sym     = '0;
        k       = '0;
        row_len = 3'd0;

        case (state_q)
            ST_DATA: begin
                for (int unsigned l = 0; l < LANES; l++) begin
                    if (l < pop_n) begin
                        sym[l*8 +: 8] = fifo[(rd_ptr + l[ADDR_W-1:0]) &
                                             (FIFO_DEPTH[ADDR_W-1:0] - 1'b1)];
                    end
                end
                row_len = pop_n;
            end
            ST_FS: begin
                for (int unsigned l = 0; l < LANES; l++) sym[l*8 +: 8] = DP_CTRL_FS;
                k = '1;
            end
            ST_FILL: begin
                if (tu_row == TU_LAST_ROW) begin
                    for (int unsigned l = 0; l < LANES; l++) sym[l*8 +: 8] = DP_CTRL_FE;
                    k = '1;
                end else begin
                    sym = '0;
                    k   = '0;
                end
            end
            ST_FE: begin
                for (int unsigned l = 0; l < LANES; l++) sym[l*8 +: 8] = DP_CTRL_FE;
                k = '1;
            end
            ST_BS: begin
                if ((bs_idx == 2'd0) || (bs_idx == 2'd3)) begin
                    for (int unsigned l = 0; l < LANES; l++) sym[l*8 +: 8] = DP_CTRL_BS;
                end else begin
                    for (int unsigned l = 0; l < LANES; l++) sym[l*8 +: 8] = DP_CTRL_BF;
                end
                k = '1;
            end
            default: begin
                sym = '0;
                k   = '0;
            end
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state_q       <= ST_IDLE;
            wr_ptr        <= '0;
            rd_ptr        <= '0;
            rows_left     <= 7'd0;
            tu_row        <= 7'd0;
            bs_idx        <= 2'd0;
            line_end_seen <= 1'b0;
            done_r        <= 1'b0;
        end else begin
            done_r <= 1'b0;

            if (line_start) begin
                state_q       <= ST_WAIT;
                wr_ptr        <= '0;
                rd_ptr        <= '0;
                rows_left     <= 7'd0;
                tu_row        <= 7'd0;
                bs_idx        <= 2'd0;
                line_end_seen <= 1'b0;
            end else begin
                if (line_end) begin
                    line_end_seen <= 1'b1;
                end

                if (byte_valid && byte_ready) begin
                    fifo[wr_ptr] <= byte_data;
                    wr_ptr       <= wr_ptr + 1'b1;
                end

                case (state_q)
                    ST_IDLE: begin
                        // 等待 line_start
                    end

                    ST_WAIT: begin
                        if ((count >= LANES[CNT_W-1:0]) ||
                            (line_end_seen && (count != '0))) begin
                            rows_left <= vt;
                            tu_row    <= 7'd0;
                            state_q   <= ST_DATA;
                        end else if (line_end_seen && (count == '0)) begin
                            bs_idx  <= 2'd0;
                            state_q <= ST_BS;
                        end
                    end

                    ST_DATA: begin
                        rd_ptr    <= rd_ptr + {{(ADDR_W-3){1'b0}}, pop_n};
                        rows_left <= rows_left - 7'd1;
                        tu_row    <= tu_row + 7'd1;

                        if (rows_left == 7'd1) begin
                            if (last_now) begin
                                bs_idx  <= 2'd0;
                                state_q <= ST_BS;
                            end else begin
                                state_q <= ST_FS;
                            end
                        end
                    end

                    ST_FS: begin
                        tu_row  <= tu_row + 7'd1;
                        state_q <= ST_FILL;
                    end

                    ST_FILL: begin
                        if (tu_row == TU_LAST_ROW) begin
                            tu_row  <= 7'd0;
                            state_q <= ST_WAIT;
                        end else begin
                            tu_row <= tu_row + 7'd1;
                        end
                    end

                    ST_FE: begin
                        tu_row  <= 7'd0;
                        state_q <= ST_WAIT;
                    end

                    ST_BS: begin
                        if (bs_idx == 2'd3) begin
                            bs_idx  <= 2'd0;
                            done_r  <= 1'b1;
                            state_q <= ST_IDLE;
                        end else begin
                            bs_idx <= bs_idx + 2'd1;
                        end
                    end

                    default: state_q <= ST_IDLE;
                endcase
            end
        end
    end

    // count 统一更新（含读写净变化）
    logic [CNT_W-1:0] count_nxt;
    always_comb begin
        count_nxt = count;
        if (byte_valid && byte_ready) begin
            count_nxt = count_nxt + 1'b1;
        end
        if (state_q == ST_DATA) begin
            count_nxt = count_nxt - {{(CNT_W-3){1'b0}}, pop_n};
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            count <= '0;
        end else if (line_start) begin
            count <= '0;
        end else begin
            count <= count_nxt;
        end
    end

endmodule
