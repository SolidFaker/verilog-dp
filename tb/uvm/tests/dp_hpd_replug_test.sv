`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_hpd_replug_test
//   Emulates an HPD unplug/replug after the first frame: the source must drop
//   the link, re-train on replug, re-synchronise video on the next frame's SR,
//   and deliver the second frame without pixel loss.
// -----------------------------------------------------------------------------
class dp_hpd_replug_test extends dp_base_test;
    `uvm_component_utils(dp_hpd_replug_test)

    function new(string name = "dp_hpd_replug_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        cfg.num_frames   = 2;
        cfg.pattern      = 0;
        cfg.backpressure = 1'b0;
    endfunction

    virtual task run_stimulus();
        dp_vga_frame_seq seq1, seq2;
        wait_link_and_edid();

        seq1 = dp_vga_frame_seq::type_id::create("seq1");
        seq1.cfg = cfg;
        seq1.n_frames = 1;
        seq1.start(env.in_agent.sequencer);

        while (env.scb.out_lines < cfg.v_active) @(posedge vout.clk);

        // Unplug: hold the source-side HPD low through the debounce window.
        @(negedge vout.clk); st.hpd_disconnect = 1'b1;
        wait (st.tx_link_up == 1'b0);
        repeat (2000) @(posedge vout.clk);
        dp_check(st.tx_link_up == 1'b0, "TX link up while HPD is low");
        dp_check(st.edid_valid == 1'b0,
                 "EDID valid not cleared while HPD is low");

        // Replug and wait for re-training + EDID re-read.
        @(negedge vout.clk); st.hpd_disconnect = 1'b0;
        wait (st.tx_link_up && st.rx_link_up);
        wait (st.edid_valid || st.edid_error);
        dp_check(st.edid_valid && !st.edid_error,
                 "EDID not re-read after replug");

        seq2 = dp_vga_frame_seq::type_id::create("seq2");
        seq2.cfg = cfg;
        seq2.n_frames = 1;
        seq2.start(env.in_agent.sequencer);

        while (env.scb.out_lines < cfg.total_lines()) @(posedge vout.clk);
        repeat (200) @(posedge vout.clk);
        dp_check(!env.link_agent.monitor.overflow_seen,
                 "VGA input FIFO overflow during replug");
        check_msa_misc0();
        check_msa_timing();
        check_dpcd_cfg();
        check_dpcd_caps();
        check_no_symbol_errors();
        check_vbid();
        check_sink_status();
        `uvm_info("HPD_REPLUG",
                  $sformatf("link recovered, out_lines=%0d", env.scb.out_lines),
                  UVM_NONE)
    endtask
endclass
