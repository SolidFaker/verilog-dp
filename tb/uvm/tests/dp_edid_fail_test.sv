`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_edid_fail_test
//   Negative test: the sink's AUX replies are masked while the source reads
//   EDID.  The AUX master must time out/retry and report an error, the EDID
//   reader must raise edid_error (never valid), and the main link must stay up.
// -----------------------------------------------------------------------------
class dp_edid_fail_test extends dp_base_test;
    `uvm_component_utils(dp_edid_fail_test)

    function new(string name = "dp_edid_fail_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        cfg.num_frames = 0;
    endfunction

    virtual task run_stimulus();
        // The fault is gated by the EDID reader's busy flag, so link training
        // and DPCD accesses are unaffected.
        st.aux_fault = 1'b1;

        wait (st.rst == 1'b0);
        wait (st.tx_link_up && st.rx_link_up);
        wait (st.edid_error || st.edid_valid);

        dp_check(st.edid_error == 1'b1, "EDID read did not report an error");
        dp_check(st.edid_valid == 1'b0, "EDID unexpectedly marked valid");
        dp_check(st.tx_link_up == 1'b1,
                 "main link dropped while only EDID replies were faulted");
        `uvm_info("EDID_FAIL",
                  $sformatf("edid_valid=%b edid_error=%b tx_link=%b",
                            st.edid_valid, st.edid_error, st.tx_link_up),
                  UVM_NONE)
        st.aux_fault = 1'b0;
    endtask
endclass
