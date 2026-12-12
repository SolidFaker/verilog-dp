`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_edid_noext_test
//   Sink EDID advertises zero extension blocks.  The source must validate the
//   base block, accept the EDID, and report ext_count=0 with no extension
//   checksum flags set.
// -----------------------------------------------------------------------------
class dp_edid_noext_test extends dp_base_test;
    `uvm_component_utils(dp_edid_noext_test)

    function new(string name = "dp_edid_noext_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        cfg.num_frames = 0;
    endfunction

    virtual task run_stimulus();
        st.sink_max_rate  = cfg.sink_max_rate[1:0];
        st.sink_max_lanes = cfg.sink_max_lanes[2:0];
        st.sink_tps3      = cfg.sink_tps3;
        st.sink_tps4      = cfg.sink_tps4;
        st.edid_fault     = 2'd1; // ext_count=0, adjusted base checksum

        wait (st.rst == 1'b0);
        wait (st.tx_link_up && st.rx_link_up);
        wait (st.edid_valid || st.edid_error);

        dp_check(st.edid_valid && !st.edid_error, "EDID base block not accepted");
        dp_check(st.edid_checksum_ok, "base checksum not verified");
        dp_check(st.edid_ext_count == 8'h00,
                 $sformatf("ext_count=%0d expected 0", st.edid_ext_count));
        dp_check(!st.edid_ext_checksum_ok && !st.edid_ext2_checksum_ok,
                 "extension checksum flags set with no extensions");
        `uvm_info("EDID_NOEXT",
                  $sformatf("valid=%b ext_count=%0d checksum_ok=%b",
                            st.edid_valid, st.edid_ext_count,
                            st.edid_checksum_ok), UVM_NONE)
    endtask
endclass
