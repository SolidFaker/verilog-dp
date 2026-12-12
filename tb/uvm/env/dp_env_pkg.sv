`timescale 1ns/1ps

package dp_env_pkg;

    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import dp_uvm_pkg::*;
    import dp_vga_pkg::*;
    import dp_axis_video_pkg::*;
    import dp_link_pkg::*;

    `uvm_analysis_imp_decl(_in)
    `uvm_analysis_imp_decl(_out)

    `include "dp_top_scoreboard.sv"
    `include "dp_top_coverage.sv"
    `include "dp_top_env.sv"

endpackage
