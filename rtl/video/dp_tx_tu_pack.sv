`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_tu_pack
//   - 单行视频数据的 TU 打包（8b/10b SST，固定 TU 结构）
//   - 双缓冲：行 N+1 的字节装载与行 N 的 TU 发射重叠，避免 1080p 下
//     “装载+发射”串行时间超过源行周期导致输入 FIFO 溢出
//   - 每个 TU：VALID_ROWS 行有效数据 + FS + 填充 0 + FE
//   - 行末最后一个 TU 截断，随后发送行级 HBlank 序列：
//       BS/BF/BF/BS -> VB-ID(active, bit0=0) x4 -> Mvid x4 -> Maud x4
//       -> DUMMY_ROWS x0 -> BE x4
//     其中 BS/BF/BF/BS 是行结束保护序列，VB-ID/Mvid/Maud/BE 是 DP 2.0
//     §2.2.2.3 规定的逐行 HBlank 边带；VBlank 的 MSA 由 dp_tx_blank 负责。
// -----------------------------------------------------------------------------
module dp_tx_tu_pack #(
    parameter int unsigned LANES      = 1,
    parameter int unsigned LINE_BYTES = 16,
    parameter int unsigned TU_SIZE    = 64,
    parameter int unsigned VALID_ROWS = 48,
    parameter int unsigned FIFO_DEPTH = 16384,
    parameter int unsigned DUMMY_ROWS = 4
) (
    input  logic        clk,
    input  logic        rst,

    input  logic        line_start,
    input  logic        last_line,     // last active line: skip per-line HBlank
    input  logic        emit_hold,     // hold the emitter (SR insertion)
    input  logic        byte_valid,
    input  logic [LANES*8-1:0] byte_data,
    output logic        byte_ready,
    output logic        input_ready,   // a free line buffer is available
    output logic        idle,          // no line loading/ready/emitting

    // Per-line HBlank sideband content
    input  logic [7:0]  mvid_lo,
    input  logic [7:0]  maud,

    output logic [LANES*8-1:0] sym,
    output logic [LANES-1:0]   k,
    output logic               row_valid,
    output logic               line_done,
    output logic               sr_reset,  // scrambler reset on a 512th-BS SR
    output logic               last_bs_row, // last BS row of the frame's last line
    output logic               emit_ready   // a line is loaded and emitter idle
);

    import dp_kcodes_pkg::*;

    // DP 2.0 §2.2.1: VB-ID/Mvid/Maud are transported four times in total,
    // i.e. 4/LANES rows on each lane (4-lane: 1 row, 2-lane: 2, 1-lane: 4).
    localparam int unsigned REP_ROWS  = (LANES >= 4) ? 1 : (4 / LANES);
    localparam int unsigned BLANK_ROWS = 3*REP_ROWS + DUMMY_ROWS + 4;

    initial begin
        if ((TU_SIZE < 2) || (TU_SIZE > 64))
            $error("dp_tx_tu_pack: TU_SIZE must be in 2..64");
        if ((VALID_ROWS < 1) || (VALID_ROWS > (TU_SIZE - 2)))
            $error("dp_tx_tu_pack: VALID_ROWS must be in 1..TU_SIZE-2");
        if (DUMMY_ROWS > 16)
            $error("dp_tx_tu_pack: DUMMY_ROWS must be <= 16");
        if ((3*REP_ROWS + DUMMY_ROWS + 4) > 32)
            $error("dp_tx_tu_pack: blank sequence exceeds 32 rows");
        if ((LINE_BYTES % LANES) != 0)
            $error("dp_tx_tu_pack: LINE_BYTES must be a multiple of LANES");
    end

    localparam int unsigned LINE_BYTES_16 = LINE_BYTES[15:0];
    localparam int unsigned LANES_16      = LANES[15:0];
    localparam logic [6:0]  TU_SIZE_7     = TU_SIZE[6:0];
    localparam logic [6:0]  VALID_ROWS_7  = VALID_ROWS[6:0];
    localparam logic [6:0]  TU_LAST_7     = TU_SIZE_7 - 7'd1;

    typedef enum logic [2:0] {
        ST_IDLE,
        ST_EMIT,
        ST_BS,
        ST_BLANK,
        ST_BE
    } state_t;


    state_t state_q;

    logic [7:0]  line_buf [0:1][0:LINE_BYTES-1];
    logic        buf_ready [0:1];
    logic        emit_busy [0:1];
    logic        buf_last  [0:1];

    // Writer side
    logic        wr_sel;
    logic        wr_active;
    logic [15:0] wr_cnt;

    // Emitter side
    logic        rd_sel;
    logic [15:0] rd_cnt;
    logic [6:0]  tu_row;
    logic [1:0]  bs_idx;
    logic [4:0]  blank_row;
    logic [1:0]  be_idx;
    logic [8:0]  bs_count;   // line-end BS sequences since last SR
    logic        line_done_r;

    logic [15:0] rd_left;
    logic        last_data_row;
    logic [15:0] l16;
    logic [15:0] rd_sum;

    assign byte_ready  = wr_active &&
                         ((wr_cnt + LANES_16) <= LINE_BYTES_16);
    assign input_ready = !wr_active && !buf_ready[wr_sel] && !emit_busy[wr_sel];

    assign line_done   = line_done_r;
    assign sr_reset    = (state_q == ST_BS) && (bs_count == 9'd511) &&
                         ((bs_idx == 2'd0) || (bs_idx == 2'd3));
    assign last_bs_row = (state_q == ST_BS) && (bs_idx == 2'd3) &&
                         buf_last[rd_sel];
    assign emit_ready  = (state_q == ST_IDLE) && buf_ready[rd_sel];
    assign idle        = (state_q == ST_IDLE) && !wr_active &&
                         !buf_ready[0] && !buf_ready[1] &&
                         !emit_busy[0] && !emit_busy[1];
    assign row_valid   = (state_q == ST_EMIT) || (state_q == ST_BS) ||
                         (state_q == ST_BLANK) || (state_q == ST_BE);
    assign rd_left     = LINE_BYTES_16 - rd_cnt;
    assign last_data_row = (rd_left <= LANES_16);

    // 行内数据符号：按 lane 从当前发射缓冲取字节，越界补 0
    always_comb begin
        sym    = '0;
        k      = '0;
        l16    = 16'd0;
        rd_sum = '0;

        if (state_q == ST_EMIT) begin
            if (tu_row < VALID_ROWS_7) begin
                for (int unsigned l = 0; l < LANES; l++) begin
                    l16    = l[15:0];
                    rd_sum = rd_cnt + l16;
                    if (rd_sum < LINE_BYTES_16) begin
                        sym[l*8 +: 8] = line_buf[rd_sel][rd_sum];
                    end
                end
                k = '0;
            end else if (tu_row == VALID_ROWS_7) begin
                for (int unsigned l = 0; l < LANES; l++) begin
                    sym[l*8 +: 8] = DP_CTRL_FS;
                end
                k = '1;
            end else if (tu_row == TU_LAST_7) begin
                for (int unsigned l = 0; l < LANES; l++) begin
                    sym[l*8 +: 8] = DP_CTRL_FE;
                end
                k = '1;
            end else begin
                sym = '0;
                k   = '0;
            end
        end else if (state_q == ST_BS) begin
            // Every 512th BS sequence is replaced by SR/BF/BF/SR so the sink
            // can re-synchronize its descrambler (DP 2.0 Enhanced Framing).
            if ((bs_idx == 2'd0) || (bs_idx == 2'd3)) begin
                for (int unsigned l = 0; l < LANES; l++) begin
                    sym[l*8 +: 8] = (bs_count == 9'd511) ? DP_CTRL_SR
                                                         : DP_CTRL_BS;
                end
            end else begin
                for (int unsigned l = 0; l < LANES; l++) begin
                    sym[l*8 +: 8] = DP_CTRL_BF;
                end
            end
            k = '1;
        end else if (state_q == ST_BLANK) begin
            // Per-line HBlank: VB-ID(active), Mvid, Maud, dummy, BE.
            // Active-line VB-ID has vertical-blanking bit0 = 0.
            if (blank_row < REP_ROWS) begin
                for (int unsigned l = 0; l < LANES; l++) begin
                    sym[l*8 +: 8] = 8'h00;
                end
            end else if (blank_row < 2*REP_ROWS) begin
                for (int unsigned l = 0; l < LANES; l++) begin
                    sym[l*8 +: 8] = mvid_lo;
                end
            end else if (blank_row < 3*REP_ROWS) begin
                for (int unsigned l = 0; l < LANES; l++) begin
                    sym[l*8 +: 8] = maud;
                end
            end else begin
                // Dummy rows extend the HBlank until the next line buffer is
                // ready, keeping the link stream continuous (no illegal BF
                // filler between lines).
                sym = '0;
            end
        end else if (state_q == ST_BE) begin
            for (int unsigned l = 0; l < LANES; l++) begin
                sym[l*8 +: 8] = DP_CTRL_BE;
            end
            k = '1;
        end
    end

    // -------------------------------------------------------------------------
    // Writer + emitter (single process: shares buf_ready/emit_busy flags;
    // the writer only ever touches the free buffer, the emitter the busy one)
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            wr_sel        <= 1'b0;
            wr_active     <= 1'b0;
            wr_cnt        <= 16'd0;
            buf_ready[0]  <= 1'b0;
            buf_ready[1]  <= 1'b0;
            buf_last[0]   <= 1'b0;
            buf_last[1]   <= 1'b0;
            state_q       <= ST_IDLE;
            rd_sel        <= 1'b0;
            rd_cnt        <= 16'd0;
            tu_row        <= 7'd0;
            bs_idx        <= 2'd0;
            be_idx        <= 2'd0;
            bs_count      <= 9'd0;
            blank_row     <= 5'd0;
            line_done_r   <= 1'b0;
            emit_busy[0]  <= 1'b0;
            emit_busy[1]  <= 1'b0;
        end else begin
            line_done_r   <= 1'b0;

            // ---- Writer: load a line into a free buffer ----
            if (!wr_active) begin
                if (line_start && !buf_ready[wr_sel] && !emit_busy[wr_sel]) begin
                    wr_active <= 1'b1;
                    wr_cnt    <= 16'd0;
                    buf_last[wr_sel] <= last_line;
                end
            end else if (byte_valid && byte_ready) begin
                for (int unsigned l = 0; l < LANES; l++) begin
                    line_buf[wr_sel][wr_cnt + l] <= byte_data[l*8 +: 8];
                end
                if ((wr_cnt + LANES_16) == LINE_BYTES_16) begin
                    wr_active     <= 1'b0;
                    buf_ready[wr_sel] <= 1'b1;
                    wr_sel        <= ~wr_sel;
                end else begin
                    wr_cnt <= wr_cnt + LANES_16;
                end
            end

            // ---- Emitter: serialize a ready line into TU rows ----
            case (state_q)
                ST_IDLE: begin
                    if (buf_ready[rd_sel] && !emit_hold) begin
                        emit_busy[rd_sel] <= 1'b1;
                        rd_cnt  <= 16'd0;
                        tu_row  <= 7'd0;
                        bs_idx  <= 2'd0;
                        state_q <= ST_EMIT;
                    end
                end

                ST_EMIT: begin
                    if (tu_row < VALID_ROWS_7) begin
                        if (!last_data_row) begin
                            rd_cnt <= rd_cnt + LANES_16;
                            tu_row <= tu_row + 7'd1;
                        end else begin
                            rd_cnt  <= LINE_BYTES_16;
                            state_q <= ST_BS;
                            bs_idx  <= 2'd0;
                        end
                    end else if (tu_row == VALID_ROWS_7) begin
                        tu_row <= tu_row + 7'd1; // FS
                    end else if (tu_row == TU_LAST_7) begin
                        tu_row <= 7'd0;          // FE
                    end else begin
                        tu_row <= tu_row + 7'd1; // 填充
                    end
                end

                ST_BS: begin
                    if (bs_idx == 2'd3) begin
                        bs_idx <= 2'd0;
                        bs_count <= (bs_count == 9'd511) ? 9'd0
                                                         : (bs_count + 9'd1);
                        if (buf_last[rd_sel]) begin
                            // The vertical blanking sequence (started by the
                            // frame controller) follows this BS directly.
                            line_done_r  <= 1'b1;
                            buf_ready[rd_sel] <= 1'b0;
                            emit_busy[rd_sel] <= 1'b0;
                            rd_sel       <= ~rd_sel;
                            state_q      <= ST_IDLE;
                        end else begin
                            blank_row <= 5'd0;
                            state_q   <= ST_BLANK;
                        end
                    end else begin
                        bs_idx <= bs_idx + 2'd1;
                    end
                end

                ST_BLANK: begin
                    // Minimum DUMMY_ROWS after Maud; extend until the next
                    // line buffer is loaded, then send BE.
                    if ((blank_row >= (3*REP_ROWS + DUMMY_ROWS - 1)) &&
                        buf_ready[!rd_sel]) begin
                        be_idx  <= 2'd0;
                        state_q <= ST_BE;
                    end else begin
                        blank_row <= blank_row + 5'd1;
                    end
                end

                ST_BE: begin
                    if (be_idx == 2'd3) begin
                        line_done_r  <= 1'b1;
                        buf_ready[rd_sel] <= 1'b0;
                        emit_busy[rd_sel] <= 1'b0;
                        rd_sel       <= ~rd_sel;
                        if (buf_ready[!rd_sel]) begin
                            // Next line is ready: start emitting it directly
                            // (no gap between BE and the next line's data).
                            emit_busy[!rd_sel] <= 1'b1;
                            rd_cnt  <= 16'd0;
                            tu_row  <= 7'd0;
                            bs_idx  <= 2'd0;
                            state_q <= ST_EMIT;
                        end else begin
                            state_q <= ST_IDLE;
                        end
                    end else begin
                        be_idx <= be_idx + 2'd1;
                    end
                end

                default: state_q <= ST_IDLE;
            endcase
        end
    end

endmodule
