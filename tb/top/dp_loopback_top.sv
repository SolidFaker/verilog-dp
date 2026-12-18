`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_loopback_top
//   Full source+sink integration for board-internal loopback and UVM:
//     - AXIS video in -> TX source top -> main-link symbols -> RX sink top
//       -> AXIS video out
//     - AUX master/slave share an internal wired-AND bus
//     - RX HPD drives TX HPD; sink capabilities are supplied as parameters
//
//   AUX timing defaults are simulation-friendly; set HALF_BIT_CLKS=50,
//   AUX_TIMEOUT_HALF_BITS=800, AUX_REPLY_DELAY_CLKS=2000, RD_SCALE=1 for
//   hardware-oriented builds.
// -----------------------------------------------------------------------------
module dp_loopback_top #(
    parameter int unsigned LANES       = 4,
    parameter int unsigned BPC         = 8,
    parameter int unsigned PPC         = 1,
    parameter int unsigned H_ACTIVE    = 16,
    parameter int unsigned V_ACTIVE    = 4,
    parameter int unsigned H_TOTAL     = 32,
    parameter int unsigned V_TOTAL     = 8,
    parameter int unsigned TU_SIZE     = 8,
    parameter int unsigned VALID_ROWS  = 5,
    parameter int unsigned FIFO_DEPTH  = 64,
    parameter int unsigned RXFC_DEPTH  = 1024,
    parameter logic [7:0]  VBID        = 8'h01,
    parameter logic [7:0]  MAUD        = 8'h55,
    parameter int unsigned DUMMY_ROWS  = 2,
    parameter int unsigned PIXEL_CLK_HZ = 25_000_000,
    parameter int unsigned LS_CLK_HZ    = 100_000_000,
    parameter int unsigned PHY_CLK_HZ   = LS_CLK_HZ,
    parameter logic [7:0]  MISC0       = 8'h00,
    parameter logic [7:0]  MISC1       = 8'h00,
    parameter int unsigned H_START      = 0,
    parameter int unsigned V_START      = 0,
    parameter int unsigned H_SYNC_WIDTH = 2,
    parameter int unsigned V_SYNC_WIDTH = 1,
    parameter bit          HSP          = 1'b1,
    parameter bit          VSP          = 1'b1,
    // Link/AUX (simulation-friendly defaults)
    parameter int unsigned SRC_MAX_RATE  = 2,
    parameter int unsigned SRC_MAX_LANES = LANES,
    parameter int unsigned AUX_HALF_BIT_CLKS = 4,
    parameter int unsigned AUX_TIMEOUT_HALF_BITS = 2000,
    parameter int unsigned AUX_REPLY_DELAY_CLKS = 200,
    parameter int unsigned CLK_HZ        = 100_000_000,
    parameter int unsigned RD_SCALE      = 100,
    parameter int unsigned CR_MAX_TRIES  = 5,
    parameter int unsigned EQ_MAX_TRIES  = 5
) (
    input  logic                     clk,
    input  logic                     rst,

    // Native VGA timing video input
    input  logic                     phy_clk,
    input  logic                     vid_pix_clk,
    input  logic                     vid_hsync,
    input  logic                     vid_vsync,
    input  logic                     vid_de,
    input  logic [PPC*48-1:0]     vid_pixel,
    input  logic [2:0]               vid_pix_cnt,

    // AXI4-Stream video output
    output logic                     m_axis_vid_tvalid,
    input  logic                     m_axis_vid_tready,
    output logic [3*BPC-1:0]         m_axis_vid_tdata,
    output logic                     m_axis_vid_tuser,
    output logic                     m_axis_vid_tlast,

    // Status / observability
    output logic                     tx_link_up,
    output logic                     tx_link_error,
    output logic                     tx_cfg_req,
    output logic [1:0]               tx_cfg_rate_sel,
    output logic [1:0]               tx_cfg_lane_count,
    output logic                     rx_link_up,
    output logic [2:0]               training_pattern,
    output logic                     hpd,
    output logic [LANES*10-1:0]      tx_sym,
    output logic                     tx_valid,
    output logic [7:0]               rx_misc0,
    output logic [7:0]               rx_vbid,
    output logic                     rx_msa_seen,
    output logic [15:0]              rx_msa_h_total,
    output logic [15:0]              rx_msa_v_total,
    output logic [15:0]              rx_msa_h_start,
    output logic [15:0]              rx_msa_v_start,
    output logic [15:0]              rx_msa_h_width,
    output logic [15:0]              rx_msa_v_height,
    output logic [14:0]              rx_msa_hsw,
    output logic [14:0]              rx_msa_vsw,
    output logic                     rx_msa_hsp,
    output logic                     rx_msa_vsp,
    output logic [23:0]              rx_msa_mvid,
    output logic [23:0]              rx_msa_nvid,
    output logic [15:0]              rx_adjust_req,
    output logic [7:0]               rx_link_bw,
    output logic [4:0]               rx_lane_count,
    output logic [7:0]               rx_downspread,
    output logic [7:0]               rx_cap_rev,
    output logic [7:0]               rx_cap_max_rate,
    output logic [7:0]               rx_cap_max_lanes,
    output logic [7:0]               rx_cap_downspread,
    output logic [7:0]               rx_cap_train_interval,
    output logic [31:0]              rx_sym_err,
    output logic [7:0]               rx_sink_status,
    output logic                     rx_link_changed_ever,
    output logic [7:0]               rx_coding_set,
    output logic                     link_policy_busy,
    output logic [7:0]               irq_status_reads,
    output logic                     irq_status_link_changed,
    output logic                     vga_overflow,
    output logic                     rx_phy_fifo_overflow,
    output logic [4:0]               rx_phy_fifo_level,
    output logic                     rx_pix_overflow,
    output logic                     rx_clk_unsupported,

    // EDID I2C-over-AUX read result (base + extension block)
    output logic                     edid_valid,
    output logic [127:0]             edid_data,
    output logic                     edid_error,
    output logic                     edid_checksum_ok,
    output logic                     edid_ext_checksum_ok,
    output logic [7:0]               edid_ext_count,
    output logic [127:0]             edid_ext_data,
    output logic                     edid_ext2_checksum_ok,
    output logic [127:0]             edid_ext2_data,

    input  logic                     irq_req,

    // Verification-only main-link error injection (0=off):
    //   1 = corrupt all training patterns (CR failure path)
    //   2 = corrupt EQ patterns only (CR passes, EQ/adjust-request path)
    input  logic [1:0]               link_err_inject,

    // Verification-only AUX fault injection: mask the sink's reply while the
    // source is reading EDID, forcing AUX timeout/retry and edid_error.
    input  logic                     aux_fault,
    // Verification-only: mask sink AUX replies during link policy/training.
    input  logic                     aux_fault_policy,
    // Verification-only: mask sink replies during the DPCD caps read.
    input  logic                     aux_fault_caps,
    // Verification-only: force AUX native reply type (1=NACK, 2=DEFER)
    input  logic [1:0]               aux_rsp_fault,

    // Verification-only DPCD write injection
    input  logic                     dpcd_wr_start,
    input  logic [19:0]              dpcd_wr_addr,
    input  logic [7:0]               dpcd_wr_data,
    input  logic                     dpcd_rd,
    input  logic                     dpcd_i2c,
    output logic                     dpcd_wr_busy,
    output logic                     dpcd_wr_done,
    output logic                     dpcd_wr_error,
    output logic [7:0]               dpcd_rdata,

    // Verification-only: EDID content fault (1=no ext, 2=bad base checksum)
    input  logic [1:0]               edid_fault,

    // Verification-only HPD fault injection: hold the source-side HPD low to
    // emulate an unplug/replug cycle.
    input  logic                     hpd_disconnect,

    // Sink capabilities (runtime; normally from DPCD reads)
    input  logic [1:0]               sink_max_rate,
    input  logic [2:0]               sink_max_lanes,
    input  logic                     sink_tps3,
    input  logic                     sink_tps4
);

    logic tx_aux_oe, tx_aux_tx;
    logic rx_aux_oe, rx_aux_tx;
    logic aux_bus;
    logic rx_hpd_out;
    logic [LANES*8-1:0]  tx_link_data;
    logic [LANES-1:0]    tx_link_k;
    logic [LANES*10-1:0] tx_link_raw;
    logic                tx_link_raw_sel;
    logic                tx_link_disp_rst;
    logic                tx_link_valid;
    logic [LANES*8-1:0]  rx_link_data;
    logic [LANES-1:0]    rx_link_k;
    logic [LANES-1:0]    rx_link_code_err;
    logic [LANES-1:0]    rx_link_disp_err;
    logic [LANES*10-1:0] rx_link_raw;
    logic                rx_link_valid;
    logic                rx_link_dec_valid;
    logic                edid_busy_tx;
    logic                policy_busy_tx;
    logic                aux_bus_raw;
    logic                tx_hpd_in;
    logic                caps_active_tx;


    assign tx_hpd_in = hpd_disconnect ? 1'b0 : rx_hpd_out;

    // Wired-AND AUX bus (half-duplex).  Only one side drives at a time.
    assign aux_bus_raw = tx_aux_oe ? tx_aux_tx
                                   : (rx_aux_oe ? rx_aux_tx : 1'b1);
    // Fault injection: during EDID reads only, release the sink's reply so the
    // source AUX PHY times out (the link policy is idle while EDID is read).
    assign aux_bus = ((aux_fault && edid_busy_tx && !tx_aux_oe) ||
                      (aux_fault_policy && policy_busy_tx && !tx_aux_oe) ||
                      (aux_fault_caps && caps_active_tx && !tx_aux_oe))
                     ? 1'b1 : aux_bus_raw;

    dp_tx_top #(
        .LANES     (LANES),
        .BPC       (BPC),
        .PPC       (PPC),
        .H_ACTIVE  (H_ACTIVE),
        .V_ACTIVE  (V_ACTIVE),
        .H_TOTAL   (H_TOTAL),
        .V_TOTAL   (V_TOTAL),
        .TU_SIZE   (TU_SIZE),
        .VALID_ROWS(VALID_ROWS),
        .FIFO_DEPTH(FIFO_DEPTH),
        .VBID      (VBID),
        .MAUD      (MAUD),
        .DUMMY_ROWS(DUMMY_ROWS),
        .PIXEL_CLK_HZ(PIXEL_CLK_HZ),
        .LS_CLK_HZ (LS_CLK_HZ),
        .MISC0     (MISC0),
        .MISC1     (MISC1),
        .H_START      (H_START),
        .V_START      (V_START),
        .H_SYNC_WIDTH (H_SYNC_WIDTH),
        .V_SYNC_WIDTH (V_SYNC_WIDTH),
        .HSP          (HSP),
        .VSP          (VSP),
        .SRC_MAX_RATE (SRC_MAX_RATE),
        .SRC_MAX_LANES(SRC_MAX_LANES),
        .AUX_HALF_BIT_CLKS    (AUX_HALF_BIT_CLKS),
        .AUX_TIMEOUT_HALF_BITS(AUX_TIMEOUT_HALF_BITS),
        .CLK_HZ       (CLK_HZ),
        .RD_SCALE     (RD_SCALE),
        .CR_MAX_TRIES (CR_MAX_TRIES),
        .EQ_MAX_TRIES (EQ_MAX_TRIES)
    ) u_tx (
        .clk         (clk),
        .rst_in      (rst),
        .phy_clk    (phy_clk),
        .vid_pix_clk(vid_pix_clk),
        .vid_hsync  (vid_hsync),
        .vid_vsync  (vid_vsync),
        .vid_de     (vid_de),
        .vid_pixel  (vid_pixel),
        .vid_pix_cnt(vid_pix_cnt),
        .vga_overflow(vga_overflow),
        .aux_rx      (aux_bus),
        .aux_tx      (tx_aux_tx),
        .aux_oe      (tx_aux_oe),
        .hpd_in      (tx_hpd_in),
        .hpd_present (),
        .hpd_irq     (),
        .tx_data      (tx_link_data),
        .tx_k         (tx_link_k),
        .tx_raw       (tx_link_raw),
        .tx_raw_sel   (tx_link_raw_sel),
        .tx_disp_rst  (tx_link_disp_rst),
        .tx_valid     (tx_link_valid),
        .link_up     (tx_link_up),
        .link_error  (tx_link_error),
        .cfg_req     (tx_cfg_req),
        .cfg_rate_sel(tx_cfg_rate_sel),
        .cfg_lane_count(tx_cfg_lane_count),
        .cfg_ack     (tx_cfg_req), // loopback: PHY accepts immediately
        .training_pattern(training_pattern),
        .video_enable(),
        .frame_done  (),
        .busy        (),
        .blank_active(),
        .edid_valid  (edid_valid),
        .edid_data   (edid_data),
        .edid_error  (edid_error),
        .edid_checksum_ok    (edid_checksum_ok),
        .edid_ext_checksum_ok(edid_ext_checksum_ok),
        .edid_ext_count      (edid_ext_count),
        .edid_ext_data       (edid_ext_data),
        .edid_ext2_checksum_ok(edid_ext2_checksum_ok),
        .edid_ext2_data      (edid_ext2_data),
        .edid_busy           (edid_busy_tx),
        .link_policy_busy    (policy_busy_tx),
        .irq_status_reads    (irq_status_reads),
        .caps_active         (caps_active_tx),
        .test_dpcd_wr      (dpcd_wr_start),
        .test_dpcd_wr_addr (dpcd_wr_addr),
        .test_dpcd_wr_data (dpcd_wr_data),
        .test_dpcd_rd      (dpcd_rd),
        .test_dpcd_i2c     (dpcd_i2c),
        .test_dpcd_wr_busy (dpcd_wr_busy),
        .test_dpcd_wr_done (dpcd_wr_done),
        .test_dpcd_wr_error(dpcd_wr_error),
        .test_dpcd_rdata   (dpcd_rdata),
        .irq_status_link_changed (irq_status_link_changed)
    );

    dp_rx_top #(
        .LANES     (LANES),
        .BPC       (BPC),
        .H_ACTIVE  (H_ACTIVE),
        .V_ACTIVE  (V_ACTIVE),
        .H_TOTAL   (H_TOTAL),
        .V_TOTAL   (V_TOTAL),
        .RXFC_DEPTH(RXFC_DEPTH),
        .H_START      (H_START),
        .V_START      (V_START),
        .H_SYNC_WIDTH (H_SYNC_WIDTH),
        .V_SYNC_WIDTH (V_SYNC_WIDTH),
        .HSP          (HSP),
        .VSP          (VSP),
        .AUX_HALF_BIT_CLKS    (AUX_HALF_BIT_CLKS),
        .AUX_TIMEOUT_HALF_BITS(AUX_TIMEOUT_HALF_BITS),
        .AUX_REPLY_DELAY_CLKS (AUX_REPLY_DELAY_CLKS),
        .PIXEL_CLK_HZ(PIXEL_CLK_HZ),
        .LS_CLK_HZ (LS_CLK_HZ),
        .PHY_CLK_HZ(PHY_CLK_HZ)
    ) u_rx (
        .clk         (clk),
        .rst_in      (rst),
        .rx_data     (rx_link_data),
        .rx_k        (rx_link_k),
        .rx_code_err (rx_link_code_err),
        .rx_disp_err (rx_link_disp_err),
        .rx_raw      (rx_link_raw),
        .rx_valid    (rx_link_dec_valid),
        .phy_clk     (phy_clk),
        .phy_lanes_aligned (1'b1), // GT model: all lanes bonded
        .aux_rx      (aux_bus),
        .aux_tx      (rx_aux_tx),
        .aux_oe      (rx_aux_oe),
        .hpd_out     (rx_hpd_out),
        .irq_req     (irq_req),
        .aux_rsp_fault (aux_rsp_fault),
        .edid_fault  (edid_fault),        .sink_max_rate (sink_max_rate),
        .sink_max_lanes(sink_max_lanes),
        .sink_tps3   (sink_tps3),
        .sink_tps4   (sink_tps4),
        .m_axis_vid_tvalid(m_axis_vid_tvalid),
        .m_axis_vid_tready(m_axis_vid_tready),
        .m_axis_vid_tdata (m_axis_vid_tdata),
        .m_axis_vid_tuser (m_axis_vid_tuser),
        .m_axis_vid_tlast (m_axis_vid_tlast),
        .link_up     (rx_link_up),
        .misc0       (rx_misc0),
        .rx_vbid     (rx_vbid),
        .msa_seen    (rx_msa_seen),
        .msa_h_total (rx_msa_h_total),
        .msa_v_total (rx_msa_v_total),
        .msa_h_start (rx_msa_h_start),
        .msa_v_start (rx_msa_v_start),
        .msa_h_width (rx_msa_h_width),
        .msa_v_height(rx_msa_v_height),
        .msa_hsw     (rx_msa_hsw),
        .msa_vsw     (rx_msa_vsw),
        .msa_hsp     (rx_msa_hsp),
        .msa_vsp     (rx_msa_vsp),
        .msa_mvid    (rx_msa_mvid),
        .msa_nvid    (rx_msa_nvid),
        .dpcd_link_bw    (rx_link_bw),
        .dpcd_lane_count (rx_lane_count),
        .dpcd_downspread (rx_downspread),
        .cap_dpcd_rev    (rx_cap_rev),
        .cap_max_rate    (rx_cap_max_rate),
        .cap_max_lanes   (rx_cap_max_lanes),
        .cap_downspread  (rx_cap_downspread),
        .cap_train_interval (rx_cap_train_interval),
        .sym_err_count   (rx_sym_err),
        .dpcd_sink_status (rx_sink_status),
        .dpcd_link_changed_ever (rx_link_changed_ever),
        .dpcd_coding_set    (rx_coding_set),
        .lane_status (),
        .align_done  (),
        .adjust_req  (rx_adjust_req),
        .training_pattern(),
        .code_err    (),
        .disp_err    (),
        .phy_fifo_overflow(rx_phy_fifo_overflow),
        .phy_fifo_level   (rx_phy_fifo_level),
        .pix_overflow     (rx_pix_overflow),
        .clk_rec_unsupported(rx_clk_unsupported)
    );

    assign link_policy_busy = policy_busy_tx;

    // -------------------------------------------------------------------------
    // FPGA GT / PHY model (tb/models): DP IP pre-8b/10b -> GT 8b/10b -> link
    // -------------------------------------------------------------------------
    dp_gt_model #(
        .LANES (LANES)
    ) u_gt (
        .phy_clk      (phy_clk),
        .rst          (rst),
        .tx_data      (tx_link_data),
        .tx_k         (tx_link_k),
        .tx_valid     (tx_link_valid),
        .tx_raw       (tx_link_raw),
        .tx_raw_sel   (tx_link_raw_sel),
        .tx_disp_rst  (tx_link_disp_rst),
        .train_pattern(training_pattern),
        .err_inject   (link_err_inject),
        .gt_sym       (tx_sym),
        .gt_valid     (tx_valid),
        .rx_raw       (rx_link_raw),
        .rx_valid     (rx_link_valid),
        .rx_data      (rx_link_data),
        .rx_k         (rx_link_k),
        .rx_code_err  (rx_link_code_err),
        .rx_disp_err  (rx_link_disp_err),
        .rx_dec_valid (rx_link_dec_valid)
    );
    assign hpd      = rx_hpd_out;

endmodule
