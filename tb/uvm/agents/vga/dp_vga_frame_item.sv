`timescale 1ns/1ps

class dp_vga_frame_item extends uvm_sequence_item;
    `uvm_object_utils(dp_vga_frame_item)

    rand int unsigned n_frames;

    function new(string name = "dp_vga_frame_item");
        super.new(name);
        n_frames = 1;
    endfunction
endclass
