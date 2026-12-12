`timescale 1ns/1ps

class dp_smoke_test extends dp_base_test;
    `uvm_component_utils(dp_smoke_test)

    function new(string name = "dp_smoke_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction
endclass
