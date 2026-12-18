`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rx_top
//   User-facing DP 1.4 sink top:
//     - Main-link 10-bit symbol input
//     - Three-wire AUX + DPCD/EDID slave + HPD
//     - RX link training status mapped to DPCD 0x202-0x207
//     - Video core + frame controller + AXI4-Stream video output
//
//   video_enable rises after training_pattern_set is cleared and the RX link
//   trainer reports align_done.  The AXI4-Stream master uses tuser=SOF and
//   tlast=EOL with tvalid/tready backpressure.
// -----------------------------------------------------------------------------
module dp_rx_top #(
    parameter int unsigned LANES       = 4,
    parameter int unsigned BPC         = 8,
    parameter int unsigned H_ACTIVE    = 16,
    parameter int unsigned V_ACTIVE    = 4,
    parameter int unsigned H_TOTAL     = 32,
    parameter int unsigned V_TOTAL     = 8,
    parameter int unsigned RXFC_DEPTH  = 1024,
    parameter int unsigned H_START      = 0,
    parameter int unsigned V_START      = 0,
    parameter int unsigned H_SYNC_WIDTH = 2,
    parameter int unsigned V_SYNC_WIDTH = 1,
    parameter bit          HSP          = 1'b1,
    parameter bit          VSP          = 1'b1,
    parameter int unsigned AUX_HALF_BIT_CLKS = 50,
    parameter int unsigned AUX_TIMEOUT_HALF_BITS = 800,
    parameter int unsigned AUX_REPLY_DELAY_CLKS = 2000,
    // Nominal stream/link clock ratio for pre-MSA stream clock recovery
    parameter int unsigned PIXEL_CLK_HZ = 25_000_000,
    parameter int unsigned LS_CLK_HZ    = 100_000_000,
    // The RX video/training core runs on clk (LS clock).  The PHY->core FIFO
    // is asynchronous but cannot sustain a writer faster than the reader, so
    // phy_clk must be <= clk; equal nominal rates are the supported config.
    parameter int unsigned PHY_CLK_HZ   = LS_CLK_HZ,
    parameter int unsigned HPD_IRQ_WIDTH_CLKS  = 75_000 // 0.75 ms @100MHz
) (
    input  logic                     clk,
    input  logic                     rst_in,

    // Main link input: GT-decoded pre-8b/10b data/K (+ GT errors, raw TPS4)
    input  logic [LANES*8-1:0]       rx_data,
    input  logic [LANES-1:0]         rx_k,
    input  logic [LANES-1:0]         rx_code_err,
    input  logic [LANES-1:0]         rx_disp_err,
    input  logic [LANES*10-1:0]      rx_raw,
    input  logic                     rx_valid,
    input  logic                     phy_clk,
    // Asserted by the board PHY when all lanes are channel-bonded/deskewed.
    input  logic                     phy_lanes_aligned,

    // AUX / HPD (board side)
    input  logic                     aux_rx,
    output logic                     aux_tx,
    output logic                     aux_oe,
    output logic                     hpd_out,
    input  logic                     irq_req,

    // Verification-only AUX native reply fault (0=normal, 1=NACK, 2=DEFER)
    input  logic [1:0]               aux_rsp_fault,

    // Sink DPCD capability advertisement (board/panel configuration)
    input  logic [1:0]               sink_max_rate,
    input  logic [2:0]               sink_max_lanes,
    input  logic                     sink_tps3,
    input  logic                     sink_tps4,

    // Verification-only EDID content fault (0=normal, 1=no ext, 2=bad sum)
    input  logic [1:0]               edid_fault,

    // AXI4-Stream video output
    output logic                     m_axis_vid_tvalid,
    input  logic                     m_axis_vid_tready,
    output logic [3*BPC-1:0]         m_axis_vid_tdata,
    output logic                     m_axis_vid_tuser,
    output logic                     m_axis_vid_tlast,

    // Status
    output logic                     link_up,
    output logic [7:0]               misc0,
    output logic [7:0]               rx_vbid,
    output logic [7:0]               dpcd_link_bw,
    output logic [4:0]               dpcd_lane_count,
    output logic [7:0]               dpcd_downspread,
    output logic [7:0]               cap_dpcd_rev,
    output logic [7:0]               cap_max_rate,
    output logic [7:0]               cap_max_lanes,
    output logic [7:0]               cap_downspread,
    output logic [7:0]               cap_train_interval,
    output logic [7:0]               dpcd_sink_status,
    output logic                     dpcd_link_changed_ever,
    output logic [7:0]               dpcd_coding_set,
    output logic [31:0]              sym_err_count,
    output logic [11:0]              lane_status,
    output logic                     align_done,
    output logic [15:0]              adjust_req,
    output logic [7:0]               training_pattern,
    output logic [LANES-1:0]         code_err,
    output logic [LANES-1:0]         disp_err,

    // PHY->core clock-domain FIFO health (sticky overflow, read-side level)
    output logic                     phy_fifo_overflow,
    output logic [4:0]               phy_fifo_level,
    output logic                     pix_overflow,
    output logic                     clk_rec_unsupported,

    // Recovered MSA timing (registered): useful for sink-side timing regen
    output logic                     msa_seen,
    output logic [15:0]              msa_h_total,
    output logic [15:0]              msa_v_total,
    output logic [15:0]              msa_h_start,
    output logic [15:0]              msa_v_start,
    output logic [15:0]              msa_h_width,
    output logic [15:0]              msa_v_height,
    output logic [14:0]              msa_hsw,
    output logic [14:0]              msa_vsw,
    output logic                     msa_hsp,
    output logic                     msa_vsp,
    output logic [23:0]              msa_mvid,
    output logic [23:0]              msa_nvid
);

    // The RX symbol path runs on phy_clk and the pixel/status path crosses to
    // clk through CDC FIFOs/synchronizers, so phy_clk and clk may differ.

    // Per-domain reset synchronizers (async assert, sync de-assert).
    logic rst;      // clk domain
    logic rst_phy;  // phy_clk domain (PHY->core FIFO write side)

    dp_reset_sync u_rst_clk (.clk(clk),     .arst(rst_in), .srst(rst));
    dp_reset_sync u_rst_phy (.clk(phy_clk), .arst(rst_in), .srst(rst_phy));

    // The IP does not perform lane deskew itself; it relies on the GT's
    // channel bonding and requires the explicit PHY alignment indication.
    logic align_done_eff;
    logic align_done_eff_q;
    logic link_loss_evt;
    assign align_done_eff = align_done && phy_lanes_aligned;
    always_ff @(posedge clk) begin
        if (rst) align_done_eff_q <= 1'b0;
        else     align_done_eff_q <= align_done_eff;
    end

    // -------------------------------------------------------------------------
    // AUX PHY / slave / DPCD
    // -------------------------------------------------------------------------
    logic        phy_tx_wr_en;
    logic [7:0]  phy_tx_data;
    logic        phy_tx_full;
    logic        phy_rx_rd_en;
    logic [7:0]  phy_rx_data;
    logic        phy_rx_empty;

    /* verilator lint_off PINCONNECTEMPTY */
    logic aux_rx_stop;
    dp_aux_phy #(
        .HALF_BIT_CLKS    (AUX_HALF_BIT_CLKS),
        .TIMEOUT_HALF_BITS(AUX_TIMEOUT_HALF_BITS)
    ) u_aux_phy (
        .clk        (clk),
        .rst        (rst),
        .aux_rx     (aux_rx),
        .aux_tx     (aux_tx),
        .aux_oe     (aux_oe),
        .tx_wr_en   (phy_tx_wr_en),
        .tx_data    (phy_tx_data),
        .tx_full    (phy_tx_full),
        .rx_rd_en   (phy_rx_rd_en),
        .rx_data    (phy_rx_data),
        .rx_empty   (phy_rx_empty),
        .busy       (),
        .abort_req  (1'b0),
        .wait_reply (1'b0),
        .timeout    (),
        .rx_stop    (aux_rx_stop)
    );
    /* verilator lint_on PINCONNECTEMPTY */

    logic [19:0] dpcd_addr;
    logic        dpcd_wr;
    logic        dpcd_rd;
    logic [7:0]  dpcd_wdata;
    logic [7:0]  dpcd_rdata;
    logic        dpcd_wr_ok;

    dp_aux_slave #(
        .REPLY_DELAY_CLKS (AUX_REPLY_DELAY_CLKS)
    ) u_aux_slave (
        .clk         (clk),
        .rst         (rst),
        .phy_rx_empty(phy_rx_empty),
        .rx_stop     (aux_rx_stop),
        .phy_rx_data (phy_rx_data),
        .phy_rx_rd_en(phy_rx_rd_en),
        .phy_tx_wr_en(phy_tx_wr_en),
        .phy_tx_data (phy_tx_data),
        .phy_tx_full (phy_tx_full),
        .dpcd_addr   (dpcd_addr),
        .dpcd_wr     (dpcd_wr),
        .dpcd_rd     (dpcd_rd),
        .dpcd_wdata  (dpcd_wdata),
        .dpcd_rdata  (dpcd_rdata),
        .dpcd_wr_ok  (dpcd_wr_ok),
        .rsp_fault   (aux_rsp_fault),
        .edid_fault  (edid_fault)
    );

    logic [7:0]  link_bw_set;
    logic [4:0]  lane_count_set;
    logic [7:0]  training_pattern_set;
    logic [31:0] training_lane_set;
    logic [7:0]  downspread_ctrl;

    // DPCD capability bytes derived from the configured sink capabilities.
    logic [7:0] cap_rate_byte;
    logic [7:0] cap_lanes_byte;
    logic [7:0] cap_downspread_byte;
    always_comb begin
        case (sink_max_rate)
            2'd0:    cap_rate_byte = 8'h06; // RBR
            2'd1:    cap_rate_byte = 8'h0A; // HBR
            2'd2:    cap_rate_byte = 8'h14; // HBR2
            default: cap_rate_byte = 8'h1E; // HBR3
        endcase
        cap_lanes_byte      = {(sink_tps3 ? 1'b1 : 1'b0), 2'b00,
                               {2'b00, sink_max_lanes}};
        cap_downspread_byte = {(sink_tps4 ? 1'b1 : 1'b0), 6'b0, 1'b1};
    end

    dp_dpcd_slave u_dpcd (
        .clk                 (clk),
        .rst                 (rst),
        .addr                (dpcd_addr),
        .wr                  (dpcd_wr),
        .rd                  (dpcd_rd),
        .irq_changed         (irq_req || link_loss_evt),
        .cap_max_rate_byte   (cap_rate_byte),
        .cap_max_lanes_byte  (cap_lanes_byte),
        .cap_downspread_byte (cap_downspread_byte),
        .wdata               (dpcd_wdata),
        .rdata               (dpcd_rdata),
        .wr_ok               (dpcd_wr_ok),
        .link_bw_set         (link_bw_set),
        .lane_count_set      (lane_count_set),
        .training_pattern_set(training_pattern_set),
        .training_lane_set   (training_lane_set),
        .downspread_ctrl     (downspread_ctrl),
        .symbol_err_count    (sym_err_count),
        .cap_dpcd_rev        (cap_dpcd_rev),
        .cap_max_rate        (cap_max_rate),
        .cap_max_lanes       (cap_max_lanes),
        .cap_downspread      (cap_downspread),
        .cap_train_interval  (cap_train_interval),
        .sink_status         (dpcd_sink_status),
        .link_coding_set     (dpcd_coding_set),
        .link_changed_ever   (dpcd_link_changed_ever),
        .lane_status         (lane_status),
        .align_done          (align_done_eff),
        .adjust_req          (adjust_req)
    );

    assign training_pattern = training_pattern_set;

    // -------------------------------------------------------------------------
    // HPD (sink)
    // -------------------------------------------------------------------------
    dp_hpd #(
        .DEBOUNCE_CLKS  (1000),
        .IRQ_MIN_CLKS   (100),
        .IRQ_MAX_CLKS   (100000),
        .IRQ_WIDTH_CLKS (HPD_IRQ_WIDTH_CLKS)
    ) u_hpd (
        .clk        (clk),
        .rst        (rst),
        .role_sink  (1'b1),
        .irq_req    (irq_req || link_loss_evt),
        .hpd_out    (hpd_out),
        .hpd_in     (1'b0),
        .hpd_present(),
        .hpd_irq    ()
    );

    // -------------------------------------------------------------------------
    // RX link training checker -> DPCD status
    //   The whole symbol path (training + descramble/line/pixel unpack) runs
    //   in the recovered PHY clock domain; only slow configuration/status
    //   crosses to clk, and the decoded pixel stream crosses through an
    //   asynchronous FIFO.
    // -------------------------------------------------------------------------
    logic [LANES-1:0] rx_lane_valid;
    logic [LANES*8-1:0]  core_rx_data;
    logic [LANES-1:0]    core_rx_k;
    logic [LANES-1:0]    core_rx_code_err;
    logic [LANES-1:0]    core_rx_disp_err;
    logic [LANES*10-1:0] core_rx_raw;
    logic                core_rx_valid;

    assign core_rx_data     = rx_data;
    assign core_rx_k        = rx_k;
    assign core_rx_code_err = rx_code_err;
    assign core_rx_disp_err = rx_disp_err;
    assign core_rx_raw      = rx_raw;
    assign core_rx_valid    = rx_valid;
    assign rx_lane_valid    = {LANES{rx_valid}};
    assign code_err         = rx_code_err;
    assign disp_err         = rx_disp_err;

    // ---- configuration CDC: clk -> phy_clk ----
    logic [7:0] training_pattern_phy;
    logic [4:0] lane_count_phy;
    dp_sync_bus #(8) u_sync_tps (
        .clk(phy_clk), .rst(rst_phy), .d(training_pattern_set), .q(training_pattern_phy));
    dp_sync_bus #(5) u_sync_lanes (
        .clk(phy_clk), .rst(rst_phy), .d(lane_count_set), .q(lane_count_phy));
    logic [3:0] sym_err_clr_phy;
    dp_sync_bus #(4) u_sync_clr (
        .clk(phy_clk), .rst(rst_phy), .d(sym_err_clr), .q(sym_err_clr_phy));

    // ---- training checker (phy_clk) ----
    logic [11:0] lane_status_phy;
    logic        align_done_phy;
    logic [15:0] adjust_req_phy;

    dp_rx_link_train #(
        .LANES (LANES),
        .SPL   (1)
    ) u_rx_train (
        .clk                 (phy_clk),
        .rst                 (rst_phy),
        .lane_count_set      (lane_count_phy),
        .training_pattern_set(training_pattern_phy),
        .rx_data             (core_rx_data),
        .rx_k                (core_rx_k),
        .rx_code_err         (core_rx_code_err),
        .rx_disp_err         (core_rx_disp_err),
        .rx_raw              (core_rx_raw),
        .rx_valid            (rx_lane_valid),
        .lane_status         (lane_status_phy),
        .align_done          (align_done_phy),
        .adjust_req          (adjust_req_phy)
    );

    // ---- status CDC: phy_clk -> clk ----
    logic [11:0] lane_status_c;
    logic        align_done_c;
    logic [15:0] adjust_req_c;
    logic        rx_valid_c;
    dp_sync_bus #(12) u_sync_ls (
        .clk(clk), .rst(rst), .d(lane_status_phy), .q(lane_status_c));
    dp_sync_bus #(1) u_sync_align (
        .clk(clk), .rst(rst), .d(align_done_phy), .q(align_done_c));
    dp_sync_bus #(16) u_sync_adj (
        .clk(clk), .rst(rst), .d(adjust_req_phy), .q(adjust_req_c));
    dp_sync_bus #(1) u_sync_rxv (
        .clk(clk), .rst(rst), .d(rx_valid), .q(rx_valid_c));
    assign lane_status = lane_status_c;
    assign adjust_req  = adjust_req_c;
    assign align_done  = align_done_c;

    logic link_up_q;
    logic [16:0] link_loss_cnt;

    // Link-loss watchdog: ~1 ms without a valid PHY symbol, or a falling
    // align_done, drops link_up (and with it video_enable).
    localparam logic [16:0] LINK_LOSS_CLKS = 17'd100_000;

    always_ff @(posedge clk) begin
        if (rst || (training_pattern_set != 8'h00)) begin
            link_up_q    <= 1'b0;
            link_loss_cnt<= 17'd0;
        end else begin
            if (rx_valid_c) link_loss_cnt <= 17'd0;
            else if (link_loss_cnt != LINK_LOSS_CLKS)
                link_loss_cnt <= link_loss_cnt + 17'd1;

            if (!align_done_eff || (link_loss_cnt >= LINK_LOSS_CLKS))
                link_up_q <= 1'b0;
            else if (align_done_eff)
                link_up_q <= 1'b1;
        end
    end

    assign link_up = link_up_q;
    // Falling alignment during normal video (sustained errors) raises
    // LINK_STATUS_CHANGED and an IRQ_HPD; a source-initiated retrain
    // (training_pattern_set != 0) is not a link-loss event.
    assign link_loss_evt = align_done_eff_q && !align_done_eff &&
                           (training_pattern_set == 8'h00) && link_up_q;
    assign dpcd_link_bw     = link_bw_set;
    assign dpcd_lane_count  = lane_count_set;
    assign dpcd_downspread  = downspread_ctrl;

    // -------------------------------------------------------------------------
    // Video core (phy_clk domain, gated until training is complete)
    // -------------------------------------------------------------------------
    logic video_enable;
    logic video_enable_q;
    logic video_start;
    logic video_enable_phy, video_enable_phy_q, video_start_phy, video_rst_phy;

    assign video_enable = (training_pattern_set == 8'h00) && link_up_q;

    dp_sync_bus #(1) u_sync_ven (
        .clk(phy_clk), .rst(rst_phy), .d(video_enable), .q(video_enable_phy));
    always_ff @(posedge phy_clk or posedge rst_phy) begin
        if (rst_phy) video_enable_phy_q <= 1'b0;
        else         video_enable_phy_q <= video_enable_phy;
    end
    assign video_start_phy = video_enable_phy && !video_enable_phy_q;
    assign video_rst_phy   = rst_phy || !video_enable_phy;

    // Symbol error counters are kept in the PHY domain and synchronized to
    // clk as a status word for DPCD.
    logic [6:0]       sym_err_cnt_phy [0:LANES-1];
    logic [LANES-1:0] sym_err_valid_phy;
    logic [2:0]       sym_err_run_phy [0:LANES-1];
    logic [13:0]      err_holdoff_phy;
    logic [31:0]      sym_err_count_phy, sym_err_s1, sym_err_s2;
    logic             sr_detect_any;
    logic             vid_row_valid;
    logic             vid_blank_active;

    always_ff @(posedge phy_clk or posedge rst_phy) begin
        if (rst_phy) begin
            err_holdoff_phy <= 14'd0;
        end else if (video_start_phy || sr_detect_any) begin
            err_holdoff_phy <= 14'd8192;
        end else if (err_holdoff_phy != 14'd0) begin
            err_holdoff_phy <= err_holdoff_phy - 14'd1;
        end
    end

    genvar ge;
    generate
        for (ge = 0; ge < LANES; ge++) begin : g_sym_err
            always_ff @(posedge phy_clk or posedge rst_phy) begin
                if (rst_phy || sym_err_clr_phy[ge]) begin
                    sym_err_cnt_phy[ge]   <= 7'd0;
                    sym_err_valid_phy[ge] <= 1'b0;
                    sym_err_run_phy[ge]   <= 3'd0;
                end else if (video_enable_phy && rx_valid &&
                             (err_holdoff_phy == 14'd0) &&
                             (rx_code_err[ge] || rx_disp_err[ge])) begin
                    // Require a short burst of consecutive errors so isolated
                    // decoder transients at frame boundaries are not counted
                    // as symbol errors.
                    if (sym_err_run_phy[ge] != 3'd7)
                        sym_err_run_phy[ge] <= sym_err_run_phy[ge] + 3'd1;
                    if (sym_err_run_phy[ge] >= 3'd3) begin
                        sym_err_valid_phy[ge] <= 1'b1;
                        if (sym_err_cnt_phy[ge] != 7'h7F)
                            sym_err_cnt_phy[ge] <= sym_err_cnt_phy[ge] + 7'd1;
                    end
                end else begin
                    sym_err_run_phy[ge] <= 3'd0;
                end
            end
            assign sym_err_count_phy[ge*8 +: 8] =
                {sym_err_valid_phy[ge], sym_err_cnt_phy[ge]};
        end
    endgenerate

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            sym_err_s1 <= 32'd0;
            sym_err_s2 <= 32'd0;
        end else begin
            sym_err_s1 <= sym_err_count_phy;
            sym_err_s2 <= sym_err_s1;
        end
    end
    assign sym_err_count = sym_err_s2;

    logic video_rst;
    assign video_rst = rst || !video_enable;
    always_ff @(posedge clk) begin
        if (rst) video_enable_q <= 1'b0;
        else     video_enable_q <= video_enable;
    end
    assign video_start = video_enable && !video_enable_q;

    logic                     core_out_valid_phy;
    logic [LANES*3*BPC-1:0]   core_out_data_phy;
    logic [2:0]               core_out_count_phy;
    logic                     core_pix_overflow_phy;
    logic [7:0]               rx_vbid_phy, misc0_phy;
    logic                     rx_msa_seen_phy;
    logic [15:0]              rx_msa_h_total_phy, rx_msa_v_total_phy;
    logic [15:0]              rx_msa_h_start_phy, rx_msa_v_start_phy;
    logic [15:0]              rx_msa_h_width_phy, rx_msa_v_height_phy;
    logic [14:0]              rx_msa_hsw_phy, rx_msa_vsw_phy;
    logic                     rx_msa_hsp_phy, rx_msa_vsp_phy;
    logic [23:0]              rx_msa_mvid_phy, rx_msa_nvid_phy;

    logic                     core_out_valid;
    logic [LANES*3*BPC-1:0]   core_out_data;
    logic [2:0]               core_out_count;
    logic                     fc_fifo_overflow;
    logic                     core_pix_overflow;

    logic                     rx_msa_seen;
    logic [15:0]              rx_msa_h_total, rx_msa_v_total;
    logic [15:0]              rx_msa_h_start, rx_msa_v_start;
    logic [15:0]              rx_msa_h_width, rx_msa_v_height;
    logic [14:0]              rx_msa_hsw, rx_msa_vsw;
    logic                     rx_msa_hsp, rx_msa_vsp;
    logic [23:0]              rx_msa_mvid, rx_msa_nvid;

    /* verilator lint_off PINCONNECTEMPTY */
    dp_rx_video_core #(
        .LANES   (LANES),
        .BPC     (BPC),
        .H_ACTIVE(H_ACTIVE),
        .V_ACTIVE(V_ACTIVE)
    ) u_video (
        .clk        (phy_clk),
        .rst        (video_rst_phy),
        .start      (video_start_phy),
        .rx_dec_data(core_rx_data),
        .rx_dec_k   (core_rx_k),
        .rx_code_err(core_rx_code_err),
        .rx_disp_err(core_rx_disp_err),
        .rx_valid   (core_rx_valid && video_enable_phy),
        .out_valid  (core_out_valid_phy),
        .out_data   (core_out_data_phy),
        .out_count  (core_out_count_phy),
        .pix_overflow(core_pix_overflow_phy),
        .blank_active(vid_blank_active),
        .row_bytes  (),
        .row_len    (),
        .row_valid  (vid_row_valid),
        .line_done  (),
        .vbid       (rx_vbid_phy),
        .misc0      (misc0_phy),
        .msa_valid  (),
        .msa_seen   (rx_msa_seen_phy),
        .msa_h_total(rx_msa_h_total_phy),
        .msa_v_total(rx_msa_v_total_phy),
        .msa_h_start(rx_msa_h_start_phy),
        .msa_v_start(rx_msa_v_start_phy),
        .msa_h_width(rx_msa_h_width_phy),
        .msa_v_height(rx_msa_v_height_phy),
        .msa_hsw    (rx_msa_hsw_phy),
        .msa_vsw    (rx_msa_vsw_phy),
        .msa_hsp    (rx_msa_hsp_phy),
        .msa_vsp    (rx_msa_vsp_phy),
        .msa_mvid   (rx_msa_mvid_phy),
        .msa_nvid   (rx_msa_nvid_phy),
        .sr_detect_any(sr_detect_any),
        .code_err   (),
        .disp_err   (),
        .rx_dec_valid(),
        .rx_data    (),
        .rx_k       ()
    );
    /* verilator lint_on PINCONNECTEMPTY */

    // ---- video status CDC: phy_clk -> clk ----
    dp_sync_bus #(1)  u_sync_msa_seen (.clk(clk), .rst(rst), .d(rx_msa_seen_phy),   .q(rx_msa_seen));
    dp_sync_bus #(16) u_sync_ht (.clk(clk), .rst(rst), .d(rx_msa_h_total_phy),  .q(rx_msa_h_total));
    dp_sync_bus #(16) u_sync_vt (.clk(clk), .rst(rst), .d(rx_msa_v_total_phy),  .q(rx_msa_v_total));
    dp_sync_bus #(16) u_sync_hs (.clk(clk), .rst(rst), .d(rx_msa_h_start_phy),  .q(rx_msa_h_start));
    dp_sync_bus #(16) u_sync_vs (.clk(clk), .rst(rst), .d(rx_msa_v_start_phy),  .q(rx_msa_v_start));
    dp_sync_bus #(16) u_sync_hw (.clk(clk), .rst(rst), .d(rx_msa_h_width_phy),  .q(rx_msa_h_width));
    dp_sync_bus #(16) u_sync_vh (.clk(clk), .rst(rst), .d(rx_msa_v_height_phy), .q(rx_msa_v_height));
    dp_sync_bus #(15) u_sync_hsw(.clk(clk), .rst(rst), .d(rx_msa_hsw_phy),      .q(rx_msa_hsw));
    dp_sync_bus #(15) u_sync_vsw(.clk(clk), .rst(rst), .d(rx_msa_vsw_phy),      .q(rx_msa_vsw));
    dp_sync_bus #(1)  u_sync_hsp(.clk(clk), .rst(rst), .d(rx_msa_hsp_phy),      .q(rx_msa_hsp));
    dp_sync_bus #(1)  u_sync_vsp(.clk(clk), .rst(rst), .d(rx_msa_vsp_phy),      .q(rx_msa_vsp));
    dp_sync_bus #(24) u_sync_mv (.clk(clk), .rst(rst), .d(rx_msa_mvid_phy),     .q(rx_msa_mvid));
    dp_sync_bus #(24) u_sync_nv (.clk(clk), .rst(rst), .d(rx_msa_nvid_phy),     .q(rx_msa_nvid));
    dp_sync_bus #(8)  u_sync_vbid(.clk(clk), .rst(rst), .d(rx_vbid_phy),        .q(rx_vbid));
    dp_sync_bus #(8)  u_sync_misc(.clk(clk), .rst(rst), .d(misc0_phy),          .q(misc0));
    dp_sync_bus #(1)  u_sync_pixovf(.clk(clk), .rst(rst), .d(core_pix_overflow_phy), .q(core_pix_overflow));

    // ---- pixel stream CDC: phy_clk -> clk ----
    localparam int unsigned PIXF_W = LANES*3*BPC + 3;
    logic                pixf_empty, pixf_full, pixf_overflow;
    logic [PIXF_W-1:0]   pixf_rdata;
    logic [5:0]          pixf_level;

    dp_async_fifo #(
        .WIDTH  (PIXF_W),
        .ADDR_W (5)
    ) u_pix_fifo (
        .wclk     (phy_clk),
        .wrst     (rst_phy),
        .wr_en    (core_out_valid_phy && video_enable_phy && !pixf_full),
        .wr_data  ({core_out_count_phy, core_out_data_phy}),
        .full     (pixf_full),
        .overflow (pixf_overflow),
        .rclk     (clk),
        .rrst     (rst),
        .rd_en    (!pixf_empty),
        .rd_data  (pixf_rdata),
        .empty    (pixf_empty),
        .level    (pixf_level)
    );

    assign core_out_valid = !pixf_empty;
    assign core_out_data  = pixf_rdata[LANES*3*BPC-1:0];
    assign core_out_count = pixf_rdata[PIXF_W-1 -: 3];
    assign phy_fifo_overflow = pixf_overflow;
    assign phy_fifo_level    = pixf_level[4:0];
    assign pix_overflow      = core_pix_overflow | fc_fifo_overflow | pixf_overflow;


    // -------------------------------------------------------------------------
    // RX frame controller -> AXI4-Stream video out
    // -------------------------------------------------------------------------
    logic                     fc_out_valid;
    logic [LANES*3*BPC-1:0]   fc_out_data;
    logic [2:0]               fc_out_count;
    logic                     fc_hsync, fc_vsync, fc_frame_start;
    logic [15:0]              fc_x, fc_y;
    logic                     axis_vid_ready;

    // Default (pre-MSA) stream clock recovery values, DP 2.0 2.2.3
    localparam longint unsigned MVID_DEF_CALC =
        (32768 * PIXEL_CLK_HZ + (LS_CLK_HZ / 2)) / LS_CLK_HZ;
    localparam logic [23:0] MVID_DEFAULT = MVID_DEF_CALC[23:0];
    localparam logic [23:0] NVID_DEFAULT = 24'd32768;

    dp_rx_frame_ctrl #(
        .LANES     (LANES),
        .BPC       (BPC),
        .FIFO_DEPTH(RXFC_DEPTH)
    ) u_frame_ctrl (
        .clk         (clk),
        .rst         (video_rst),
        .start       (video_start),
        .out_ready   (axis_vid_ready),
        .h_total     (rx_msa_seen ? rx_msa_h_total : H_TOTAL[15:0]),
        .v_total     (rx_msa_seen ? rx_msa_v_total : V_TOTAL[15:0]),
        .h_start     (rx_msa_seen ? rx_msa_h_start : H_START[15:0]),
        .v_start     (rx_msa_seen ? rx_msa_v_start : V_START[15:0]),
        .h_width     (rx_msa_seen ? rx_msa_h_width : H_ACTIVE[15:0]),
        .v_height    (rx_msa_seen ? rx_msa_v_height : V_ACTIVE[15:0]),
        .h_sync_width(rx_msa_seen ? rx_msa_hsw : H_SYNC_WIDTH[14:0]),
        .v_sync_width(rx_msa_seen ? rx_msa_vsw : V_SYNC_WIDTH[14:0]),
        .hsp         (rx_msa_seen ? rx_msa_hsp : HSP),
        .vsp         (rx_msa_seen ? rx_msa_vsp : VSP),
        .mvid        (rx_msa_seen ? rx_msa_mvid : MVID_DEFAULT),
        .nvid        (rx_msa_seen ? rx_msa_nvid : NVID_DEFAULT),
        .pix_valid   (core_out_valid && video_enable),
        .pix_data    (core_out_data),
        .pix_count   (core_out_count),
        .hsync       (fc_hsync),
        .vsync       (fc_vsync),
        .de          (fc_de),
        .x           (fc_x),
        .y           (fc_y),
        .frame_start (fc_frame_start),
        .out_valid   (fc_out_valid),
        .out_data    (fc_out_data),
        .out_count   (fc_out_count),
        .fifo_overflow(fc_fifo_overflow),
        .clk_unsupported(clk_rec_unsupported)
    );

    dp_axis_video_out #(
        .WIDTH (3*BPC),
        .LANES (LANES)
    ) u_axis_out (
        .clk           (clk),
        .rst           (video_rst),
        .vid_data      (fc_out_data),
        .vid_count     (fc_out_count),
        .vid_valid     (fc_out_valid),
        .vid_ready     (axis_vid_ready),
        .h_width       (rx_msa_seen ? rx_msa_h_width : H_ACTIVE[15:0]),
        .v_height      (rx_msa_seen ? rx_msa_v_height : V_ACTIVE[15:0]),
        .m_axis_tvalid (m_axis_vid_tvalid),
        .m_axis_tready (m_axis_vid_tready),
        .m_axis_tdata  (m_axis_vid_tdata),
        .m_axis_tuser  (m_axis_vid_tuser),
        .m_axis_tlast  (m_axis_vid_tlast)
    );

    // Recovered MSA timing observability
    assign msa_seen   = rx_msa_seen;
    assign msa_h_total = rx_msa_h_total;
    assign msa_v_total = rx_msa_v_total;
    assign msa_h_start = rx_msa_h_start;
    assign msa_v_start = rx_msa_v_start;
    assign msa_h_width = rx_msa_h_width;
    assign msa_v_height= rx_msa_v_height;
    assign msa_hsw    = rx_msa_hsw;
    assign msa_vsw    = rx_msa_vsw;
    assign msa_hsp    = rx_msa_hsp;
    assign msa_vsp    = rx_msa_vsp;
    assign msa_mvid   = rx_msa_mvid;
    assign msa_nvid   = rx_msa_nvid;

endmodule
