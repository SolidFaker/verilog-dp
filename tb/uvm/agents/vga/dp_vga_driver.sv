`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_vga_driver
//   Generates a continuous VGA-timed pixel stream:
//     - hsync/vsync/de/pixel with configured porches and polarity
//     - one pixel per `clks_per_pixel` clocks (ce)
//     - DE is high for exactly H_ACTIVE pixels per active line
//   The DUT input FIFO absorbs the DP datapath stalls, so the video stream is
//   never intermittently back-pressured.
// -----------------------------------------------------------------------------
class dp_vga_driver extends uvm_driver #(dp_vga_frame_item);
    `uvm_component_utils(dp_vga_driver)

    virtual dp_vga_video_if vif;
    dp_env_cfg              cfg;

    function new(string name = "dp_vga_driver", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual dp_vga_video_if)::get(this, "", "vin", vif))
            `uvm_fatal("NOVIF", "vin not set")
        if (!uvm_config_db#(dp_env_cfg)::get(this, "", "cfg", cfg))
            `uvm_fatal("NOCFG", "cfg not set")
    endfunction

    function logic [47:0] make_pixel(input int unsigned x,
                                     input int unsigned y,
                                     input int unsigned f);
        int unsigned r, g, b;
        logic [63:0] maskb, rv, gv, bv, out;
        maskb = (64'h1 << cfg.bpc) - 64'h1;
        case (cfg.pattern)
            1: begin
                r = $urandom_range(0, (1 << cfg.bpc) - 1);
                g = $urandom_range(0, (1 << cfg.bpc) - 1);
                b = $urandom_range(0, (1 << cfg.bpc) - 1);
            end
            2: begin
                r = ((x + y + f) & 1) ? ((1 << cfg.bpc) - 1) : 0;
                g = ((x ^ y) & 1) ? ((1 << cfg.bpc) - 1) : 0;
                b = ((x + f) & 1) ? ((1 << cfg.bpc) - 1) : 0;
            end
            3: begin
                r = (x & 1) ? ((1 << cfg.bpc) - 1) : 0;
                g = (y & 1) ? ((1 << cfg.bpc) - 1) : 0;
                b = ((x + y) & 1) ? ((1 << cfg.bpc) - 1) : 0;
            end
            default: begin
                r = 16 + x;
                g = 32 + y;
                b = 48 + x + y;
            end
        endcase
        rv = r & maskb;
        gv = g & maskb;
        bv = b & maskb;
        out = rv | (gv << cfg.bpc) | (bv << (2 * cfg.bpc));
        return out[47:0];
    endfunction

    task automatic drive_group(input int unsigned h0,
                               input int unsigned v,
                               input int unsigned f);
        logic hsync_w, vsync_w, active;
        logic [191:0] grp;
        int unsigned n;
        // One VGA pixel group per pixel clock (PPC pixels/clock).
        @(negedge vif.pix_clk);
        hsync_w = (h0 >= cfg.h_active + cfg.h_fp) &&
                  (h0 <  cfg.h_active + cfg.h_fp + cfg.h_sync);
        vsync_w = (v >= cfg.v_active + cfg.v_fp) &&
                  (v <  cfg.v_active + cfg.v_fp + cfg.v_sync);
        active  = (h0 < cfg.h_active) && (v < cfg.v_active);

        grp = '0;
        n   = 0;
        if (active) begin
            for (int unsigned i = 0; i < cfg.ppc; i++) begin
                if ((h0 + i) < cfg.h_active) begin
                    grp[i*48 +: 48] = make_pixel(h0 + i, v, f);
                    n++;
                end
            end
        end

        vif.hsync   = cfg.h_pol ? hsync_w : !hsync_w;
        vif.vsync   = cfg.v_pol ? vsync_w : !vsync_w;
        vif.de      = active;
        vif.pixel   = grp;
        vif.pix_cnt = n[2:0];
    endtask

    task automatic drive_frames(input int unsigned n_frames);
        int unsigned h, v, f;
        // Initial VSYNC pulse so the first DE edge starts a frame.
        for (int unsigned i = 0; i < cfg.v_sync; i++) begin
            @(negedge vif.pix_clk);
            vif.hsync = !cfg.h_pol;
            vif.vsync = cfg.v_pol;
            vif.de    = 1'b0;
            vif.pixel = '0;
        end

        for (f = 0; f < n_frames; f++) begin
            for (v = 0; v < cfg.v_total; v++) begin
                for (h = 0; h < cfg.h_total; h += cfg.ppc) begin
                    drive_group(h, v, f);
                end
            end
        end

        @(negedge vif.pix_clk);
        vif.de      = 1'b0;
        vif.pix_cnt = 3'd0;
        vif.hsync   = !cfg.h_pol;
        vif.vsync   = !cfg.v_pol;
    endtask

    virtual task run_phase(uvm_phase phase);
        dp_vga_frame_item req;
        wait (vif.rst == 1'b0);
        vif.hsync = !cfg.h_pol;
        vif.vsync = !cfg.v_pol;
        vif.de    = 1'b0;
        vif.pixel = '0;

        forever begin
            seq_item_port.get_next_item(req);
            drive_frames(req.n_frames);
            seq_item_port.item_done();
        end
    endtask
endclass
