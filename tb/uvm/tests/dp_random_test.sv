`timescale 1ns/1ps

class dp_random_test extends dp_base_test;
    `uvm_component_utils(dp_random_test)

    function new(string name = "dp_random_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!cfg.randomize())
            `uvm_fatal("NORAND", "cfg randomization failed")
    endfunction
endclass
