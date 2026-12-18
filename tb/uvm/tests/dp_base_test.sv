`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_base_test
//   Common test skeleton:
//     - fetch cfg and virtual interfaces
//     - build the environment
//     - wait for link-up and EDID, then run a video sequence
//   Derived tests only configure/randomize cfg or override run_stimulus.
// -----------------------------------------------------------------------------
virtual class dp_base_test extends dp_uvm_base_test;
    dp_top_env               env;
    dp_env_cfg               cfg;
    virtual dp_vga_video_if  vin;
    virtual dp_axis_video_if vout;
    virtual dp_link_status_if st;

    function new(string name = "dp_base_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(dp_env_cfg)::get(this, "", "cfg", cfg))
            `uvm_fatal("NOCFG", "cfg not set")
        if (!uvm_config_db#(virtual dp_vga_video_if)::get(this, "", "vin", vin))
            `uvm_fatal("NOVIF", "vin not set")
        if (!uvm_config_db#(virtual dp_axis_video_if)::get(this, "", "vout", vout))
            `uvm_fatal("NOVIF", "vout not set")
        if (!uvm_config_db#(virtual dp_link_status_if)::get(this, "", "st", st))
            `uvm_fatal("NOVIF", "st not set")
        env = dp_top_env::type_id::create("env", this);
    endfunction

    task automatic check_msa_misc0();
        logic [7:0] exp;
        exp = {cfg.depth_code(), cfg.misc0[4:0]};
        dp_check(st.rx_misc0 == exp,
                 $sformatf("MSA MISC0=%h expected %h (depth=%0d)",
                           st.rx_misc0, exp, cfg.depth_code()));
    endtask

    // Recovered MSA timing (VID-01): every field must match what the TX sent.
    task automatic check_msa_timing();
        dp_check(st.rx_msa_seen == 1'b1, "RX never parsed an MSA");
        dp_check(st.rx_msa_h_total == cfg.h_total[15:0],
                 $sformatf("MSA HTotal=%0d expected %0d",
                           st.rx_msa_h_total, cfg.h_total));
        dp_check(st.rx_msa_v_total == cfg.v_total[15:0],
                 $sformatf("MSA VTotal=%0d expected %0d",
                           st.rx_msa_v_total, cfg.v_total));
        dp_check(st.rx_msa_h_start == cfg.h_start[15:0],
                 $sformatf("MSA HStart=%0d expected %0d",
                           st.rx_msa_h_start, cfg.h_start));
        dp_check(st.rx_msa_v_start == cfg.v_start[15:0],
                 $sformatf("MSA VStart=%0d expected %0d",
                           st.rx_msa_v_start, cfg.v_start));
        dp_check(st.rx_msa_h_width == cfg.h_active[15:0],
                 $sformatf("MSA HWidth=%0d expected %0d",
                           st.rx_msa_h_width, cfg.h_active));
        dp_check(st.rx_msa_v_height == cfg.v_active[15:0],
                 $sformatf("MSA VHeight=%0d expected %0d",
                           st.rx_msa_v_height, cfg.v_active));
        dp_check(st.rx_msa_hsw == cfg.h_sync_width[14:0],
                 $sformatf("MSA HSW=%0d expected %0d",
                           st.rx_msa_hsw, cfg.h_sync_width));
        dp_check(st.rx_msa_vsw == cfg.v_sync_width[14:0],
                 $sformatf("MSA VSW=%0d expected %0d",
                           st.rx_msa_vsw, cfg.v_sync_width));
        dp_check(st.rx_msa_hsp == cfg.hsp,
                 $sformatf("MSA HSP=%b expected %b", st.rx_msa_hsp, cfg.hsp));
        dp_check(st.rx_msa_vsp == cfg.vsp,
                 $sformatf("MSA VSP=%b expected %b", st.rx_msa_vsp, cfg.vsp));
        dp_check(st.rx_msa_nvid == cfg.msa_nvid,
                 $sformatf("MSA Nvid=%h expected %h",
                           st.rx_msa_nvid, cfg.msa_nvid));
        dp_check(st.rx_msa_mvid == cfg.msa_mvid,
                 $sformatf("MSA Mvid=%h expected %h",
                           st.rx_msa_mvid, cfg.msa_mvid));
    endtask

    // Sink capability advertisement (DPCD 0x000-0x003, 0x00E).
    task automatic check_dpcd_caps();
        logic [7:0] exp_rate, exp_lanes, exp_ds;
        case (cfg.sink_max_rate)
            0:       exp_rate = 8'h06; // RBR
            1:       exp_rate = 8'h0A; // HBR
            2:       exp_rate = 8'h14; // HBR2
            default: exp_rate = 8'h1E; // HBR3
        endcase
        exp_lanes = (cfg.sink_tps3 ? 8'h80 : 8'h00) |
                    cfg.sink_max_lanes[7:0];
        exp_ds    = (cfg.sink_tps4 ? 8'h80 : 8'h00) | 8'h01;
        dp_check(st.rx_cap_rev == 8'h14,
                 $sformatf("DPCD rev=%h expected 14", st.rx_cap_rev));
        dp_check(st.rx_cap_max_rate == exp_rate,
                 $sformatf("MAX_LINK_RATE=%h expected %h (sink_rate=%0d)",
                           st.rx_cap_max_rate, exp_rate, cfg.sink_max_rate));
        dp_check(st.rx_cap_max_lanes == exp_lanes,
                 $sformatf("MAX_LANE_COUNT=%h expected %h",
                           st.rx_cap_max_lanes, exp_lanes));
        dp_check(st.rx_cap_downspread == exp_ds,
                 $sformatf("MAX_DOWNSPREAD=%h expected %h",
                           st.rx_cap_downspread, exp_ds));
        dp_check(st.rx_cap_train_interval == 8'h01,
                 $sformatf("TRAINING_AUX_RD_INTERVAL=%h expected 01",
                           st.rx_cap_train_interval));
    endtask

    task automatic check_sink_status();
        // LINK_STATUS_CHANGED is set on align_done and cleared by the source's
        // 0x202..0x207 status read, so verify the event was observed.
        dp_check(st.rx_link_changed_ever == 1'b1,
                 "SINK_STATUS LINK_STATUS_CHANGED never asserted");
    endtask

    task automatic check_vbid();
        logic [7:0] exp;
        exp = cfg.vbid | 8'h01; // VBlank flag (bit0) is set in VBlank
        dp_check(st.rx_vbid == exp,
                 $sformatf("VB-ID=%h expected %h (bit0 VBlank must be set)",
                           st.rx_vbid, exp));
        dp_check(st.rx_vbid[7] == 1'b0,
                 $sformatf("VB-ID reserved bit7 unexpectedly set: %h", st.rx_vbid));
        dp_check(st.rx_vbid[6] == 1'b0,
                 $sformatf("VB-ID video-mute unexpectedly set: %h", st.rx_vbid));
    endtask

    task automatic check_no_symbol_errors();
        int unsigned total, limit;
        total = 0;
        for (int unsigned l = 0; l < 4; l++)
            total += st.rx_sym_err[l*8 +: 7];
        // A clean loopback link is expected to show zero symbol errors.  Any
        // allowance here would mask a systematic 8b/10b/deskew defect.
        limit = 0;
        dp_check(total <= limit,
                 $sformatf("unexpected symbol errors: total=%0d limit=%0d (%h)",
                           total, limit, st.rx_sym_err));
    endtask

    // Source-programmed DPCD link configuration (verified at the sink).
    task automatic check_dpcd_cfg();
        int unsigned r;
        logic [7:0]  bw;
        r = (cfg.sink_max_rate > 2) ? 2 : cfg.sink_max_rate; // SRC_MAX_RATE=2
        case (r)
            0:       bw = 8'h06; // RBR
            1:       bw = 8'h0A; // HBR
            2:       bw = 8'h14; // HBR2
            default: bw = 8'h1E; // HBR3
        endcase
        dp_check(st.rx_link_bw == bw,
                 $sformatf("DPCD LINK_BW_SET=%h expected %h (sink_rate=%0d)",
                           st.rx_link_bw, bw, cfg.sink_max_rate));
        dp_check(st.rx_lane_count == cfg.lanes[4:0],
                 $sformatf("DPCD LANE_COUNT_SET=%0d expected %0d",
                           st.rx_lane_count, cfg.lanes));
        dp_check(st.rx_downspread == 8'h00,
                 $sformatf("DPCD DOWNSPREAD_CTRL=%h expected 0",
                           st.rx_downspread));
        dp_check(st.rx_coding_set == 8'h01,
                 $sformatf("DPCD MAIN_LINK_CHANNEL_CODING_SET=%h expected 01",
                           st.rx_coding_set));
    endtask

    task automatic wait_link_and_edid();
        // Runtime sink capabilities are part of the UVM configuration.
        st.sink_max_rate  = cfg.sink_max_rate[1:0];
        st.sink_max_lanes = cfg.sink_max_lanes[2:0];
        st.sink_tps3      = cfg.sink_tps3;
        st.sink_tps4      = cfg.sink_tps4;

        wait (st.rst == 1'b0);
        wait (st.tx_link_up && st.rx_link_up);
        repeat (20) @(posedge vout.clk);
        dp_check(st.tx_valid == 1'b1,
                 "main-link idle pattern not active after link-up");

        dp_check(st.training_pattern == 3'd0,
                 $sformatf("training_pattern=%0d at video start",
                           st.training_pattern));
        dp_check(st.hpd == 1'b1, "HPD not present at video start");
        dp_check(st.rx_phy_fifo_overflow == 1'b0,
                 "RX PHY->core FIFO overflow (phy_clk faster than clk?)");
        dp_check(st.rx_pix_overflow == 1'b0,
                 "RX pixel-unpack/FEC FIFO overflow");
        dp_check(st.rx_clk_unsupported == 1'b0,
                 "RX stream clock recovery requires Mvid < Nvid");

        // EDID header: 00 FF FF FF FF FF FF 00
        wait (st.edid_valid || st.edid_error);
        dp_check(st.edid_valid && !st.edid_error, "EDID read failed");
        dp_check(st.edid_data[7:0]   == 8'h00 &&
                 st.edid_data[15:8]  == 8'hFF &&
                 st.edid_data[23:16] == 8'hFF &&
                 st.edid_data[31:24] == 8'hFF &&
                 st.edid_data[39:32] == 8'hFF &&
                 st.edid_data[47:40] == 8'hFF &&
                 st.edid_data[55:48] == 8'hFF &&
                 st.edid_data[63:56] == 8'h00,
                 "EDID header mismatch");
        // Full-block integrity: base checksum, CEA-861 extension #1 and the
        // DisplayID extension #2 (read through the I2C segment pointer 0x30).
        dp_check(st.edid_checksum_ok == 1'b1, "EDID base checksum failed");
        dp_check(st.edid_ext_count == 8'h02,
                 $sformatf("EDID extension count=%0d expected 2",
                           st.edid_ext_count));
        dp_check(st.edid_ext_checksum_ok == 1'b1,
                 "EDID extension #1 checksum failed");
        dp_check(st.edid_ext_data[7:0]   == 8'h02 && // CEA-861 tag
                 st.edid_ext_data[15:8]  == 8'h03,   // revision 3
                 "EDID extension #1 tag/revision mismatch");
        dp_check(st.edid_ext2_checksum_ok == 1'b1,
                 "EDID extension #2 checksum failed");
        dp_check(st.edid_ext2_data[7:0]   == 8'h70 && // DisplayID tag
                 st.edid_ext2_data[15:8]  == 8'h13,   // DisplayID 1.3
                 "EDID extension #2 tag/version mismatch");
    endtask

    virtual task run_stimulus();
        dp_vga_frame_seq seq;
        wait_link_and_edid();

        seq = dp_vga_frame_seq::type_id::create("seq");
        seq.cfg = cfg;
        seq.start(env.in_agent.sequencer);

        while (env.scb.out_lines < cfg.total_lines())
            @(posedge vout.clk);
        repeat (100) @(posedge vout.clk);
        dp_check(!env.link_agent.monitor.overflow_seen,
                 "VGA input FIFO overflow: source rate exceeds TU-pack load rate");
        check_msa_misc0();
        check_msa_timing();
        check_dpcd_cfg();
        check_dpcd_caps();
        check_no_symbol_errors();
        check_vbid();
        check_sink_status();
    endtask
endclass
