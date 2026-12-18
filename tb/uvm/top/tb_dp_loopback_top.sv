`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// tb_dp_loopback_top
//   Top-level UVM harness only:
//     - interfaces + DUT + clock/reset
//     - configuration object and virtual interfaces into uvm_config_db
//     - run_test() selected by +UVM_TESTNAME
//   All agents/env/sequences/tests live in their own packages/files.
// -----------------------------------------------------------------------------
import uvm_pkg::*;
import dp_uvm_pkg::*;
import dp_axis_video_pkg::*;
import dp_link_pkg::*;
import dp_env_pkg::*;
import dp_sequences_pkg::*;
import dp_tests_pkg::*;

module tb_dp_loopback_top #(
    parameter int unsigned LANES       = 4,
    parameter int unsigned BPC         = 8,
    parameter int unsigned H_ACTIVE    = 640,
    parameter int unsigned V_ACTIVE    = 480,
    parameter int unsigned H_TOTAL     = 800,
    parameter int unsigned V_TOTAL     = 525,
    parameter int unsigned H_FP        = 16,
    parameter int unsigned H_SYNC      = 96,
    parameter int unsigned H_BP        = 48,
    parameter int unsigned V_FP        = 10,
    parameter int unsigned V_SYNC      = 2,
    parameter int unsigned V_BP        = 33,
    // MSA timing reflects the VGA source: sync leading edge at counter 0,
    // active starts after sync + back porch.
    parameter int unsigned H_START     = H_SYNC + H_BP,
    parameter int unsigned V_START     = V_SYNC + V_BP,
    parameter int unsigned H_SYNC_WIDTH = H_SYNC,
    parameter int unsigned V_SYNC_WIDTH = V_SYNC,
    parameter logic [7:0]  MISC0       = 8'h00,
    parameter logic [7:0]  VBID        = 8'h01,
    parameter int unsigned CLKS_PER_PIXEL = 4,
    parameter int unsigned PPC            = 1,
    // Stream (pixel) rate is PPC pixels per pix_clk: 100MHz/CLKS_PER_PIXEL.
    parameter int unsigned PIXEL_CLK_HZ = 100_000_000 / CLKS_PER_PIXEL,
    parameter int unsigned LS_CLK_HZ    = 100_000_000,
    parameter bit          H_POL       = 1'b0,
    parameter bit          V_POL       = 1'b0,
    parameter int unsigned TU_SIZE     = 64,
    parameter int unsigned VALID_ROWS  = 48,
    parameter int unsigned FIFO_DEPTH  = 8192,
    parameter int unsigned RXFC_DEPTH  = 16384,
    parameter int unsigned TIMEOUT_NS  = 200_000_000,
    parameter int unsigned AUX_HALF_BIT_CLKS = 4,
    parameter int unsigned AUX_TIMEOUT_HALF_BITS = 2000,
    parameter int unsigned AUX_REPLY_DELAY_CLKS = 200,
    parameter int unsigned RD_SCALE    = 100
);
    // DP 2.0 2.2.3: f_Strm_Clk = Mvid/Nvid x f_LS_Clk, Nvid = 32768.
    localparam logic [23:0] MSA_NVID = 24'd32768;
    localparam longint unsigned MSA_MVID_CALC =
        (32768 * PIXEL_CLK_HZ + (LS_CLK_HZ / 2)) / LS_CLK_HZ;
    logic clk;
    logic pix_clk;
    logic rst;
    initial clk = 1'b0;
    always #5 clk = ~clk;

    // VGA pixel clock: independent source, period = CLKS_PER_PIXEL core clocks.
    initial pix_clk = 1'b0;
    always #(CLKS_PER_PIXEL * 5 * PPC) pix_clk = ~pix_clk;

    // PHY parallel-symbol clock: independent, same nominal rate as the core
    // (a fixed phase offset models the asynchronous boundary; no ppm drift).
    logic phy_clk;
    initial begin
        phy_clk = 1'b0;
        #2;
        forever #5 phy_clk = ~phy_clk;
    end

    dp_vga_video_if     vin(pix_clk);
    dp_axis_video_if    vout(clk);
    dp_link_status_if   st(clk);

    assign vin.rst  = rst;
    assign vout.rst = rst;
    assign st.rst   = rst;

    dp_loopback_top #(
        .LANES(LANES), .BPC(BPC), .H_ACTIVE(H_ACTIVE), .V_ACTIVE(V_ACTIVE),
        .PPC(PPC),
        .H_TOTAL(H_TOTAL), .V_TOTAL(V_TOTAL), .TU_SIZE(TU_SIZE),
        .H_START(H_START), .V_START(V_START),
        .H_SYNC_WIDTH(H_SYNC_WIDTH), .V_SYNC_WIDTH(V_SYNC_WIDTH),
        .HSP(H_POL), .VSP(V_POL), .MISC0(MISC0), .VBID(VBID), .PIXEL_CLK_HZ(PIXEL_CLK_HZ), .LS_CLK_HZ(LS_CLK_HZ),
        .VALID_ROWS(VALID_ROWS), .FIFO_DEPTH(FIFO_DEPTH), .RXFC_DEPTH(RXFC_DEPTH),
        .AUX_HALF_BIT_CLKS(AUX_HALF_BIT_CLKS),
        .AUX_TIMEOUT_HALF_BITS(AUX_TIMEOUT_HALF_BITS),
        .AUX_REPLY_DELAY_CLKS(AUX_REPLY_DELAY_CLKS),
        .RD_SCALE(RD_SCALE)
    ) dut (
        .clk(clk), .rst(rst),
        .phy_clk(phy_clk),
        .vid_pix_clk(pix_clk),
        .vid_hsync(vin.hsync), .vid_vsync(vin.vsync),
        .vid_de(vin.de), .vid_pixel(vin.pixel[PPC*48-1:0]),
        .vid_pix_cnt(vin.pix_cnt),
        .m_axis_vid_tvalid(vout.tvalid), .m_axis_vid_tready(vout.tready),
        .m_axis_vid_tdata(vout.tdata[3*BPC-1:0]),
        .m_axis_vid_tuser(vout.tuser), .m_axis_vid_tlast(vout.tlast),
        .tx_link_up(st.tx_link_up), .tx_link_error(st.tx_link_error),
        .tx_cfg_req(st.tx_cfg_req), .tx_cfg_rate_sel(st.tx_cfg_rate_sel),
        .tx_cfg_lane_count(st.tx_cfg_lane_count),
        .rx_link_up(st.rx_link_up),
        .training_pattern(st.training_pattern), .hpd(st.hpd),
        .tx_sym(st.tx_sym[LANES*10-1:0]), .tx_valid(st.tx_valid),
        .edid_valid(st.edid_valid), .edid_data(st.edid_data),
        .edid_error(st.edid_error),
        .edid_checksum_ok(st.edid_checksum_ok),
        .edid_ext_checksum_ok(st.edid_ext_checksum_ok),
        .edid_ext_count(st.edid_ext_count),
        .edid_ext_data(st.edid_ext_data),
        .edid_ext2_checksum_ok(st.edid_ext2_checksum_ok),
        .edid_ext2_data(st.edid_ext2_data),
        .irq_req(st.irq_req),
        .link_err_inject(st.link_err_inject),
        .aux_fault(st.aux_fault),
        .aux_fault_policy(st.aux_fault_policy),
        .aux_fault_caps(st.aux_fault_caps),
        .aux_rsp_fault(st.aux_rsp_fault),
        .edid_fault(st.edid_fault),
        .dpcd_wr_start(st.dpcd_wr_start),
        .dpcd_wr_addr(st.dpcd_wr_addr),
        .dpcd_wr_data(st.dpcd_wr_data),
        .dpcd_rd(st.dpcd_rd),
        .dpcd_i2c(st.dpcd_i2c),
        .dpcd_wr_busy(st.dpcd_wr_busy),
        .dpcd_wr_done(st.dpcd_wr_done),
        .dpcd_wr_error(st.dpcd_wr_error),
        .dpcd_rdata(st.dpcd_rdata),
        .link_policy_busy(st.link_policy_busy),
        .irq_status_reads(st.irq_status_reads),
        .irq_status_link_changed(st.irq_status_link_changed),
        .hpd_disconnect(st.hpd_disconnect),
        .sink_max_rate(st.sink_max_rate), .sink_max_lanes(st.sink_max_lanes),
        .sink_tps3(st.sink_tps3), .sink_tps4(st.sink_tps4),
        .vga_overflow(st.vga_overflow),
        .rx_phy_fifo_overflow(st.rx_phy_fifo_overflow),
        .rx_phy_fifo_level(st.rx_phy_fifo_level),
        .rx_pix_overflow(st.rx_pix_overflow),
        .rx_clk_unsupported(st.rx_clk_unsupported),
        .rx_misc0(st.rx_misc0),
        .rx_vbid(st.rx_vbid),
        .rx_msa_seen(st.rx_msa_seen),
        .rx_msa_h_total(st.rx_msa_h_total),
        .rx_msa_v_total(st.rx_msa_v_total),
        .rx_msa_h_start(st.rx_msa_h_start),
        .rx_msa_v_start(st.rx_msa_v_start),
        .rx_msa_h_width(st.rx_msa_h_width),
        .rx_msa_v_height(st.rx_msa_v_height),
        .rx_msa_hsw(st.rx_msa_hsw),
        .rx_msa_vsw(st.rx_msa_vsw),
        .rx_msa_hsp(st.rx_msa_hsp),
        .rx_msa_vsp(st.rx_msa_vsp),
        .rx_msa_mvid(st.rx_msa_mvid),
        .rx_msa_nvid(st.rx_msa_nvid),
        .rx_adjust_req(st.rx_adjust_req),
        .rx_link_bw(st.rx_link_bw),
        .rx_lane_count(st.rx_lane_count),
        .rx_downspread(st.rx_downspread),
        .rx_cap_rev(st.rx_cap_rev),
        .rx_cap_max_rate(st.rx_cap_max_rate),
        .rx_cap_max_lanes(st.rx_cap_max_lanes),
        .rx_cap_downspread(st.rx_cap_downspread),
        .rx_cap_train_interval(st.rx_cap_train_interval),
        .rx_sym_err(st.rx_sym_err),
        .rx_sink_status(st.rx_sink_status),
        .rx_link_changed_ever(st.rx_link_changed_ever),
        .rx_coding_set(st.rx_coding_set)
    );

    dp_coding_check u_coding_check (
        .clk  (clk),
        .rst  (rst),
        .start(1'b1),
        .done (st.coding_done),
        .fail (st.coding_fail)
    );

`ifdef DUMP_FSDB
    initial begin
        string fsdb_name;
        if (!$value$plusargs("FSDB_NAME=%s", fsdb_name))
            fsdb_name = "wave.fsdb";
        $fsdbDumpfile(fsdb_name);
        $fsdbDumpvars(0, tb_dp_loopback_top);
    end
