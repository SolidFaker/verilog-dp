`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_caps_fail_test
//   Masks the sink's AUX replies while the source reads DPCD capabilities.
//   The caps reader must time out, fall back to its conservative defaults, and
//   still bring the link up and deliver video.
// -----------------------------------------------------------------------------
class dp_caps_fail_test extends dp_base_test;
    `uvm_component_utils(dp_caps_fail_test)

    function new(string name = "dp_caps_fail_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        cfg.num_frames   = 1;
        cfg.pattern      = 0;
        cfg.backpressure = 1'b0;
    endfunction

    virtual task run_stimulus();
        st.aux_fault_caps = 1'b1;
        super.run_stimulus();
        `uvm_info("CAPS_FAIL",
                  $sformatf("link/video recovered with default caps, tx_link=%b",
                            st.tx_link_up), UVM_NONE)
        st.aux_fault_caps = 1'b0;
    endtask
endclass
