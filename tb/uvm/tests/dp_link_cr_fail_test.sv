`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_link_cr_fail_test
//   Negative test: corrupt every training symbol during the CR phase.  The sink
//   never reaches CR_DONE, so the source must exhaust CR retries, fall back
//   through rates and lane counts, and finally give up with link_up low.
// -----------------------------------------------------------------------------
class dp_link_cr_fail_test extends dp_base_test;
    `uvm_component_utils(dp_link_cr_fail_test)

    function new(string name = "dp_link_cr_fail_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        cfg.num_frames = 0;
    endfunction

    virtual task run_stimulus();
        st.link_err_inject = 2'd1; // corrupt all training patterns

        // Wait for the policy to start training, then for it to finish.
        wait (st.training_pattern != 3'd0);
        fork
            wait (st.training_pattern == 3'd0);
            repeat (5_000_000) @(posedge vout.clk);
        join_any
        disable fork;

        dp_check(st.tx_link_up == 1'b0,
                 "TX link-up despite persistent CR corruption");
        dp_check(st.rx_link_up == 1'b0,
                 "RX link-up despite persistent CR corruption");
        dp_check(st.training_pattern == 3'd0,
                 "training pattern left enabled after policy gave up");
        `uvm_info("LINK_FAIL",
                  $sformatf("policy gave up: tx_link=%b rx_link=%b pattern=%0d",
                            st.tx_link_up, st.rx_link_up, st.training_pattern),
                  UVM_NONE)
    endtask
endclass
