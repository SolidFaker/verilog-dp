`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rate_sweep_test
//   Runs the link policy at RBR, HBR and HBR2 by changing the sink capability
//   and re-training through IRQ_HPD.  Verifies the source programs the matching
//   DPCD LINK_BW_SET value at each rate.
// -----------------------------------------------------------------------------
class dp_rate_sweep_test extends dp_base_test;
    `uvm_component_utils(dp_rate_sweep_test)

    function new(string name = "dp_rate_sweep_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        cfg.num_frames = 0;
    endfunction

    task automatic retrain();
        // Respect the 2 ms minimum spacing between IRQ_HPD pulses.
        repeat (250_000) @(posedge vout.clk);
        @(negedge vout.clk); st.irq_req = 1'b1;
        @(negedge vout.clk); st.irq_req = 1'b0;
        wait (st.tx_link_up == 1'b0);
        wait (st.tx_link_up && st.rx_link_up);
        repeat (100) @(posedge vout.clk);
    endtask

    virtual task run_stimulus();
        // First link at RBR.
        cfg.sink_max_rate = 0;
        st.sink_max_rate = 0;
        wait (st.rst == 1'b0);
        wait (st.tx_link_up && st.rx_link_up);
        wait (st.edid_valid || st.edid_error);
        check_dpcd_cfg();

        // HBR, then HBR2, each via IRQ_HPD re-training.
        for (int unsigned r = 1; r <= 2; r++) begin
            cfg.sink_max_rate = r;
            st.sink_max_rate = r;
            retrain();
            dp_check(st.tx_link_up == 1'b1,
                     $sformatf("link not up after retrain at rate %0d", r));
            check_dpcd_cfg();
        end
        `uvm_info("RATE_SWEEP",
                  $sformatf("final DPCD LINK_BW_SET=%h rates 0..2 verified",
                            st.rx_link_bw), UVM_NONE)
    endtask
endclass
