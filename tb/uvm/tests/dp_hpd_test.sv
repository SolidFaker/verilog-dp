`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_hpd_test
//   Sends one video frame, asserts IRQ_HPD, then verifies that the source
//   reads SINK_STATUS (0x205), drops the link and restarts training.  Video
//   recovery after re-training is covered separately by dp_hpd_video_test.
// -----------------------------------------------------------------------------
class dp_hpd_test extends dp_base_test;
    `uvm_component_utils(dp_hpd_test)

    function new(string name = "dp_hpd_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        cfg.num_frames   = 1;
        cfg.pattern      = 0;
        cfg.backpressure = 1'b0;
    endfunction

    virtual task run_stimulus();
        dp_vga_frame_seq seq1;
        wait_link_and_edid();

        seq1 = dp_vga_frame_seq::type_id::create("seq1");
        seq1.cfg = cfg;
        seq1.n_frames = 1;
        seq1.start(env.in_agent.sequencer);
        while (env.scb.out_lines < cfg.v_active)
            @(posedge vout.clk);

        // IRQ_HPD: sink pulls HPD low briefly; source must re-train.
        @(negedge vout.clk);
        st.irq_req = 1'b1;
        @(negedge vout.clk);
        st.irq_req = 1'b0;

        // IRQ_HPD must read the sink status and restart link training.
        wait (st.tx_link_up == 1'b0);
        repeat (50) @(posedge vout.clk);

        // The source must read DPCD SINK_STATUS (0x205) before retraining.
        dp_check(st.irq_status_reads != 8'd0,
                 "source did not read SINK_STATUS on IRQ_HPD");
        dp_check(st.irq_status_link_changed == 1'b1,
                 "sink did not report LINK_STATUS_CHANGED for the IRQ");
    endtask
endclass
