`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_vga_monitor
//   Samples active pixels and publishes one line item per active line.
//   PPC = 1/2/4: each active pixel clock carries pix_cnt pixels in the fixed
//   4x48-bit slots, so all pix_cnt pixels are appended to the line buffer.
//   Used as the input-side reference for the scoreboard.
// -----------------------------------------------------------------------------
class dp_vga_monitor extends uvm_monitor;
    `uvm_component_utils(dp_vga_monitor)

    virtual dp_vga_video_if        vif;
    dp_env_cfg                     cfg;
    uvm_analysis_port #(dp_video_line_item) ap;

    logic [47:0]   line [0:2047];
    int unsigned   cnt;
    int unsigned   line_in_frame;
    int unsigned   frame_idx;
    logic          de_d;

    function new(string name = "dp_vga_monitor", uvm_component parent = null);
        super.new(name, parent);
        ap = new("ap", this);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual dp_vga_video_if)::get(this, "", "vin", vif))
            `uvm_fatal("NOVIF", "vin not set")
        if (!uvm_config_db#(dp_env_cfg)::get(this, "", "cfg", cfg))
            `uvm_fatal("NOCFG", "cfg not set")
    endfunction

    virtual task run_phase(uvm_phase phase);
        dp_video_line_item item;
        wait (vif.rst == 1'b0);
        cnt = 0;
        line_in_frame = 0;
        frame_idx = 0;
        de_d = 1'b0;

        forever begin
            @(posedge vif.pix_clk);
            if (!vif.rst) begin
                if (vif.de) begin
                    for (int unsigned i = 0; i < vif.pix_cnt && i < cfg.ppc; i++) begin
                        if (cnt < 2048) line[cnt] = vif.pixel[i*48 +: 48];
                        cnt++;
                    end
                end
                if (!vif.de && de_d && (cnt > 0)) begin
                    item = dp_video_line_item::type_id::create("line");
                    item.count = cnt;
                    item.user  = (line_in_frame == 0);
                    item.line  = line_in_frame;
                    item.frame = frame_idx;
                    for (int unsigned i = 0; i < cnt && i < 2048; i++)
                        item.pixels[i] = line[i];
                    ap.write(item);
                    cnt = 0;
                    if (line_in_frame == cfg.v_active - 1) begin
                        line_in_frame = 0;
                        frame_idx++;
                    end else begin
                        line_in_frame++;
                    end
                end
                de_d = vif.de;
            end
        end
    endtask
endclass
