`timescale 1ns/1ps

package dp_vga_pkg;

    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import dp_uvm_pkg::*;

    `include "dp_vga_frame_item.sv"
    `include "dp_vga_driver.sv"
    `include "dp_vga_monitor.sv"
    `include "dp_vga_agent.sv"

endpackage
