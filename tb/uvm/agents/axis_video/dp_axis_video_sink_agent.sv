`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_axis_video_sink_agent
//   Passive video monitor + active tready (backpressure) driver for the
//   DUT's AXI4-Stream video output.
// -----------------------------------------------------------------------------
class dp_axis_video_sink_agent extends uvm_agent;
    `uvm_component_utils(dp_axis_video_sink_agent)

    dp_axis_line_monitor  monitor;
    dp_axis_ready_driver  ready_driver;

    function new(string name = "dp_axis_video_sink_agent", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        monitor      = dp_axis_line_monitor::type_id::create("monitor", this);
        ready_driver = dp_axis_ready_driver::type_id::create("ready_driver", this);
    endfunction
endclass
