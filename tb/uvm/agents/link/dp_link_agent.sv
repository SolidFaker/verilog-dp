`timescale 1ns/1ps

class dp_link_agent extends uvm_agent;
    `uvm_component_utils(dp_link_agent)

    dp_link_monitor monitor;

    function new(string name = "dp_link_agent", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        monitor = dp_link_monitor::type_id::create("monitor", this);
    endfunction
endclass
