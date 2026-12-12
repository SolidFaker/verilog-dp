`timescale 1ns/1ps

class dp_top_env extends uvm_env;
    `uvm_component_utils(dp_top_env)

    dp_vga_agent              in_agent;
    dp_axis_video_sink_agent  out_agent;
    dp_link_agent             link_agent;
    dp_top_scoreboard         scb;
    dp_top_coverage           cov_in;
    dp_top_coverage           cov_out;
    dp_link_coverage          link_cov;

    function new(string name = "dp_top_env", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        in_agent   = dp_vga_agent::type_id::create("in_agent", this);
        out_agent  = dp_axis_video_sink_agent::type_id::create("out_agent", this);
        link_agent = dp_link_agent::type_id::create("link_agent", this);
        scb        = dp_top_scoreboard::type_id::create("scb", this);
        cov_in     = dp_top_coverage::type_id::create("cov_in", this);
        cov_out    = dp_top_coverage::type_id::create("cov_out", this);
        link_cov   = dp_link_coverage::type_id::create("link_cov", this);
    endfunction

    virtual function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        in_agent.monitor.ap.connect(scb.in_imp);
        in_agent.monitor.ap.connect(cov_in.analysis_export);
        out_agent.monitor.ap.connect(scb.out_imp);
        out_agent.monitor.ap.connect(cov_out.analysis_export);
        link_agent.monitor.ap.connect(link_cov.analysis_export);
    endfunction
endclass
