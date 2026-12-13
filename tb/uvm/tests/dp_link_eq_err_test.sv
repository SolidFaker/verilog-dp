`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_link_eq_err_test
//   Negative test: CR patterns are clean, but every EQ pattern symbol is
//   corrupted.  CR_DONE must be reached, the sink must request voltage-swing/
//   pre-emphasis adjustments, the source must retry EQ, and the policy must
//   eventually fall back and give up with link_up low.
// -----------------------------------------------------------------------------
class dp_link_eq_err_test extends dp_base_test;
    `uvm_component_utils(dp_link_eq_err_test)

    function new(string name = "dp_link_eq_err_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        cfg.num_frames = 0;
    endfunction

    virtual task run_stimulus();
        bit seen_eq = 1'b0;
        bit seen_adjust = 1'b0;
        bit seen_retry = 1'b0;

        st.link_err_inject = 2'd2; // corrupt EQ patterns only

        wait (st.training_pattern != 3'd0);
        fork
            // Track that CR passed and the policy entered EQ training while
            // waiting for the policy to exhaust its retries.
            forever @(posedge vout.clk) begin
                if (st.training_pattern >= 3'd2) seen_eq = 1'b1;
                if (st.rx_adjust_req != 16'd0) seen_adjust = 1'b1;
            end
            wait (st.tx_link_error == 1'b1);
            repeat (20_000_000) @(posedge vout.clk);
        join_any
        disable fork;

        dp_check(seen_eq, "policy never entered EQ training");
        dp_check(seen_adjust,
                 "sink never requested a voltage-swing/pre-emphasis adjustment");
        dp_check(st.tx_link_error == 1'b1,
                 "policy never reported link_error after retries");
        dp_check(st.tx_link_up == 1'b0,
                 "TX link-up despite persistent EQ corruption");

        fork
            begin wait (st.training_pattern != 3'd0); seen_retry = 1'b1; end
            repeat (5_000_000) @(posedge vout.clk);
        join_any
        disable fork;
        dp_check(seen_retry, "policy did not retry after link_error");

        `uvm_info("EQ_ERR",
                  $sformatf("policy gave up then retried: tx_link=%b rx_link=%b pattern=%0d",
                            st.tx_link_up, st.rx_link_up, st.training_pattern),
                  UVM_NONE)
    endtask
endclass
