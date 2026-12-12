`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_axis_ready_driver
//   Drives m_axis_tready.  In backpressure mode it de-asserts tready in
//   short random bursts; otherwise it is always ready.
// -----------------------------------------------------------------------------
class dp_axis_ready_driver extends uvm_component;
    `uvm_component_utils(dp_axis_ready_driver)

    virtual dp_axis_video_if vif;
    dp_env_cfg              cfg;

    function new(string name = "dp_axis_ready_driver", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual dp_axis_video_if)::get(this, "", "vout", vif))
            `uvm_fatal("NOVIF", "vout not set")
        if (!uvm_config_db#(dp_env_cfg)::get(this, "", "cfg", cfg))
            `uvm_fatal("NOCFG", "cfg not set")
    endfunction

    virtual task run_phase(uvm_phase phase);
        wait (vif.rst == 1'b0);
        forever begin
            @(negedge vif.clk);
            if (cfg.backpressure) begin
                if ($urandom_range(0, 3) == 0) begin
                    vif.tready = 1'b0;
                    repeat ($urandom_range(1, 4)) @(negedge vif.clk);
                end else begin
                    vif.tready = 1'b1;
                end
            end else begin
                vif.tready = 1'b1;
            end
        end
    endtask
endclass
