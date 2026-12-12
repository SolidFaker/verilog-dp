`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_aux_defer_test
//   Negative test: the sink DEFERs every native AUX transaction during link
//   policy.  The master must retry the deferred transactions and eventually
//   report an error; the policy must end with link_up low.
// -----------------------------------------------------------------------------
class dp_aux_defer_test extends dp_base_test;
    `uvm_component_utils(dp_aux_defer_test)

    function new(string name = "dp_aux_defer_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        cfg.num_frames = 0;
    endfunction

    virtual task run_stimulus();
        st.aux_rsp_fault = 2'd2; // native DEFER
        wait (st.rst == 1'b0);
        wait (st.link_policy_busy == 1'b1);
        wait (st.link_policy_busy == 1'b0);
        repeat (1000) @(posedge vout.clk);

        dp_check(st.tx_link_up == 1'b0, "TX link up despite AUX DEFER");
        dp_check(st.training_pattern == 3'd0,
                 "training pattern left enabled after AUX DEFER");
        `uvm_info("AUX_DEFER",
                  $sformatf("policy gave up: tx_link=%b pattern=%0d",
                            st.tx_link_up, st.training_pattern), UVM_NONE)
        st.aux_rsp_fault = 2'd0;
    endtask
endclass
