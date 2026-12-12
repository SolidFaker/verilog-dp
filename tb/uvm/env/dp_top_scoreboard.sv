`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_top_scoreboard
//   Compares VGA-input lines with AXIS-output lines: count, per-pixel data,
//   and SOF markers.  One item per active line keeps 640x480/4K traffic small.
// -----------------------------------------------------------------------------
class dp_top_scoreboard extends dp_uvm_scoreboard;
    `uvm_component_utils(dp_top_scoreboard)

    uvm_analysis_imp_in  #(dp_video_line_item, dp_top_scoreboard) in_imp;
    uvm_analysis_imp_out #(dp_video_line_item, dp_top_scoreboard) out_imp;

    dp_env_cfg        cfg;
    dp_video_line_item in_q[$];
    dp_video_line_item out_q[$];
    int unsigned      in_lines;
    int unsigned      out_lines;

    function new(string name = "dp_top_scoreboard", uvm_component parent = null);
        super.new(name, parent);
        in_imp  = new("in_imp", this);
        out_imp = new("out_imp", this);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(dp_env_cfg)::get(this, "", "cfg", cfg))
            `uvm_fatal("NOCFG", "cfg not set")
    endfunction

    function void write_in(dp_video_line_item item);
        in_q.push_back(item);
        in_lines++;
    endfunction

    function void write_out(dp_video_line_item item);
        out_q.push_back(item);
        out_lines++;
    endfunction

    virtual function void check_phase(uvm_phase phase);
        super.check_phase(phase);
        if (cfg.skip_line_check) begin
            `uvm_info("LINE_SCB", "line checks skipped (error-injection test)", UVM_NONE)
            return;
        end
        dp_check(in_lines == cfg.total_lines(),
                 $sformatf("input lines %0d expected %0d", in_lines, cfg.total_lines()));
        dp_check(out_lines == cfg.total_lines(),
                 $sformatf("output lines %0d expected %0d", out_lines, cfg.total_lines()));
        // The input monitor and AXIS output monitor can publish their line
        // items in a slightly different order (pipeline latency / re-link),
        // so compare the two ordered queues at the end rather than pairing
        // them at analysis time.
        begin
            int unsigned bad_lines = 0;
            string       bad_desc = "";
            for (int unsigned n = 0; n < in_q.size() && n < out_q.size(); n++) begin
                dp_video_line_item exp = in_q[n];
                dp_video_line_item got = out_q[n];
                int unsigned line_err = 0;
                string       first_mismatch = "";
                if (got.count !== exp.count) begin
                    line_err++;
                end
                if (got.user !== exp.user) begin
                    line_err++;
                end
                for (int unsigned i = 0; i < got.count && i < 2048; i++) begin
                    if (got.pixels[i] !== exp.pixels[i]) begin
                        line_err++;
                        if (first_mismatch == "")
                            first_mismatch = $sformatf("px%0d out=%0h exp=%0h",
                                                       i, got.pixels[i], exp.pixels[i]);
                    end
                end
                if (line_err != 0) begin
                    bad_lines++;
                    errors += line_err;
                    if (bad_lines <= 8)
                        bad_desc = {bad_desc, $sformatf(" L%0d(c%0d/%0d,u%d/%d,%s)",
                                    n, got.count, exp.count, got.user, exp.user,
                                    first_mismatch)};
                end
            end
            `uvm_info("LINE_SCB",
                $sformatf("bad_lines=%0d:%s", bad_lines, bad_desc), UVM_NONE)
        end
        dp_check(errors == 0,
                 $sformatf("pixel mismatches: %0d", errors));
        `uvm_info("LINE_SCB",
            $sformatf("in=%0d out=%0d errors=%0d", in_lines, out_lines, errors), UVM_NONE)
    endfunction
endclass
