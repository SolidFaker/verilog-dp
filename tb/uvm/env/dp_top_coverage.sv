`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// Functional coverage collectors (line based)
// -----------------------------------------------------------------------------
class dp_top_coverage extends uvm_subscriber #(dp_video_line_item);
    `uvm_component_utils(dp_top_coverage)

    dp_env_cfg         cfg;
    dp_video_line_item item;

    covergroup cg_line;
        option.per_instance = 1;
        cp_user   : coverpoint item.user;
        cp_full   : coverpoint (item.count == cfg.h_active);
        cp_line0  : coverpoint (item.line == 0);
        cp_line_l : coverpoint (item.line == cfg.v_active - 1);
        cp_frame  : coverpoint item.frame {
            bins first = {0};
            bins more[] = {[1:15]};
        }
        cp_pix_zero: coverpoint (item.pixels[0] == 0);
        cp_pix_max : coverpoint (item.pixels[0] ==
                                 ((64'h1 << cfg.pixel_width()) - 64'h1));
        cp_pix_low : coverpoint (item.pixels[0] <
                                 ((64'h1 << cfg.pixel_width()) / 4));
        cp_pix_high: coverpoint (item.pixels[0] >
                                 ((64'h1 << cfg.pixel_width()) * 3 / 4));
    endgroup

    function new(string name = "dp_top_coverage", uvm_component parent = null);
        super.new(name, parent);
        cg_line = new();
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(dp_env_cfg)::get(this, "", "cfg", cfg))
            `uvm_fatal("NOCFG", "cfg not set")
    endfunction

    virtual function void write(dp_video_line_item t);
        item = t;
        cg_line.sample();
    endfunction
endclass

class dp_link_coverage extends uvm_subscriber #(dp_link_item);
    `uvm_component_utils(dp_link_coverage)

    dp_link_item item;

    covergroup cg_link;
        option.per_instance = 1;
        cp_pattern: coverpoint item.pattern {
            bins off  = {3'd0};
            bins tps1 = {3'd1};
            bins tps2 = {3'd2};
            bins tps3 = {3'd3};
            bins tps4 = {3'd4};
        }
        cp_tx_link: coverpoint item.tx_link_up;
        cp_rx_link: coverpoint item.rx_link_up;
        cp_hpd    : coverpoint item.hpd;
        cp_edid   : coverpoint item.edid_valid;
        cp_edid_err: coverpoint item.edid_error;
        cp_edid_ck: coverpoint item.edid_checksum_ok;
        cp_edid_eck: coverpoint item.edid_ext_checksum_ok;
        cp_edid_eck2: coverpoint item.edid_ext2_checksum_ok;
        cp_vga_ovf : coverpoint item.vga_overflow;
        cp_adjust  : coverpoint (item.adjust_req != 16'd0) {
            bins none = {1'b0};
            bins req  = {1'b1};
        }
        cp_edid_ext_cnt: coverpoint item.edid_ext_count {
            bins none = {8'd0};
            bins one  = {8'd1};
            bins two  = {8'd2};
            bins many = {[8'd2:8'd255]};
        }
    endgroup

    function new(string name = "dp_link_coverage", uvm_component parent = null);
        super.new(name, parent);
        cg_link = new();
    endfunction

    virtual function void write(dp_link_item t);
        item = t;
        cg_link.sample();
    endfunction
endclass
