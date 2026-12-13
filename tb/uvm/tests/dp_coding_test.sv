`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_coding_test
//   Directed 8b/10b table verification: every data/K byte in both RD states is
//   encoded and decoded against the golden table; TPS4 header symbols and
//   invalid-symbol rejection are also checked (see tb/models/dp_coding_check.sv).
// -----------------------------------------------------------------------------
class dp_coding_test extends dp_base_test;
    `uvm_component_utils(dp_coding_test)

    function new(string name = "dp_coding_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        cfg.num_frames = 0;
    endfunction

    virtual task run_stimulus();
        wait (st.coding_done);
        dp_check(st.coding_fail == 1'b0,
                 "8b/10b encoder/decoder table check failed");
        `uvm_info("CODING", "8b/10b table check passed", UVM_NONE)
    endtask
endclass
