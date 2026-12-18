`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_video_core
//   - SST 视频发送顶层：视频像素流 -> 像素打包 -> TU 打包 -> 加扰 -> 8b/10b
//   - VBlank 期间由 dp_tx_blank 产生 VB-ID/Mvid/Maud/MSA/dummy/BE，并经同一
//     加扰/编码通路发送
//   - 视频输入为 valid/ready 像素流；帧控制器产生 x/y 与行/帧边界
//   - 输出为每 lane 1 个 10-bit 符号/时钟（SPL=1）
// -----------------------------------------------------------------------------
module dp_tx_video_core #(
    parameter int unsigned LANES      = 4,
    parameter int unsigned BPC        = 8,
    parameter int unsigned PPC        = 1,
    parameter int unsigned H_ACTIVE   = 16,
    parameter int unsigned V_ACTIVE   = 4,
    parameter int unsigned H_TOTAL    = 32,
    parameter int unsigned V_TOTAL    = 8,
    parameter int unsigned TU_SIZE    = 8,
    parameter int unsigned VALID_ROWS = 5,
    parameter int unsigned FIFO_DEPTH = 64,
    parameter logic [7:0]  VBID       = 8'h03,
    parameter logic [7:0]  MAUD       = 8'h55,
    parameter int unsigned DUMMY_ROWS = 2,
    // Stream clock recovery (DP 2.0 section 2.2.3):
    //   f_Strm_Clk = Mvid/Nvid x f_LS_Clk
    // Nvid is the reference period in LS_Clk cycles (32768 in asynchronous
    // mode); Mvid is the same reference period in stream (pixel) clocks.
    parameter int unsigned PIXEL_CLK_HZ = 25_000_000,
    parameter int unsigned LS_CLK_HZ    = 100_000_000,
    parameter logic [7:0]  MISC0      = 8'h00,
    parameter logic [7:0]  MISC1      = 8'h00,
    parameter int unsigned H_START      = 0,
    parameter int unsigned V_START      = 0,
    parameter int unsigned H_SYNC_WIDTH = 2,
    parameter int unsigned V_SYNC_WIDTH = 1,
    parameter bit          HSP          = 1'b1,
    parameter bit          VSP          = 1'b1
) (
    input  logic                    clk,
    input  logic                    rst,
    input  logic                    start,
    input  logic                    idle_enable,

    // Pixel input (active video only)
    input  logic                    video_valid,
    output logic                    video_ready,
    input  logic [PPC*48-1:0]       video_pixel,
    input  logic [2:0]              video_count,

    // Main link output: pre-8b/10b scrambled data/k (external encoder optional)
    output logic [LANES*8-1:0]      tx_data,
    output logic [LANES-1:0]        tx_k,
    output logic                    tx_valid,
    output logic                    tx_disp_rst,

    // Status
    output logic                    frame_done,
    output logic                    busy,
    output logic                    blank_active
);

    import dp_kcodes_pkg::*;

    localparam int unsigned LINE_BYTES = (H_ACTIVE * 3 * BPC) / 8;
    localparam int unsigned GROUP_PIX  = LANES * dp_color_pkg::pix_per_lane(BPC);

    initial begin
        if ((H_ACTIVE % GROUP_PIX) != 0)
            $error("dp_tx_video_core: H_ACTIVE (%0d) must be a multiple of GROUP_PIX (%0d)",
                   H_ACTIVE, GROUP_PIX);
        if (PPC > GROUP_PIX)
            $error("dp_tx_video_core: PPC (%0d) must not exceed GROUP_PIX (%0d)",
                   PPC, GROUP_PIX);
    end

    // -------------------------------------------------------------------------
    // Frame controller / pixel pack / TU pack
    // -------------------------------------------------------------------------
    logic [15:0] x, y;
    logic        frame_pixel_valid;
    logic        frame_pixel_ready;
    logic        line_start;
    logic        blank_start;
    logic        frame_done_i;
    logic        busy_i;
    logic        line_done;
    logic        last_line;
    logic        tu_idle;
    logic        tu_input_ready;
    logic        blank_done;

    logic        pack_valid;
    logic [LANES*8-1:0] pack_data;
    logic        pack_pixel_ready;
    logic        tu_byte_ready;

    logic        accept;

    logic tu_last_bs_row;

    dp_tx_frame_ctrl #(
        .H_ACTIVE (H_ACTIVE),
        .V_ACTIVE (V_ACTIVE)
    ) u_frame_ctrl (
        .clk         (clk),
        .rst         (rst),
        .start       (start),
        .pixel_ready (accept),
        .pixel_count (video_count),
        .tu_line_done(line_done),
        .tu_idle     (tu_idle),
        .input_ready (tu_input_ready),
        .blank_done  (blank_done),
        .x           (x),
        .y           (y),
        .pixel_valid (frame_pixel_valid),
        .line_start  (line_start),
        .blank_start (blank_start),
        .frame_done  (frame_done_i),
        .busy        (busy_i),
        .last_line   (last_line),
        .last_bs_row (tu_last_bs_row)
    );

    assign video_ready = frame_pixel_valid && pack_pixel_ready;
    assign accept      = video_valid && video_ready;

    dp_tx_pixel_pack #(
        .LANES (LANES),
        .BPC   (BPC),
        .PPC   (PPC)
    ) u_pixel_pack (
        .clk        (clk),
        .rst        (rst),
        .pixel_valid(accept),
        .pixel_ready(pack_pixel_ready),
        .pixel      (video_pixel),
        .pixel_count(video_count),
        .out_valid  (pack_valid),
        .out_data   (pack_data),
        .out_ready  (tu_byte_ready)
    );

    localparam longint unsigned NVID      = 32768;
    localparam longint unsigned MVID_CALC =
        (NVID * PIXEL_CLK_HZ + (LS_CLK_HZ / 2)) / LS_CLK_HZ;
    localparam logic [23:0] MVID = MVID_CALC[23:0];
    localparam logic [23:0] NVID24 = NVID[23:0];

    logic [LANES*8-1:0] tu_sym;
    logic [LANES-1:0]   tu_k;
    logic               tu_row_valid;
    logic               tu_sr_reset;

    dp_tx_tu_pack #(
        .LANES     (LANES),
        .LINE_BYTES(LINE_BYTES),
        .TU_SIZE   (TU_SIZE),
        .VALID_ROWS(VALID_ROWS),
        .FIFO_DEPTH(FIFO_DEPTH),
        .DUMMY_ROWS(DUMMY_ROWS)
    ) u_tu_pack (
        .clk       (clk),
        .rst       (rst),
        .line_start(line_start),
        .last_line (last_line),
        .byte_valid(pack_valid),
        .byte_data (pack_data),
        .byte_ready(tu_byte_ready),
        .mvid_lo   (MVID[7:0]),
        .maud      (MAUD),
        .input_ready(tu_input_ready),
        .idle      (tu_idle),
        .sym       (tu_sym),
        .k         (tu_k),
        .row_valid (tu_row_valid),
        .line_done (line_done),
        .sr_reset  (tu_sr_reset),
        .last_bs_row(tu_last_bs_row),
        .emit_hold  (tu_emit_hold),
        .emit_ready (tu_emit_ready)
    );

    // -------------------------------------------------------------------------
    // VBlank generator
    // -------------------------------------------------------------------------
    logic [LANES*8-1:0] blank_sym;
    logic [LANES-1:0]   blank_k;
    logic               blank_row_valid;

    dp_tx_blank #(
        .LANES (LANES)
    ) u_blank (
        .clk         (clk),
        .rst         (rst),
        .start       (blank_start),
        .vbid        (VBID),
        .mvid_lo     (MVID[7:0]),
        .maud        (MAUD),
        .dummy_rows  (DUMMY_ROWS[15:0]),
        .msa_mvid    (MVID),
        .msa_nvid    (NVID24),
        .h_total     (H_TOTAL[15:0]),
        .v_total     (V_TOTAL[15:0]),
        .h_start     (H_START[15:0]),
        .v_start     (V_START[15:0]),
        .h_width     (H_ACTIVE[15:0]),
        .v_height    (V_ACTIVE[15:0]),
        .h_sync_width(H_SYNC_WIDTH[14:0]),
        .v_sync_width(V_SYNC_WIDTH[14:0]),
        .hsp         (HSP),
        .vsp         (VSP),
        .misc0       (MISC0),
        .misc1       (MISC1),
        .sym         (blank_sym),
        .k           (blank_k),
        .row_valid   (blank_row_valid),
        .done        (blank_done)
    );

    logic blank_active_q;

    always_ff @(posedge clk) begin
        if (rst) begin
            blank_active_q <= 1'b0;
        end else if (blank_start) begin
            blank_active_q <= 1'b1;
        end else if (blank_done) begin
            blank_active_q <= 1'b0;
        end
    end

    assign blank_active = blank_active_q;

    // -------------------------------------------------------------------------
    // Source mux: active video vs VBlank sideband
    // -------------------------------------------------------------------------
    logic [LANES*8-1:0] mux_sym;
    logic [LANES-1:0]   mux_k;
    logic               mux_valid;

    always_comb begin
        if (blank_active_q) begin
            mux_sym   = blank_sym;
            mux_k     = blank_k;
            mux_valid = blank_row_valid;
        end else begin
            mux_sym   = tu_sym;
            mux_k     = tu_k;
            mux_valid = tu_row_valid;
        end
    end

    // -------------------------------------------------------------------------
    // SR resync insertion: SR, BF, BF, SR before the first video row of a
    // frame.  Sent while the TU pack is loading (mux_valid == 0), so no video
    // row is dropped.  The SR rows reset the TX scrambler and the RX
    // descrambler (SR detection), allowing video recovery after IRET_HPD.
    // -------------------------------------------------------------------------
    logic        sr_active;
    logic        sr_pending;
    logic [1:0]  sr_idx;
    logic        sr_done;
    logic        sr_pre_rst;
    logic        tu_emit_hold;
    logic        tu_emit_ready;

    assign sr_pre_rst = start && !sr_active && !sr_pending;

    // Hold the TU emitter while waiting for the first line and while the SR
    // rows are sent; release on the last SR row so the first video row
    // follows the SR immediately (no gap).
    assign tu_emit_hold = sr_pending || (sr_active && (sr_idx != 2'd3));

    always_ff @(posedge clk) begin
        if (rst) begin
            sr_active  <= 1'b0;
            sr_pending <= 1'b0;
            sr_idx     <= 2'd0;
            sr_done    <= 1'b0;
        end else begin
            if (start && !sr_active && !sr_pending) begin
                sr_pending <= 1'b1;
                sr_done    <= 1'b0;
            end
            if (!sr_active && sr_pending && tu_emit_ready) begin
                sr_active  <= 1'b1;
                sr_pending <= 1'b0;
                sr_idx     <= 2'd0;
            end else if (sr_active && !mux_valid) begin
                if (sr_idx == 2'd3) begin
                    sr_active <= 1'b0;
                    sr_idx    <= 2'd0;
                    sr_done   <= 1'b1;
                end else begin
                    sr_idx <= sr_idx + 2'd1;
                end
            end
        end
    end

    logic [LANES*8-1:0] out_sym;
    logic [LANES-1:0]   out_k;
    logic               out_valid;
    logic               out_sr_reset;

    // Idle pattern between frames: reuse the video scrambler/encoder so the
    // running disparity stays continuous with the video stream.  BS is K28.5
    // (not SR/K28.0), so the RX SR video-sync detector is not triggered.
    localparam logic [7:0] IDLE_VBID = 8'h09; // VBlank | NoVideoStream
    logic idle_active;
    logic idle_row_bs;

    // Keep the idle pattern flowing while waiting for the first line buffer
    // so the link never carries an invalid gap before the SR sequence.
    assign idle_active = idle_enable && !sr_active &&
                         ((!busy_i && !start) || sr_pending);

    always_ff @(posedge clk) begin
        if (rst) idle_row_bs <= 1'b1;
        else if (idle_active) idle_row_bs <= ~idle_row_bs;
    end

    always_comb begin
        if (idle_active) begin
            out_sym      = {LANES{idle_row_bs ? DP_CTRL_BS : IDLE_VBID}};
            out_k        = {LANES{idle_row_bs}};
            out_valid    = 1'b1;
            out_sr_reset = 1'b0;
        end else if (sr_active) begin
            out_sym      = {LANES{(sr_idx == 2'd0 || sr_idx == 2'd3) ?
                                  DP_CTRL_SR : DP_CTRL_BF}};
            out_k        = '1;
            out_valid    = 1'b1;
            out_sr_reset = (sr_idx == 2'd0) || (sr_idx == 2'd3);
        end else begin
            out_sym      = mux_sym;
            out_k        = mux_k;
            out_valid    = mux_valid;
            out_sr_reset = tu_sr_reset;
        end
    end

    /* verilator lint_off UNUSEDSIGNAL */
    logic unused_sr_done;
    assign unused_sr_done = sr_done;
    /* verilator lint_on UNUSEDSIGNAL */

    // -------------------------------------------------------------------------
    // Per-lane scrambler (8b/10b is an optional external PHY module)
    // -------------------------------------------------------------------------
    logic [LANES*8-1:0]  scr_sym;
    logic [LANES-1:0]    scr_k;

    genvar gl;
    generate
        for (gl = 0; gl < LANES; gl++) begin : g_lane
            /* verilator lint_off PINCONNECTEMPTY */
            dp_scrambler #(
                .SPL (1)
            ) u_scrambler (
                .clk     (clk),
                .rst     (rst),
                .enable  (1'b1),
                .sr_reset(out_sr_reset),
                .data_in (out_sym[gl*8 +: 8]),
                .k_in    (out_k[gl]),
                .data_out(scr_sym[gl*8 +: 8]),
                .k_out   (scr_k[gl]),
                .lfsr_o  ()
            );
            /* verilator lint_on PINCONNECTEMPTY */
        end
    endgenerate

    // The scrambler registers the datapath; the external encoder adds its own
    // register.  Keep the valid aligned with tx_data/tx_k (1 cycle).
    logic valid_q;

    always_ff @(posedge clk) begin
        if (rst) valid_q <= 1'b0;
        else     valid_q <= out_valid;
    end

    assign tx_data     = scr_sym;
    assign tx_k        = scr_k;
    assign tx_valid    = valid_q;
    assign tx_disp_rst = sr_pre_rst;
    assign frame_done = frame_done_i;
    assign busy       = busy_i;

endmodule
