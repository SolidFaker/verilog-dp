`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_hpd_multi_test
//   Performs two IRQ_HPD re-trains after complete frames and then delivers a
//   third frame.  Exercises repeated SINK_STATUS/caps reads, repeated video
//   resynchronisation and the AXIS output across multiple re-links.
// -----------------------------------------------------------------------------
class dp_hpd_multi_test extends dp_base_test;
    `uvm_component_utils(dp_hpd_multi_test)

    function new(string name = "dp_hpd_multi_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        cfg.num_frames   = 3;
        cfg.pattern      = 0;
        cfg.backpressure = 1'b0;
    endfunction

    task automatic pulse_irq_and_relink();
        @(negedge vout.clk); st.irq_req = 1'b1;
        @(negedge vout.clk); st.irq_req = 1'b0;
        wait (st.tx_link_up == 1'b0);
        wait (st.tx_link_up && st.rx_link_up);
        repeat (200) @(posedge vout.clk);
    endtask

    virtual task run_stimulus();
        dp_vga_frame_seq seq;
        wait_link_and_edid();

        for (int unsigned f = 0; f < 2; f++) begin
            seq = dp_vga_frame_seq::type_id::create($sformatf("seq%0d", f));
            seq.cfg = cfg;
            seq.n_frames = 1;
            seq.start(env.in_agent.sequencer);
            while (env.scb.out_lines < (f + 1) * cfg.v_active)
                @(posedge vout.clk);
            pulse_irq_and_relink();
        end

        seq = dp_vga_frame_seq::type_id::create("seq_last");
        seq.cfg = cfg;
        seq.n_frames = 1;
        seq.start(env.in_agent.sequencer);
        while (env.scb.out_lines < cfg.total_lines())
            @(posedge vout.clk);
        repeat (200) @(posedge vout.clk);

        dp_check(!env.link_agent.monitor.overflow_seen,
                 "VGA input FIFO overflow during multi-IRQ test");
        check_msa_misc0();
        check_msa_timing();
        check_vbid();
        check_sink_status();
        check_dpcd_cfg();
        check_dpcd_caps();
        check_no_symbol_errors();
        `uvm_info("HPD_MULTI",
                  $sformatf("out_lines=%0d, tx_link=%b",
                            env.scb.out_lines, st.tx_link_up), UVM_NONE)
    endtask
endclass