`endif


    initial begin
        rst = 1'b1;
        st.irq_req        = 1'b0;
        st.sink_max_rate  = 2'd2;
        st.sink_max_lanes = LANES[2:0];
        st.sink_tps3      = 1'b1;
        st.sink_tps4      = 1'b1;
        st.link_err_inject = 2'd0;
        st.aux_fault      = 1'b0;
        st.aux_fault_policy = 1'b0;
        st.aux_fault_caps = 1'b0;
        st.aux_rsp_fault  = 2'd0;
        st.edid_fault     = 2'd0;
        st.hpd_disconnect = 1'b0;
        repeat (20) @(negedge clk);
        rst = 1'b0;
    end

    initial begin
        dp_env_cfg cfg;
        cfg = dp_env_cfg::type_id::create("cfg");
        cfg.lanes      = LANES;
        cfg.sink_max_lanes = LANES;
        cfg.bpc        = BPC;
        cfg.h_active   = H_ACTIVE;
        cfg.v_active   = V_ACTIVE;
        cfg.h_total    = H_TOTAL;
        cfg.v_total    = V_TOTAL;
        cfg.h_fp       = H_FP;
        cfg.h_sync     = H_SYNC;
        cfg.h_bp       = H_BP;
        cfg.v_fp       = V_FP;
        cfg.v_sync     = V_SYNC;
        cfg.v_bp       = V_BP;
        cfg.h_start    = H_START;
        cfg.v_start    = V_START;
        cfg.h_sync_width = H_SYNC_WIDTH;
        cfg.v_sync_width = V_SYNC_WIDTH;
        cfg.hsp        = H_POL;
        cfg.vsp        = V_POL;
        cfg.misc0      = MISC0;
        cfg.vbid       = VBID;
        cfg.msa_mvid   = MSA_MVID_CALC[23:0];
        cfg.msa_nvid   = MSA_NVID;
        cfg.clks_per_pixel = CLKS_PER_PIXEL;
        cfg.ppc        = PPC;
        cfg.h_pol      = H_POL;
        cfg.v_pol      = V_POL;
        cfg.num_frames = 1;
        cfg.pattern    = 0;

        uvm_config_db#(dp_env_cfg)::set(null, "*", "cfg", cfg);
        uvm_config_db#(virtual dp_vga_video_if)::set(null, "*", "vin", vin);
        uvm_config_db#(virtual dp_axis_video_if)::set(null, "*", "vout", vout);
        uvm_config_db#(virtual dp_link_status_if)::set(null, "*", "st", st);

        run_test();
    end

    initial begin
        #(TIMEOUT_NS);
        $fatal(1, "tb_dp_loopback_top: GLOBAL TIMEOUT");
    end
endmodule
