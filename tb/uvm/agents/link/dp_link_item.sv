`timescale 1ns/1ps

class dp_link_item extends uvm_sequence_item;
    `uvm_object_utils(dp_link_item)

    logic [2:0] pattern;
    bit         tx_link_up;
    bit         rx_link_up;
    bit         hpd;
    bit         edid_valid;
    bit         edid_error;
    bit         edid_checksum_ok;
    bit         edid_ext_checksum_ok;
    logic [7:0] edid_ext_count;
    logic [127:0] edid_ext_data;
    bit         edid_ext2_checksum_ok;
    logic [127:0] edid_ext2_data;
    bit         vga_overflow;
    logic [15:0] adjust_req;

    function new(string name = "dp_link_item");
        super.new(name);
    endfunction
endclass
