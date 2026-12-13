`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rx_video_core
//   - SST 视频接收顶层：每 lane 10-bit 符号 -> 8b/10b 解码 -> 解扰
//     -> 多 lane 行解析 -> 像素解包
//   - 通过 dp_rx_blank 解析 VBlank/MSA，获得 VB-ID；VBlank 行不会进入视频
//     行解析器（按 V_ACTIVE 计数后门控）
//   - 输出为宽像素组（每拍最多 LANES 个像素）；像素组顺序与 TX 输入一致
//   - 假定各 lane 已对齐（顶层 v1 不做 deskew；deskew 由独立模块/测试覆盖）
// -----------------------------------------------------------------------------
module dp_rx_video_core #(
    parameter int unsigned LANES    = 4,
    parameter int unsigned BPC      = 8,
    parameter int unsigned H_ACTIVE = 16,
    parameter int unsigned V_ACTIVE = 4
) (
    input  logic                    clk,
    input  logic                    rst,
    input  logic                    start,

    // Main link input: pre-8b/10b decoded data/K (+ GT error flags)
    input  logic [LANES*8-1:0]      rx_dec_data,
    input  logic [LANES-1:0]        rx_dec_k,
    input  logic [LANES-1:0]        rx_code_err,
    input  logic [LANES-1:0]        rx_disp_err,
    input  logic                    rx_valid,

    // Recovered video stream (pixel groups)
    output logic                    out_valid,
    output logic [LANES*3*BPC-1:0]  out_data,
    output logic [2:0]              out_count,
    output logic                    pix_overflow,

    // Line-level debug/status
    output logic [LANES*8-1:0]      row_bytes,
    output logic [2:0]              row_len,
    output logic                    row_valid,
    output logic                    line_done,

    // Sideband / error status
    output logic [7:0]              vbid,
    output logic [7:0]              misc0,
    output logic                    msa_valid,
    output logic                    msa_seen,
    output logic [15:0]             msa_h_total,
    output logic [15:0]             msa_v_total,
    output logic [15:0]             msa_h_start,
    output logic [15:0]             msa_v_start,
    output logic [15:0]             msa_h_width,
    output logic [15:0]             msa_v_height,
    output logic [14:0]             msa_hsw,
    output logic [14:0]             msa_vsw,
    output logic                    msa_hsp,
    output logic                    msa_vsp,
    output logic [23:0]             msa_mvid,
    output logic [23:0]             msa_nvid,
    output logic [LANES-1:0]        code_err,
    output logic [LANES-1:0]        disp_err,

    // Decoded/descrambled symbol observability (UVM monitors / coverage)
    output logic                    sr_detect_any,
    output logic                    rx_dec_valid,
    output logic [LANES*8-1:0]      rx_data,
    output logic [LANES-1:0]        rx_k
);

    import dp_kcodes_pkg::*;

    localparam int unsigned LINE_BYTES = (H_ACTIVE * 3 * BPC) / 8;
    // The pixel unpack groups BYTES_PER_LANE data rows; the line must divide
    // evenly into LANES-byte rows and those rows into complete groups.
    localparam int unsigned RX_BYTES_PER_LANE =
        (dp_color_pkg::pix_per_lane(BPC) * 3 * BPC) / 8;

    initial begin
        if ((LINE_BYTES % LANES) != 0 ||
            ((LINE_BYTES / LANES) % RX_BYTES_PER_LANE) != 0)
            $error("dp_rx_video_core: H_ACTIVE/BPC/LANES must align to the pixel group (LINE_BYTES=%0d LANES=%0d BPL=%0d)",
                   LINE_BYTES, LANES, RX_BYTES_PER_LANE);
    end

    // -------------------------------------------------------------------------
    // Per-lane 8b/10b decode + descramble
    // -------------------------------------------------------------------------
    logic [LANES-1:0]    sr_detect;

    always_comb begin
        for (int unsigned l = 0; l < LANES; l++) begin
            sr_detect[l] = rx_dec_k[l] &&
                           (rx_dec_data[l*8 +: 8] == DP_CTRL_SR);
        end
    end

    logic [LANES*8-1:0]  des_data;
    logic [LANES-1:0]    des_k;

    assign sr_detect_any = |sr_detect;

    // SR confirmation: a single corrupted symbol must not look like the SR
    // sequence.  The source sends SR,BF,BF,SR (or four consecutive SR on a
    // spec-conformant source); require the 4-row window to match either.
    logic [3:0] sr_hist;
    logic [3:0] sr_win;
    logic       sr_confirm;

    assign sr_win     = {sr_hist[2:0], sr_detect_any};
    assign sr_confirm = (sr_win == 4'b1001) || (&sr_win);

    always_ff @(posedge clk) begin
        if (rst) sr_hist <= 4'd0;
        else if (rx_valid) sr_hist <= {sr_hist[2:0], sr_detect_any};
    end

    // The TX scrambler -> RX descrambler path is 3 clocks (scramble, encode,
    // decode).  Start the RX LFSR three clocks after the TX LFSR so the XOR
    // masks line up.  This mirrors the legacy full-chain testbench.
    logic [1:0] des_rst_cnt;
    logic       des_rst;

    always_ff @(posedge clk) begin
        if (rst) begin
            des_rst_cnt <= 2'd3;
        end else if (des_rst_cnt != 2'd0) begin
            des_rst_cnt <= des_rst_cnt - 2'd1;
        end
    end

    assign des_rst = rst | (des_rst_cnt != 2'd0);

    genvar gl;
    generate
        for (gl = 0; gl < LANES; gl++) begin : g_lane
            /* verilator lint_off PINCONNECTEMPTY */
            dp_descrambler #(
                .SPL (1)
            ) u_descrambler (
                .clk     (clk),
                .rst     (des_rst),
                .enable  (1'b1),
                .sr_reset(sr_detect[gl] && sr_confirm),
                .data_in (rx_dec_data[gl*8 +: 8]),
                .k_in    (rx_dec_k[gl]),
                .data_out(des_data[gl*8 +: 8]),
                .k_out   (des_k[gl]),
                .lfsr_o  ()
            );
            /* verilator lint_on PINCONNECTEMPTY */
        end
    endgenerate

    // The GT already registered the 8b/10b decode; only the descrambler
    // remains in the IP, so the valid is delayed by one cycle.
    logic valid_q;
    logic row_valid_dec;

    always_ff @(posedge clk) begin
        if (rst) valid_q <= 1'b0;
        else     valid_q <= rx_valid;
    end

    assign row_valid_dec = valid_q;

    // Video-sync qualifier: after link retraining the source starts sending
    // training patterns (D10.2/D11.0) before the sink has processed the
    // TRAINING_PATTERN_SET DPCD write, and those symbols arrive as ordinary
    // data bytes.  The source always restarts active video with an SR
    // sequence, so only accept data rows once an SR has been decoded.  This
    // prevents a burst of training symbols from being emitted as a bogus
    // video line during the retraining window.
    logic video_sync;

    logic row_valid_vid;
    assign row_valid_vid = row_valid_dec && video_sync;

    // -------------------------------------------------------------------------
    // VBlank/MSA parser and active-video gating
    // -------------------------------------------------------------------------
    logic [15:0] line_cnt;
    logic        blank_active_q;
    logic        blank_start;
    logic        blank_done;
    logic [7:0]  rx_vbid;
    logic        rx_msa_valid;

    // Sticky flag: the MSA has been decoded at least once since video_start.
    always_ff @(posedge clk) begin
        if (rst || start) msa_seen <= 1'b0;
        else if (rx_msa_valid) msa_seen <= 1'b1;
    end

    // Use the decoded MSA timing once available; fall back to the build-time
    // parameters for the first frame after reset/re-link.
    logic [15:0] v_active_eff;
    logic [31:0] line_bytes_calc;
    logic [15:0] line_bytes_eff;

    assign v_active_eff   = msa_seen ? msa_v_height : V_ACTIVE[15:0];
    assign line_bytes_calc = (msa_h_width * (3 * BPC)) >> 3;
    assign line_bytes_eff = msa_seen ? line_bytes_calc[15:0]
                                     : LINE_BYTES[15:0];

    // The last active line is followed by its per-line HBlank (VB-ID/Mvid/
    // Maud/dummy/BE).  Start the VBlank parser only after that HBlank's BE so
    // its first row is the vertical-blanking VB-ID, not the active-line one.
    logic hblank_end;
    assign blank_start = hblank_end && !blank_active_q &&
                         (line_cnt >= v_active_eff);

    // Once a confirmed SR sequence has opened the active-data path it stays
    // open: a source is not required to send SR before every frame.  It is
    // closed again by a NoVideoStream VB-ID (the idle pattern between
    // frames), so idle rows are never counted as video.
    // Only a NoVideoStream VB-ID that directly follows a BS row is the idle
    // pattern; pixel data can also contain 0x09, so position matters.
    logic prev_bs;
    logic idle_vbid;
    always_ff @(posedge clk) begin
        if (rst) prev_bs <= 1'b0;
        else if (row_valid_dec)
            prev_bs <= (&des_k) && (des_data[7:0] == DP_CTRL_BS);
    end
    assign idle_vbid = row_valid_dec && !(&des_k) && des_data[0] &&
                       des_data[3] && prev_bs;

    // One-cycle pulse at each confirmed active-video start: flush any idle
    // bytes that may have entered the pixel pipeline before video_sync closed.
    logic video_sync_q;
    logic video_start_pix;
    always_ff @(posedge clk) begin
        if (rst) video_sync_q <= 1'b0;
        else     video_sync_q <= video_sync;
    end
    assign video_start_pix = video_sync && !video_sync_q;

    always_ff @(posedge clk) begin
        if (rst) begin
            video_sync <= 1'b0;
        end else if (sr_confirm) begin
            video_sync <= 1'b1;
        end else if (idle_vbid) begin
            video_sync <= 1'b0;
        end
    end

    always_ff @(posedge clk) begin
        if (rst || start) begin
            line_cnt      <= 16'd0;
            blank_active_q <= 1'b0;
        end else if (blank_start) begin
            line_cnt      <= 16'd0;
            blank_active_q <= 1'b1;
        end else if (blank_done) begin
            blank_active_q <= 1'b0;
        end else if (line_done && !blank_active_q) begin
            line_cnt <= line_cnt + 16'd1;
        end
    end

    /* verilator lint_off PINCONNECTEMPTY */
    dp_rx_blank #(
        .LANES (LANES)
    ) u_blank (
        .clk         (clk),
        .rst         (rst),
        .start       (blank_start),
        .sym         (des_data),
        .k           (des_k),
        .row_valid   (row_valid_dec),
        .vbid        (rx_vbid),
        .mvid_lo     (),
        .maud        (),
        .msa_mvid    (msa_mvid),
        .msa_nvid    (msa_nvid),
        .h_total     (msa_h_total),
        .v_total     (msa_v_total),
        .h_start     (msa_h_start),
        .v_start     (msa_v_start),
        .h_sync_width(msa_hsw),
        .v_sync_width(msa_vsw),
        .h_width     (msa_h_width),
        .v_height    (msa_v_height),
        .hsp         (msa_hsp),
        .vsp         (msa_vsp),
        .misc0       (misc0),
        .misc1       (),
        .msa_valid   (rx_msa_valid),
        .done        (blank_done)
    );
    /* verilator lint_on PINCONNECTEMPTY */

    assign vbid      = rx_vbid;
    assign msa_valid = rx_msa_valid;
    assign code_err  = rx_code_err;
    assign disp_err  = rx_disp_err;
    assign rx_dec_valid = row_valid_dec;
    assign rx_data   = des_data;
    assign rx_k      = des_k;

    // -------------------------------------------------------------------------
    // Line parser (active video only) -> pixel unpack
    // -------------------------------------------------------------------------
    logic [LANES*8-1:0] line_row_bytes;
    logic [2:0]         line_row_len;
    logic               line_row_valid;
    logic               line_done_i;

    dp_rx_line_unpack_ml #(
        .LANES (LANES)
    ) u_line_unpack (
        .clk             (clk),
        .rst             (rst),
        // Hold the line parser in sync-reset whenever the active-data path is
        // closed (idle pattern / retraining), so idle rows can never leak
        // into the next frame's byte count.
        .line_start      (!video_sync),
        .line_bytes      (line_bytes_eff),
        .sym             (des_data),
        .k               (des_k),
        // Suppress the idle NoVideoStream row itself (not just close the path
        // one cycle later) so it can never enter the pixel byte count.
        .row_valid       (row_valid_vid && !blank_active_q && !idle_vbid),
        .row_bytes       (line_row_bytes),
        .row_len         (line_row_len),
        .row_bytes_valid (line_row_valid),
        .line_done       (line_done_i),
        .hblank_end      (hblank_end)
    );

    assign row_bytes = line_row_bytes;
    assign row_len   = line_row_len;
    assign row_valid = line_row_valid;
    assign line_done = line_done_i;

    dp_rx_pixel_unpack_ml #(
        .LANES     (LANES),
        .BPC       (BPC),
        .FIFO_DEPTH(4096)
    ) u_pixel_unpack (
        .clk        (clk),
        // Flush any residual idle bytes once per confirmed video start.
        .rst        (rst || video_start_pix),
        .line_start (video_start_pix),
        .row_bytes  (line_row_bytes),
        .row_len    (line_row_len),
        .row_valid  (line_row_valid),
        .pixel_valid(out_valid),
        .pixel      (out_data),
        .pixel_count(out_count),
        .overflow   (pix_overflow)
    );

endmodule
