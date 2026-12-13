`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_uvm_pkg
//   Shared UVM infrastructure:
//     - dp_uvm_base_test : objection-managed test skeleton + check helpers
//     - dp_uvm_scoreboard: check helper base
//     - dp_env_cfg       : environment configuration (randomized by tests)
// -----------------------------------------------------------------------------
package dp_uvm_pkg;

    import uvm_pkg::*;
    `include "uvm_macros.svh"

    // -------------------------------------------------------------------------
    // Environment configuration
    // -------------------------------------------------------------------------
    class dp_env_cfg extends uvm_object;
        `uvm_object_utils(dp_env_cfg)

        // RTL elaboration parameters (set by the top module)
        int unsigned lanes    = 4;
        int unsigned bpc      = 8;
        int unsigned h_active = 640;
        int unsigned v_active = 480;

        // VGA timing (640x480 @ 60 Hz style)
        int unsigned h_total = 800;
        int unsigned h_fp    = 16;
        int unsigned h_sync  = 96;
        int unsigned h_bp    = 48;
        int unsigned v_total = 525;
        int unsigned v_fp    = 10;
        int unsigned v_sync  = 2;
        int unsigned v_bp    = 33;
        // MSA timing fields actually carried on the link
        int unsigned h_start = 0;
        int unsigned v_start = 0;
        int unsigned h_sync_width = 2;
        int unsigned v_sync_width = 1;
        bit          hsp     = 1'b1;
        bit          vsp     = 1'b1;
        logic [7:0]  misc0   = 8'h00; // MSA MISC0[4:0] (color format)
        logic [7:0]  vbid    = 8'h01; // VBlank flag (bit0); TX sends it 4x
        logic [23:0] msa_mvid = 24'h112233;
        logic [23:0] msa_nvid = 24'h445566;
        int unsigned clks_per_pixel = 4;
        int unsigned ppc           = 1; // pixels per pixel clock (1/2/4)
        bit          h_pol   = 1'b0; // VGA active-low sync
        bit          v_pol   = 1'b0;

        // Test scenario knobs (randomized inside UVM tests)
        rand int unsigned num_frames   = 1;
        rand int unsigned pattern      = 0; // 0=inc,1=random,2=corner,3=alternating
        rand bit          backpressure = 1'b0;
        bit               skip_line_check = 1'b0; // error-injection tests

        // Runtime sink capabilities (driven to the DUT by the base test)
        rand int unsigned sink_max_rate  = 2;
        rand int unsigned sink_max_lanes = 4;
        rand bit          sink_tps3      = 1'b1;
        rand bit          sink_tps4      = 1'b1;

        constraint c_frames   { num_frames inside {[1:4]}; }
        constraint c_pattern  { pattern inside {[0:3]}; }
        constraint c_sink_rate  { sink_max_rate inside {[0:3]}; }
        constraint c_sink_lanes { sink_max_lanes == lanes; }

        function new(string name = "dp_env_cfg");
            super.new(name);
        endfunction

        function int unsigned pixel_width();
            return 3 * bpc;
        endfunction

        // MISC0[7:5] component-depth encoding (DP 2.0)
        function logic [2:0] depth_code();
            case (bpc)
                6:       return 3'b000;
                8:       return 3'b001;
                10:      return 3'b010;
                12:      return 3'b011;
                16:      return 3'b100;
                default: return 3'b001;
            endcase
        endfunction

        function int unsigned total_pixels();
            return h_active * v_active * num_frames;
        endfunction

        function int unsigned total_lines();
            return v_active * num_frames;
        endfunction
    endclass

    // -------------------------------------------------------------------------
    // One active video line (used by the VGA input monitor and AXIS output
    // monitor so scoreboards can compare a line at a time instead of per pixel)
    // -------------------------------------------------------------------------
    class dp_video_line_item extends uvm_sequence_item;
        `uvm_object_utils(dp_video_line_item)

        logic [47:0] pixels[0:2047];
        int unsigned count;
        bit          user; // first line of a frame (SOF)
        int unsigned line;
        int unsigned frame;

        function new(string name = "dp_video_line_item");
            super.new(name);
            count = 0;
            user  = 1'b0;
            line  = 0;
            frame = 0;
        endfunction
    endclass

    // -------------------------------------------------------------------------
    // Base test
    // -------------------------------------------------------------------------
    virtual class dp_uvm_base_test extends uvm_test;
        int unsigned checks = 0;
        int unsigned errors = 0;

        function new(string name = "dp_uvm_base_test", uvm_component parent = null);
            super.new(name, parent);
        endfunction

        virtual function void dp_check(bit cond, string what);
            checks++;
            if (!cond) begin
                errors++;
                `uvm_error("DP_CHECK", what)
            end
        endfunction

        virtual task run_stimulus();
        endtask

        virtual task run_phase(uvm_phase phase);
            phase.raise_objection(this);
            run_stimulus();
            phase.drop_objection(this);
        endtask

        virtual function void report_phase(uvm_phase phase);
            uvm_report_server srv;
            int unsigned nerr;
            srv  = uvm_report_server::get_server();
            nerr = srv.get_severity_count(UVM_ERROR) +
                   srv.get_severity_count(UVM_FATAL);
            if (nerr != 0) begin
                `uvm_info("DP_RESULT",
                    $sformatf("FAIL checks=%0d errors=%0d", checks, nerr), UVM_NONE)
                $fatal(1, "DP UVM test failed");
            end else begin
                `uvm_info("DP_RESULT",
                    $sformatf("PASS checks=%0d", checks), UVM_NONE)
            end
        endfunction
    endclass

    // -------------------------------------------------------------------------
    // Base scoreboard
    // -------------------------------------------------------------------------
    virtual class dp_uvm_scoreboard extends uvm_scoreboard;
        int unsigned checks = 0;
        int unsigned errors = 0;

        function new(string name = "dp_uvm_scoreboard", uvm_component parent = null);
            super.new(name, parent);
        endfunction

        virtual function void dp_check(bit cond, string what);
            checks++;
            if (!cond) begin
                errors++;
                `uvm_error("DP_SCB", what)
            end
        endfunction
    endclass

endpackage
