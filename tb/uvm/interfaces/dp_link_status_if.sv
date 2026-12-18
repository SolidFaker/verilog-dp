`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_link_status_if
//   Passive/control-side observations for the DP top:
//   HPD/link-up/training state, encoded symbols, EDID read result, and the
//   runtime sink capabilities driven by the UVM tests.
// -----------------------------------------------------------------------------
interface dp_link_status_if(input logic clk);
    logic         rst;

    logic         tx_link_up;
    logic         tx_link_error;
    logic         tx_cfg_req;
    logic [1:0]   tx_cfg_rate_sel;
    logic [1:0]   tx_cfg_lane_count;
    logic         rx_link_up;
    logic         hpd;
    logic [2:0]   training_pattern;
    logic [39:0]  tx_sym;
    logic         tx_valid;

    logic         edid_valid;
    logic [127:0] edid_data;
    logic         edid_error;
    logic         edid_checksum_ok;
    logic         edid_ext_checksum_ok;
    logic [7:0]   edid_ext_count;
    logic [127:0] edid_ext_data;
    logic         edid_ext2_checksum_ok;
    logic [127:0] edid_ext2_data;

    // Control inputs driven by UVM tests
    logic         irq_req;
    logic [1:0]   sink_max_rate;
    logic [2:0]   sink_max_lanes;
    logic         sink_tps3;
    logic         sink_tps4;

    // Verification-only fault injection (see dp_loopback_top)
    logic [1:0]   link_err_inject = 2'd0;
    logic         aux_fault       = 1'b0;
    logic         aux_fault_policy= 1'b0;
    logic         aux_fault_caps = 1'b0;
    logic         link_policy_busy;
    logic [7:0]   irq_status_reads;
    logic         irq_status_link_changed;
    logic [1:0]   aux_rsp_fault = 2'd0;
    logic [1:0]   edid_fault    = 2'd0;
    logic         dpcd_wr_start = 1'b0;
    logic [19:0]  dpcd_wr_addr  = 20'h0;
    logic [7:0]   dpcd_wr_data  = 8'h0;
    logic         dpcd_rd       = 1'b0;
    logic         dpcd_i2c      = 1'b0;
    logic         dpcd_wr_busy;
    logic         dpcd_wr_done;
    logic         dpcd_wr_error;
    logic [7:0]   dpcd_rdata;
    logic         hpd_disconnect  = 1'b0;

    logic         vga_overflow;
    logic         rx_phy_fifo_overflow;
    logic [4:0]   rx_phy_fifo_level;
    logic         rx_pix_overflow;
    logic         rx_clk_unsupported;
    logic [7:0]   rx_misc0;
    logic [7:0]   rx_vbid;
    logic         rx_msa_seen;
    logic [15:0]  rx_msa_h_total;
    logic [15:0]  rx_msa_v_total;
    logic [15:0]  rx_msa_h_start;
    logic [15:0]  rx_msa_v_start;
    logic [15:0]  rx_msa_h_width;
    logic [15:0]  rx_msa_v_height;
    logic [14:0]  rx_msa_hsw;
    logic [14:0]  rx_msa_vsw;
    logic         rx_msa_hsp;
    logic         rx_msa_vsp;
    logic [23:0]  rx_msa_mvid;
    logic [23:0]  rx_msa_nvid;
    logic [15:0]  rx_adjust_req;
    logic [7:0]   rx_link_bw;
    logic [4:0]   rx_lane_count;
    logic [7:0]   rx_downspread;
    logic [7:0]   rx_cap_rev;
    logic [7:0]   rx_cap_max_rate;
    logic [7:0]   rx_cap_max_lanes;
    logic [7:0]   rx_cap_downspread;
    logic [7:0]   rx_cap_train_interval;
    logic [31:0]  rx_sym_err;
    logic [7:0]   rx_sink_status;
    logic         rx_link_changed_ever;
    logic [7:0]   rx_coding_set;
    logic         coding_done;
    logic         coding_fail;
endinterface
