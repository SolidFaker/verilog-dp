`timescale 1ns/1ps

class dp_corner_test extends dp_base_test;
    `uvm_component_utils(dp_corner_test)

    function new(string name = "dp_corner_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        cfg.pattern    = 2;
        cfg.num_frames = 2;
    endfunction
endclass
