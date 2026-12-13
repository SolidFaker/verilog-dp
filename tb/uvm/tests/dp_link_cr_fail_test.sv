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
        bit seen_error = 1'b0;
        bit seen_retry = 1'b0;

        st.link_err_inject = 2'd1; // corrupt all training patterns

        wait (st.training_pattern != 3'd0);

        // Wait for the policy to exhaust its retries (not merely the first
        // attempt's TPS=0) and report link_error.
        fork
            begin wait (st.tx_link_error == 1'b1); seen_error = 1'b1; end
            repeat (20_000_000) @(posedge vout.clk);
        join_any
        disable fork;

        dp_check(seen_error, "policy never reported link_error after retries");
        dp_check(st.tx_link_up == 1'b0,
                 "TX link-up despite persistent CR corruption");
        dp_check(st.rx_link_up == 1'b0,
                 "RX link-up despite persistent CR corruption");

        // After the retry backoff the policy must try again.
        fork
            begin wait (st.training_pattern != 3'd0); seen_retry = 1'b1; end
            repeat (5_000_000) @(posedge vout.clk);
        join_any
        disable fork;
        dp_check(seen_retry, "policy did not retry after link_error");

        `uvm_info("LINK_FAIL",
                  $sformatf("policy gave up then retried: tx_link=%b rx_link=%b pattern=%0d",
                            st.tx_link_up, st.rx_link_up, st.training_pattern),
                  UVM_NONE)
    endtask
endclass
