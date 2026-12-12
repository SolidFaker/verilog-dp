`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_edid_badsum_test
//   One base-block byte is corrupted without updating the checksum.  The source
//   must reject the EDID (edid_error, valid=0) while the main link stays up.
// -----------------------------------------------------------------------------
class dp_edid_badsum_test extends dp_base_test;
    `uvm_component_utils(dp_edid_badsum_test)

    function new(string name = "dp_edid_badsum_test", uvm_component parent = null);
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
        st.edid_fault     = 2'd2; // corrupt base-block byte 0x08

        wait (st.rst == 1'b0);
        wait (st.tx_link_up && st.rx_link_up);
        wait (st.edid_valid || st.edid_error);

        dp_check(st.edid_error && !st.edid_valid,
                 "EDID with bad base checksum was accepted");
        dp_check(st.tx_link_up, "link dropped on EDID checksum error");
        `uvm_info("EDID_BADSUM",
                  $sformatf("valid=%b error=%b tx_link=%b",
                            st.edid_valid, st.edid_error, st.tx_link_up), UVM_NONE)
    endtask
endclass
