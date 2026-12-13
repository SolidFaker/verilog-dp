`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_symbol_err_test
//   Injects bit errors on valid main-link symbols while video is enabled (the
//   test does not check pixel data).  The RX must count invalid 8b/10b code
//   words in DPCD SYMBOL_ERROR_COUNT_LANE0..3 (0x210-0x217).
// -----------------------------------------------------------------------------
class dp_symbol_err_test extends dp_base_test;
    `uvm_component_utils(dp_symbol_err_test)

    function new(string name = "dp_symbol_err_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        cfg.num_frames    = 1;
        cfg.skip_line_check = 1'b1; // pixels are deliberately corrupted
    endfunction

    virtual task run_stimulus();
        dp_vga_frame_seq seq;
        logic [7:0] dpcd_cnt;
        logic       dpcd_err;

        wait_link_and_edid();
        st.link_err_inject = 2'd3; // corrupt symbols only while video is enabled

        seq = dp_vga_frame_seq::type_id::create("seq");
        seq.cfg = cfg;
        seq.start(env.in_agent.sequencer);

        // Wait for the first corrupted valid symbols (bounded by the global
        // testbench timeout).
        wait (st.rx_sym_err != 32'd0);
        repeat (10) @(posedge vout.clk);

        dp_check(st.tx_link_up == 1'b1,
                 "main link dropped on video-domain symbol errors");
        dp_check(st.rx_sym_err != 32'd0,
                 "symbol-error counters did not increment");

        // The same count must be visible in DPCD SYMBOL_ERROR_COUNT_LANE0
        // (0x210/0x211), not just in the internal status.
        st.dpcd_wr_addr = 20'h00210;
        st.dpcd_rd      = 1'b1;
        st.dpcd_i2c     = 1'b0;
        @(negedge vout.clk); st.dpcd_wr_start = 1'b1;
        @(negedge vout.clk); st.dpcd_wr_start = 1'b0;
        wait (st.dpcd_wr_done);
        repeat (2) @(posedge vout.clk);
        dpcd_cnt = st.dpcd_rdata;
        dpcd_err = st.dpcd_wr_error;
        st.dpcd_rd = 1'b0;
        dp_check(!dpcd_err, "DPCD 0x210 read failed");
        dp_check(dpcd_cnt != 8'h00,
                 $sformatf("DPCD 0x210 lane0 count is zero (%h)", dpcd_cnt));
        `uvm_info("SYM_ERR",
                  $sformatf("symbol_error_count=%h", st.rx_sym_err), UVM_NONE)
        st.link_err_inject = 2'd0;
    endtask
endclass
