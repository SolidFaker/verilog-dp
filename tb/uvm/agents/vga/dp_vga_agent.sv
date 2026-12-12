`timescale 1ns/1ps

class dp_vga_agent extends uvm_agent;
    `uvm_component_utils(dp_vga_agent)

    dp_vga_driver             driver;
    uvm_sequencer #(dp_vga_frame_item) sequencer;
    dp_vga_monitor            monitor;

    function new(string name = "dp_vga_agent", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        monitor = dp_vga_monitor::type_id::create("monitor", this);
        if (get_is_active() == UVM_ACTIVE) begin
            driver    = dp_vga_driver::type_id::create("driver", this);
            sequencer = uvm_sequencer#(dp_vga_frame_item)::type_id::create("sequencer", this);
        end
    endfunction

    virtual function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        if (get_is_active() == UVM_ACTIVE)
            driver.seq_item_port.connect(sequencer.seq_item_export);
    endfunction
endclass
