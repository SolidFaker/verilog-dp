`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_axis_line_monitor
//   Accumulates accepted AXIS pixels into line items (tuser=SOF on the first
//   line of a frame, tlast=EOL).  This keeps scoreboard/coverage traffic at one
//   item per line instead of one per pixel for large frames.
// -----------------------------------------------------------------------------
class dp_axis_line_monitor extends uvm_monitor;
    `uvm_component_utils(dp_axis_line_monitor)

    virtual dp_axis_video_if        vif;
    dp_env_cfg                      cfg;
    uvm_analysis_port #(dp_video_line_item) ap;

    logic [47:0] line [0:2047];
    int unsigned cnt;
    int unsigned line_idx;
    int unsigned frame_idx;
    bit          user;
    bit          enabled = 1'b1;

    function new(string name = "dp_axis_line_monitor", uvm_component parent = null);
        super.new(name, parent);
        ap = new("ap", this);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual dp_axis_video_if)::get(this, "", "vout", vif))
            `uvm_fatal("NOVIF", "vout not set")
        if (!uvm_config_db#(dp_env_cfg)::get(this, "", "cfg", cfg))
            `uvm_fatal("NOCFG", "cfg not set")
    endfunction

    virtual task run_phase(uvm_phase phase);
        dp_video_line_item item;
        logic [63:0]       mask;
        wait (vif.rst == 1'b0);
        cnt = 0;
        line_idx = 0;
        frame_idx = 0;
        user = 1'b0;
        mask = (64'h1 << cfg.pixel_width()) - 64'h1;

        forever begin
            @(posedge vif.clk);
            if (enabled && !vif.rst && vif.tvalid && vif.tready) begin
                if (cnt == 0) user = vif.tuser;
                if (cnt < 2048) line[cnt] = vif.tdata & mask;
                cnt++;
                if (vif.tlast) begin
                    item = dp_video_line_item::type_id::create("line");
                    item.count = cnt;
                    item.user  = user;
                    item.line  = line_idx;
                    item.frame = frame_idx;
                    for (int unsigned i = 0; i < cnt && i < 2048; i++)
                        item.pixels[i] = line[i];
                    ap.write(item);
                    cnt = 0;
                    if (line_idx == cfg.v_active - 1) begin
                        line_idx = 0;
                        frame_idx++;
                    end else begin
                        line_idx++;
                    end
                end
            end
        end
    endtask
endclass
