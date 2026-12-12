`timescale 1ns/1ps

// IRQ_HPD then a second video frame after re-link: verifies that the RX
// rejects training symbols during retraining and resynchronises on the SR at
// the next frame start.
class dp_hpd_video_test extends dp_base_test;
    `uvm_component_utils(dp_hpd_video_test)
    function new(string name = "dp_hpd_video_test", uvm_component parent = null);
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
        seq1.cfg = cfg; seq1.n_frames = 1;
        seq1.start(env.in_agent.sequencer);
        while (env.scb.out_lines < cfg.v_active) @(posedge vout.clk);
        @(negedge vout.clk); st.irq_req = 1'b1;
        @(negedge vout.clk); st.irq_req = 1'b0;
        wait (st.tx_link_up == 1'b0);
        wait (st.tx_link_up && st.rx_link_up);
        repeat (200) @(posedge vout.clk);
        seq2 = dp_vga_frame_seq::type_id::create("seq2");
        seq2.cfg = cfg; seq2.n_frames = 1;
        seq2.start(env.in_agent.sequencer);
        while (env.scb.out_lines < cfg.total_lines()) @(posedge vout.clk);
        repeat (200) @(posedge vout.clk);
        dp_check(!env.link_agent.monitor.overflow_seen,
                 "VGA input FIFO overflow during HPD re-link");
        check_msa_misc0();
        check_msa_timing();
        check_dpcd_cfg();
        check_dpcd_caps();
        check_no_symbol_errors();
        check_vbid();
        check_sink_status();
    endtask
endclass
