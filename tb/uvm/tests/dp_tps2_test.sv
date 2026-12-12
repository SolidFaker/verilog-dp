`timescale 1ns/1ps

class dp_tps2_test extends dp_base_test;
    `uvm_component_utils(dp_tps2_test)

    function new(string name = "dp_tps2_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        cfg.num_frames = 1;
        cfg.pattern    = 0;
        cfg.sink_tps4  = 1'b0;
        cfg.sink_tps3  = 1'b0;
    endfunction
endclass
