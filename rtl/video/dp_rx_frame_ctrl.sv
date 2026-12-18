`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rx_frame_ctrl
//   - RX 帧级对齐：用 MSA 字段再生时序，并把 RX 像素组按 DE/x 对齐输出
//   - 像素组 FIFO 吸收链路侧突发；在 DE 且 x 对齐到 LANES 边界时弹出一组
//   - 输出为宽接口：每组 LANES 个像素（3*BPC bit）+ 有效个数
// -----------------------------------------------------------------------------
module dp_rx_frame_ctrl #(
    parameter int unsigned LANES       = 4,
    parameter int unsigned BPC         = 8,
    parameter int unsigned FIFO_DEPTH  = 1024
) (
    input  logic        clk,
    input  logic        rst,
    input  logic        start,
    input  logic        out_ready = 1'b1,

    input  logic [15:0] h_total,
    input  logic [15:0] v_total,
    input  logic [15:0] h_start,
    input  logic [15:0] v_start,
    input  logic [15:0] h_width,
    input  logic [15:0] v_height,
    input  logic [14:0] h_sync_width,
    input  logic [14:0] v_sync_width,
    input  logic        hsp,
    input  logic        vsp,

    // Stream clock recovery: f_Strm_Clk = Mvid/Nvid x f_LS_Clk (DP 2.0 2.2.3)
    input  logic [23:0] mvid,
    input  logic [23:0] nvid,

    input  logic                    pix_valid,
    input  logic [LANES*3*BPC-1:0]  pix_data,
    input  logic [2:0]              pix_count,

    output logic                    hsync,
    output logic                    vsync,
    output logic                    de,
    output logic [15:0]             x,
    output logic [15:0]             y,
    output logic                    frame_start,

    output logic                    out_valid,
    output logic [LANES*3*BPC-1:0]  out_data,
    output logic [2:0]              out_count,
    output logic                    fifo_overflow,
    output logic                    clk_unsupported
);

    localparam int unsigned PIXEL_W = 3 * BPC;
    localparam int unsigned FIFO_W  = LANES * PIXEL_W + 3;
    localparam int unsigned FIFO_D  = FIFO_DEPTH;
    localparam logic [15:0] LANES_MASK = LANES[15:0] - 16'd1;

    logic               fifo_full;
    logic               fifo_empty;
    logic [FIFO_W-1:0]  fifo_rdata;
    logic [FIFO_W-1:0]  fifo_wdata;
    logic               fifo_rd;
    logic               x_align;
    logic [31:0]        fifo_level;
    logic               in_vblank_unused;
    logic               enabled;
    logic               de_tmg;
    logic               pix_en;

    assign fifo_wdata = {pix_count, pix_data};
    assign x_align    = ((x & LANES_MASK) == 16'd0);
    assign de         = enabled && de_tmg;
    logic               fifo_wr;
    logic               fifo_overflow_r;
    logic               out_valid_r;
    logic [FIFO_W-1:0]  out_data_r;
    logic               group_pop;
    assign group_pop  = de && x_align && pix_en && !fifo_empty &&
                        (!out_valid_r || out_ready);
    assign fifo_wr     = pix_valid && !fifo_full;
    assign fifo_rd     = group_pop;
    assign fifo_overflow = fifo_overflow_r;
    assign out_valid  = out_valid_r;
    assign out_data   = out_data_r[LANES*PIXEL_W-1:0];
    assign out_count  = out_data_r[FIFO_W-1 -: 3];

    // Recovered pixel-clock enable (one pulse per stream-clock period)
    dp_rx_clk_rec u_clk_rec (
        .clk    (clk),
        .rst    (rst),
        .enable (enabled),
        .mvid   (mvid),
        .nvid   (nvid),
        .pix_en (pix_en),
        .unsupported (clk_unsupported)
    );

    dp_rx_timing_gen u_tmg (
        .clk         (clk),
        .rst         (rst),
        .enable      (enabled),
        .pix_en      (pix_en),
        .h_total     (h_total),
        .v_total     (v_total),
        .h_start     (h_start),
        .v_start     (v_start),
        .h_width     (h_width),
        .v_height    (v_height),
        .h_sync_width(h_sync_width),
        .v_sync_width(v_sync_width),
        .hsp         (hsp),
        .vsp         (vsp),
        .hsync       (hsync),
        .vsync       (vsync),
        .de          (de_tmg),
        .in_vblank   (in_vblank_unused),
        .x           (x),
        .y           (y),
        .frame_start (frame_start)
    );

    dp_fifo #(
        .WIDTH (FIFO_W),
        .DEPTH (FIFO_D)
    ) u_fifo (
        .clk    (clk),
        .rst    (rst),
        .wr_en  (fifo_wr),
        .wr_data(fifo_wdata),
        .full   (fifo_full),
        .rd_en  (fifo_rd),
        .rd_data(fifo_rdata),
        .empty  (fifo_empty),
        .level  (fifo_level)
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            fifo_overflow_r <= 1'b0;
            out_valid_r     <= 1'b0;
            out_data_r      <= '0;
        end else begin
            if (pix_valid && fifo_full) fifo_overflow_r <= 1'b1;
            if (out_valid_r && out_ready) out_valid_r <= 1'b0;
            if (group_pop) begin
                out_valid_r <= 1'b1;
                out_data_r  <= fifo_rdata;
            end
        end
    end

    /* verilator lint_off UNUSEDSIGNAL */
    logic unused_rx_ctrl;
    assign unused_rx_ctrl = in_vblank_unused ^ (^fifo_level);
    /* verilator lint_on UNUSEDSIGNAL */

    always_ff @(posedge clk) begin
        if (rst) begin
            enabled <= 1'b0;
        end else if (start) begin
            enabled <= 1'b1;
        end
    end

endmodule
