`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_vga_frame_seq
//   Requests N complete VGA-timed frames from the VGA driver.  The driver
//   generates timing/pixels autonomously; the sequence only controls the count.
// -----------------------------------------------------------------------------
class dp_vga_frame_seq extends uvm_sequence #(dp_vga_frame_item);
    `uvm_object_utils(dp_vga_frame_seq)

    dp_env_cfg   cfg;
    int unsigned n_frames = 0;

    function new(string name = "dp_vga_frame_seq");
        super.new(name);
    endfunction

    virtual task body();
        dp_vga_frame_item item;
        item = dp_vga_frame_item::type_id::create("item");
        item.n_frames = (n_frames != 0) ? n_frames : cfg.num_frames;
        start_item(item);
        finish_item(item);
    endtask
endclass
