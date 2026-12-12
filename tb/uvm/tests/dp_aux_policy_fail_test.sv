`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_aux_policy_fail_test
//   Negative test: the sink's AUX replies are masked while the link policy is
//   running.  Every DPCD write/read must time out, the source must abort the
//   training attempt(s), fall back, and finish with link_up low.
// -----------------------------------------------------------------------------
class dp_aux_policy_fail_test extends dp_base_test;
    `uvm_component_utils(dp_aux_policy_fail_test)

    function new(string name = "dp_aux_policy_fail_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        cfg.num_frames = 0;
    endfunction

    virtual task run_stimulus();
        st.aux_fault_policy = 1'b1;

        wait (st.rst == 1'b0);
        wait (st.link_policy_busy == 1'b1);
        wait (st.link_policy_busy == 1'b0);
        repeat (1000) @(posedge vout.clk);

        dp_check(st.tx_link_up == 1'b0,
                 "TX link up despite AUX replies masked during policy");
        dp_check(st.training_pattern == 3'd0,
                 "training pattern left enabled after AUX policy failure");
        `uvm_info("AUX_POL_FAIL",
                  $sformatf("policy gave up: tx_link=%b pattern=%0d",
                            st.tx_link_up, st.training_pattern),
                  UVM_NONE)
        st.aux_fault_policy = 1'b0;
    endtask
endclass
