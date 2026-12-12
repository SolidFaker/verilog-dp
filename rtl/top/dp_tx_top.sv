`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_top
//   User-facing DP 1.4 source top:
//     - AXI4-Stream video input (tuser = SOF, tlast = EOL)
//     - HPD input + three-wire AUX (aux_oe/aux_tx/aux_rx)
//     - AUX master + link policy/trainer + TPS1-4 generator
//     - Video core (frame ctrl / pixel pack / TU / blank / scramble / 8b10b)
//     - Training patterns and video symbols share the main-link output
//
//   Link-up sequence is automatic: HPD present -> policy reads DPCD and trains
//   the sink -> video_enable rises -> the AXIS source may start a frame.
// -----------------------------------------------------------------------------
module dp_tx_top #(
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
    parameter logic [7:0]  VBID        = 8'h03,
    parameter logic [7:0]  MAUD        = 8'h55,
    parameter int unsigned DUMMY_ROWS  = 2,
    parameter int unsigned PIXEL_CLK_HZ = 25_000_000,
    parameter int unsigned LS_CLK_HZ    = 100_000_000,
    parameter logic [7:0]  MISC0       = 8'h00,
    parameter logic [7:0]  MISC1       = 8'h00,
    parameter int unsigned H_START      = 0,
    parameter int unsigned V_START      = 0,
    parameter int unsigned H_SYNC_WIDTH = 2,
    parameter int unsigned V_SYNC_WIDTH = 1,
    parameter bit          HSP          = 1'b1,
    parameter bit          VSP          = 1'b1,
    // Link / AUX
    parameter int unsigned SRC_MAX_RATE  = 3,
    parameter int unsigned SRC_MAX_LANES = 4,
    parameter int unsigned AUX_HALF_BIT_CLKS = 50,
    parameter int unsigned AUX_TIMEOUT_HALF_BITS = 800,
    parameter int unsigned CLK_HZ        = 100_000_000,
    parameter int unsigned RD_SCALE      = 1,
    parameter int unsigned CR_MAX_TRIES  = 5,
    parameter int unsigned EQ_MAX_TRIES  = 5
) (
    input  logic                     clk,
    input  logic                     rst,

    // Native VGA timing video input (DE pixel rate = 1 per ce)
    input  logic                     phy_clk,
    input  logic                     vid_pix_clk,
    input  logic                     vid_hsync,
    input  logic                     vid_vsync,
    input  logic                     vid_de,
    input  logic [PPC*48-1:0]     vid_pixel,
    input  logic [2:0]               vid_pix_cnt,

    // AUX / HPD (board side)
    input  logic                     aux_rx,
    output logic                     aux_tx,
    output logic                     aux_oe,
    input  logic                     hpd_in,

    // Verification-only DPCD write injection
    input  logic                     test_dpcd_wr,
    input  logic [19:0]              test_dpcd_wr_addr,
    input  logic [7:0]               test_dpcd_wr_data,
    input  logic                     test_dpcd_rd,
    input  logic                     test_dpcd_i2c,
    output logic                     test_dpcd_wr_busy,
    output logic                     test_dpcd_wr_done,
    output logic                     test_dpcd_wr_error,
    output logic [7:0]               test_dpcd_rdata,
    output logic                     hpd_present,
    output logic                     hpd_irq,

    // Main link output: pre-8b/10b data/K (+ raw TPS4); 8b/10b is external
    output logic [LANES*8-1:0]       tx_data,
    output logic [LANES-1:0]         tx_k,
    output logic [LANES*10-1:0]      tx_raw,
    output logic                     tx_raw_sel,
    output logic                     tx_disp_rst,
    output logic                     tx_valid,

    // Status
    output logic                     link_up,
    output logic [2:0]               training_pattern,
    output logic                     video_enable,
    output logic                     frame_done,
    output logic                     busy,
    output logic                     blank_active,

    // EDID I2C-over-AUX read result (base block + extension block)
    output logic                     edid_valid,
    output logic [127:0]             edid_data,
    output logic                     edid_error,
    output logic                     edid_checksum_ok,
    output logic                     edid_ext_checksum_ok,
    output logic [7:0]               edid_ext_count,
    output logic [127:0]             edid_ext_data,
    output logic                     edid_ext2_checksum_ok,
    output logic [127:0]             edid_ext2_data,
    output logic                     edid_busy,
    output logic                     link_policy_busy,
    output logic [7:0]               irq_status_reads,
    output logic                     irq_status_link_changed,
    output logic                     caps_active,
    output logic                     vga_overflow
);

    // -------------------------------------------------------------------------
    // Native VGA timing -> elastic FIFO -> video core
    // -------------------------------------------------------------------------
    logic                 vid_valid;
    logic [PPC*48-1:0] vid_data;
    logic [2:0]           vid_count;
    logic                 vid_ready_core;
    logic                 frame_start;
    logic [31:0]          vga_level;

    assign video_enable = link_up && hpd_present && (training_pattern == 3'd0);

    // video_enable crosses into the PHY/video clock domain.
    logic video_enable_phy1, video_enable_phy2;
    always_ff @(posedge phy_clk or posedge rst) begin
        if (rst) begin
            video_enable_phy1 <= 1'b0;
            video_enable_phy2 <= 1'b0;
        end else begin
            video_enable_phy1 <= video_enable;
            video_enable_phy2 <= video_enable_phy1;
        end
    end

    dp_vga_in #(
        .WIDTH     (PPC*48),
        .PPC       (PPC),
        .FIFO_DEPTH(4096)
    ) u_vga_in (
        .core_clk   (phy_clk),
        .pix_clk    (vid_pix_clk),
        .rst        (rst),
        .enable     (video_enable_phy2),
        .hsync      (vid_hsync),
        .vsync      (vid_vsync),
        .de         (vid_de),
        .pix_cnt    (vid_pix_cnt),
        .pixel      (vid_pixel),
        .video_valid(vid_valid),
        .video_ready(vid_ready_core),
        .video_pixel(vid_data),
        .video_count(vid_count),
        .frame_start(frame_start),
        .overflow   (vga_overflow),
        .level      (vga_level)
    );

    /* verilator lint_off UNUSEDSIGNAL */
    logic unused_vga_level;
    assign unused_vga_level = ^vga_level;
    /* verilator lint_on UNUSEDSIGNAL */

    // Reset the video datapath while the link is training/not enabled.
    // SR insertion after re-enable re-aligns the scrambler/RD path.
    logic video_rst_phy;
    assign video_rst_phy = rst || !video_enable_phy2;

    // -------------------------------------------------------------------------
    // Video core
    // -------------------------------------------------------------------------
    logic [LANES*8-1:0]  video_tx_data;
    logic [LANES-1:0]    video_tx_k;
    logic                video_tx_valid;
    logic                video_tx_disp_rst;

    // MISC0[7:5] carries the component bit depth; derive it from BPC so the
    // MSA always advertises the actual pixel format (MISC0[4:0] stays user-set).
    localparam logic [7:0] MISC0_EFF =
        {dp_color_pkg::color_depth_code(BPC), MISC0[4:0]};

    dp_tx_video_core #(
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
        .MISC0     (MISC0_EFF),
        .MISC1     (MISC1),
        .H_START      (H_START),
        .V_START      (V_START),
        .H_SYNC_WIDTH (H_SYNC_WIDTH),
        .V_SYNC_WIDTH (V_SYNC_WIDTH),
        .HSP          (HSP),
        .VSP          (VSP)
    ) u_video (
        .clk         (phy_clk),
        .rst         (video_rst_phy),
        .start       (frame_start),
        .idle_enable (video_enable_phy2),
        .video_valid (vid_valid),
        .video_ready (vid_ready_core),
        .video_pixel (vid_data),
        .video_count (vid_count),
        .tx_data     (video_tx_data),
        .tx_k        (video_tx_k),
        .tx_valid    (video_tx_valid),
        .tx_disp_rst (video_tx_disp_rst),
        .frame_done  (frame_done),
        .busy        (busy),
        .blank_active(blank_active)
    );

    // -------------------------------------------------------------------------
    // HPD + AUX PHY + AUX master
    // -------------------------------------------------------------------------
    logic hpd_out_unused;

    dp_hpd #(
        // 2 ms present debounce, 0.5-2 ms IRQ window (DP HPD timing)
        .DEBOUNCE_CLKS  (CLK_HZ / 500),
        .IRQ_MIN_CLKS   (CLK_HZ / 2000),
        .IRQ_MAX_CLKS   (CLK_HZ / 500),
        .IRQ_WIDTH_CLKS (100000)
    ) u_hpd (
        .clk        (clk),
        .rst        (rst),
        .role_sink  (1'b0),
        .irq_req    (1'b0),
        .hpd_out    (hpd_out_unused),
        .hpd_in     (hpd_in),
        .hpd_present(hpd_present),
        .hpd_irq    (hpd_irq)
    );

    logic        phy_tx_wr_en;
    logic [7:0]  phy_tx_data;
    logic        phy_tx_full;
    logic        phy_rx_rd_en;
    logic [7:0]  phy_rx_data;
    logic        phy_rx_empty;
    logic        phy_busy;
    logic        phy_timeout;
    logic        phy_abort;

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
        .busy       (phy_busy),
        .abort_req  (phy_abort),
        .wait_reply (1'b1),
        .timeout    (phy_timeout)
    );

    logic         aux_start;
    logic         aux_write;
    logic         aux_i2c;
    logic [19:0]  aux_addr;
    logic [4:0]   aux_len;
    logic [127:0] aux_wdata;

    logic         pol_aux_start;
    logic         pol_aux_write;
    logic         pol_aux_i2c;
    logic [19:0]  pol_aux_addr;
    logic [4:0]   pol_aux_len;
    logic [127:0] pol_aux_wdata;

    // EDID reader request
    logic         edid_req_start;
    logic         edid_req_write;
    logic         edid_req_i2c;
    logic [19:0]  edid_req_addr;
    logic [4:0]   edid_req_len;
    logic [127:0] edid_req_wdata;
    logic         aux_busy;
    logic         aux_done;
    logic         aux_error;
    logic [127:0] aux_rdata;
    logic [4:0]   aux_rlen;

    dp_aux_master #(
        .MAX_LEN   (16),
        .RETRY_MAX (3)
    ) u_aux_master (
        .clk         (clk),
        .rst         (rst),
        .req_start   (aux_start),
        .req_write   (aux_write),
        .req_i2c     (aux_i2c),
        .req_addr    (aux_addr),
        .req_len     (aux_len),
        .req_wdata   (aux_wdata),
        .req_busy    (aux_busy),
        .req_done    (aux_done),
        .req_error   (aux_error),
        .rsp_rdata   (aux_rdata),
        .rsp_len     (aux_rlen),
        .phy_tx_wr_en(phy_tx_wr_en),
        .phy_tx_data (phy_tx_data),
        .phy_tx_full (phy_tx_full),
        .phy_rx_empty(phy_rx_empty),
        .phy_rx_data (phy_rx_data),
        .phy_rx_rd_en(phy_rx_rd_en),
        .phy_busy    (phy_busy),
        .phy_timeout (phy_timeout),
        .phy_abort   (phy_abort)
    );

    // -------------------------------------------------------------------------
    // Link policy / trainer / training-pattern generator
    // -------------------------------------------------------------------------
    logic       policy_start;
    logic       policy_busy;
    assign link_policy_busy = policy_busy;
    logic       policy_done;
    logic       policy_error;
    logic [1:0] rate_sel;
    logic [2:0] lane_count;
    logic       cfg_req;
    logic [1:0] cfg_rate_sel;
    logic [1:0] cfg_lane_count;
    logic [2:0] policy_pattern;
    logic       scramble_disable;
    logic       policy_started;
    logic       irq_status_retrain;

    // DPCD capability read (0x000-0x003) gates the link policy.
    logic       caps_valid, caps_busy, caps_done, caps_start, caps_clear;
    logic       irq_status_busy;
    logic [1:0] caps_max_rate;
    logic [2:0] caps_max_lanes;
    logic       caps_tps3, caps_tps4;
    logic       hpd_present_q;

    always_ff @(posedge clk) begin
        if (rst) hpd_present_q <= 1'b0;
        else     hpd_present_q <= hpd_present;
    end

    assign caps_clear = !hpd_present;
    assign caps_start = (hpd_present && !hpd_present_q) || irq_status_retrain;

    assign caps_active = caps_busy;
    assign policy_start = hpd_present && caps_valid && !caps_busy &&
                          !irq_status_busy && !policy_started && !policy_busy;

    always_ff @(posedge clk) begin
        if (rst || !hpd_present) begin
            policy_started <= 1'b0;
        end else if (caps_done) begin
            policy_started <= 1'b0;
        end else if (policy_start) begin
            policy_started <= 1'b1;
        end
    end

    dp_link_policy #(
        .SRC_MAX_RATE     (SRC_MAX_RATE),
        .SRC_MAX_LANES    (SRC_MAX_LANES),
        .CFG_TIMEOUT_CLKS (100000),
        .CLK_HZ           (CLK_HZ),
        .RD_SCALE         (RD_SCALE),
        .CR_MAX_TRIES     (CR_MAX_TRIES),
        .EQ_MAX_TRIES     (EQ_MAX_TRIES)
    ) u_policy (
        .clk            (clk),
        .rst            (rst),
        .start          (policy_start),
        .sink_max_rate  (caps_max_rate),
        .sink_max_lanes (caps_max_lanes),
        .sink_tps3      (caps_tps3),
        .sink_tps4      (caps_tps4),
        .rate_sel       (rate_sel),
        .lane_count     (lane_count),
        .cfg_req        (cfg_req),
        .cfg_rate_sel   (cfg_rate_sel),
        .cfg_lane_count (cfg_lane_count),
        .cfg_ack        (1'b1),
        .busy           (policy_busy),
        .done           (policy_done),
        .error          (policy_error),
        .pattern        (policy_pattern),
        .scramble_disable(scramble_disable),
        .aux_start      (pol_aux_start),
        .aux_write      (pol_aux_write),
        .aux_i2c        (pol_aux_i2c),
        .aux_addr       (pol_aux_addr),
        .aux_len        (pol_aux_len),
        .aux_wdata      (pol_aux_wdata),
        .aux_busy       (aux_busy),
        .aux_done       (aux_done),
        .aux_error      (aux_error),
        .aux_rdata      (aux_rdata),
        .aux_rlen       (aux_rlen)
    );

    logic link_up_q;

    // -------------------------------------------------------------------------
    // EDID I2C-over-AUX reader (after link-up; policy is idle then)
    // -------------------------------------------------------------------------

    dp_edid_reader #(
        .EDID_ADDR (20'h00050),
        .SEG_ADDR  (20'h00030),
        .LEN       (16),
        .BASE_BYTES(128),
        .MAX_EXT   (2)
    ) u_edid_reader (
        .clk       (clk),
        .rst       (rst),
        .start     (link_up_q && !edid_valid && !edid_error),
        .clear     (!hpd_present),
        .req_start (edid_req_start),
        .req_write (edid_req_write),
        .req_i2c   (edid_req_i2c),
        .req_addr  (edid_req_addr),
        .req_len   (edid_req_len),
        .req_wdata (edid_req_wdata),
        .req_busy  (aux_busy),
        .req_done  (aux_done),
        .req_error (aux_error),
        .rsp_rdata (aux_rdata),
        .rsp_len   (aux_rlen),
        .valid     (edid_valid),
        .data      (edid_data),
        .error     (edid_error),
        .busy      (edid_busy),
        .ext_count       (edid_ext_count),
        .checksum_ok     (edid_checksum_ok),
        .ext_checksum_ok (edid_ext_checksum_ok),
        .ext_data        (edid_ext_data),
        .ext2_checksum_ok(edid_ext2_checksum_ok),
        .ext2_data       (edid_ext2_data)
    );

    always_ff @(posedge clk) begin
        if (rst || !hpd_present) begin
            link_up_q <= 1'b0;
        end else if (policy_start) begin
            link_up_q <= 1'b0;
        end else if (policy_done) begin
            link_up_q <= 1'b1;
        end
    end

    assign link_up          = link_up_q;
    assign training_pattern = policy_pattern;

    // -------------------------------------------------------------------------
    // IRQ_HPD status read: read DPCD 0x205 before restarting training.
    // -------------------------------------------------------------------------
    logic         irq_status_req_start;
    logic         irq_status_req_write;
    logic         irq_status_req_i2c;
    logic [19:0]  irq_status_req_addr;
    logic [4:0]   irq_status_req_len;
    logic [127:0] irq_status_req_wdata;

    dp_irq_status_reader u_irq_status (
        .clk          (clk),
        .rst          (rst),
        .irq          (hpd_irq),
        .link_up      (link_up_q),
        .req_start    (irq_status_req_start),
        .req_write    (irq_status_req_write),
        .req_i2c      (irq_status_req_i2c),
        .req_addr     (irq_status_req_addr),
        .req_len      (irq_status_req_len),
        .req_wdata    (irq_status_req_wdata),
        .req_done     (aux_done),
        .req_error    (aux_error),
        .rsp_rdata    (aux_rdata),
        .busy         (irq_status_busy),
        .retrain      (irq_status_retrain),
        .link_changed (irq_status_link_changed),
        .read_count   (irq_status_reads)
    );

    logic         inj_req_start;
    logic         inj_req_write;
    logic         inj_req_i2c;
    logic [19:0]  inj_req_addr;
    logic [4:0]   inj_req_len;
    logic [127:0] inj_req_wdata;
    logic         inj_busy;

    dp_dpcd_wr_inject u_dpcd_wr (
        .clk       (clk),
        .rst       (rst),
        .start     (test_dpcd_wr),
        .rd        (test_dpcd_rd),
        .i2c       (test_dpcd_i2c),
        .addr      (test_dpcd_wr_addr),
        .data      (test_dpcd_wr_data),
        .rsp_rdata (aux_rdata),
        .req_start (inj_req_start),
        .req_write (inj_req_write),
        .req_i2c   (inj_req_i2c),
        .req_addr  (inj_req_addr),
        .req_len   (inj_req_len),
        .req_wdata (inj_req_wdata),
        .req_done  (aux_done),
        .req_error (aux_error),
        .busy      (inj_busy),
        .done      (test_dpcd_wr_done),
        .error     (test_dpcd_wr_error),
        .rdata     (test_dpcd_rdata)
    );
    assign test_dpcd_wr_busy = inj_busy;

    logic         caps_req_start;
    logic         caps_req_write;
    logic         caps_req_i2c;
    logic [19:0]  caps_req_addr;
    logic [4:0]   caps_req_len;
    logic [127:0] caps_req_wdata;

    dp_caps_reader u_caps (
        .clk       (clk),
        .rst       (rst),
        .start     (caps_start),
        .clear     (caps_clear),
        .req_start (caps_req_start),
        .req_write (caps_req_write),
        .req_i2c   (caps_req_i2c),
        .req_addr  (caps_req_addr),
        .req_len   (caps_req_len),
        .req_wdata (caps_req_wdata),
        .req_done  (aux_done),
        .req_error (aux_error),
        .rsp_rdata (aux_rdata),
        .busy      (caps_busy),
        .valid     (caps_valid),
        .done      (caps_done),
        .max_rate  (caps_max_rate),
        .max_lanes (caps_max_lanes),
        .tps3      (caps_tps3),
        .tps4      (caps_tps4)
    );

    assign aux_start = inj_busy ? inj_req_start :
                       (caps_busy ? caps_req_start :
                       (irq_status_busy ? irq_status_req_start :
                       (edid_busy ? edid_req_start : pol_aux_start)));
    assign aux_write = inj_busy ? inj_req_write :
                       (caps_busy ? caps_req_write :
                       (irq_status_busy ? irq_status_req_write :
                       (edid_busy ? edid_req_write : pol_aux_write)));
    assign aux_i2c   = inj_busy ? inj_req_i2c :
                       (caps_busy ? caps_req_i2c :
                       (irq_status_busy ? irq_status_req_i2c :
                       (edid_busy ? edid_req_i2c   : pol_aux_i2c)));
    assign aux_addr  = inj_busy ? inj_req_addr :
                       (caps_busy ? caps_req_addr :
                       (irq_status_busy ? irq_status_req_addr :
                       (edid_busy ? edid_req_addr  : pol_aux_addr)));
    assign aux_len   = inj_busy ? inj_req_len :
                       (caps_busy ? caps_req_len :
                       (irq_status_busy ? irq_status_req_len :
                       (edid_busy ? edid_req_len   : pol_aux_len)));
    assign aux_wdata = inj_busy ? inj_req_wdata :
                       (caps_busy ? caps_req_wdata :
                       (irq_status_busy ? irq_status_req_wdata :
                       (edid_busy ? edid_req_wdata : pol_aux_wdata)));

    logic [LANES*8-1:0]  train_data8;
    logic [LANES-1:0]    train_k;
    logic [LANES*10-1:0] train_raw;
    logic                train_raw_sel;
    logic                train_disp_rst;
    logic [LANES-1:0]    train_en;

    // Training pattern / lane count are slow control signals: synchronize
    // them into the PHY clock domain.
    logic [2:0] policy_pattern_phy, lane_count_phy;
    logic [2:0] pp_phy1, pp_phy2, lc_phy1, lc_phy2;
    always_ff @(posedge phy_clk or posedge rst) begin
        if (rst) begin
            pp_phy1 <= 3'd0; pp_phy2 <= 3'd0;
            lc_phy1 <= 3'd1; lc_phy2 <= 3'd1;
        end else begin
            pp_phy1 <= policy_pattern; pp_phy2 <= pp_phy1;
            lc_phy1 <= lane_count;     lc_phy2 <= lc_phy1;
        end
    end
    assign policy_pattern_phy = pp_phy2;
    assign lane_count_phy     = lc_phy2;

    dp_tx_training #(
        .LANES (LANES),
        .SPL   (1)
    ) u_training (
        .clk       (phy_clk),
        .rst       (rst),
        .pattern   (policy_pattern_phy),
        .lane_count(lane_count_phy),
        .start     (1'b0),
        .tx_data8  (train_data8),
        .tx_k      (train_k),
        .tx_raw    (train_raw),
        .tx_raw_sel(train_raw_sel),
        .tx_disp_rst(train_disp_rst),
        .tx_en     (train_en)
    );

    // -------------------------------------------------------------------------
    // Final pre-8b/10b link mux (PHY clock domain): training vs video/idle
    // -------------------------------------------------------------------------
    always_comb begin
        if (policy_pattern_phy != 3'd0) begin
            tx_data     = train_data8;
            tx_k        = train_k;
            tx_raw      = train_raw;
            tx_raw_sel  = train_raw_sel;
            tx_disp_rst = train_disp_rst;
            tx_valid    = |train_en;
        end else begin
            tx_data     = video_tx_data;
            tx_k        = video_tx_k;
            tx_raw      = '0;
            tx_raw_sel  = 1'b0;
            tx_disp_rst = video_tx_disp_rst;
            tx_valid    = video_tx_valid;
        end
    end

endmodule
