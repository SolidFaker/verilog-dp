`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_dpcd_wr_test
//   Injects native AUX DPCD byte writes through a verification-only writer.
//   Valid link-configuration values must ACK; unsupported rate/lane/TPS/coding
//   values must be NACKed by the sink (master reports an error after retries).
// -----------------------------------------------------------------------------
class dp_dpcd_wr_test extends dp_base_test;
    `uvm_component_utils(dp_dpcd_wr_test)

    function new(string name = "dp_dpcd_wr_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        cfg.num_frames = 0;
    endfunction

    task automatic inject(input logic [19:0] addr, input logic [7:0] data,
                          input logic rd = 1'b0, input logic i2c = 1'b0);
        st.dpcd_wr_addr = addr;
        st.dpcd_wr_data = data;
        st.dpcd_rd      = rd;
        st.dpcd_i2c     = i2c;
        @(negedge vout.clk); st.dpcd_wr_start = 1'b1;
        @(negedge vout.clk); st.dpcd_wr_start = 1'b0;
        wait (st.dpcd_wr_done);
        repeat (2) @(posedge vout.clk);
        st.dpcd_rd  = 1'b0;
        st.dpcd_i2c = 1'b0;
    endtask

    virtual task run_stimulus();
        wait_link_and_edid();

        // Valid: DOWNSPREAD_CTRL = 0.
        inject(20'h00107, 8'h00);
        dp_check(st.dpcd_wr_error == 1'b0,
                 "valid DPCD write (0x107=0) was NACKed");

        // Invalid lane count (3 lanes is not a legal DP configuration).
        inject(20'h00101, 8'h03);
        dp_check(st.dpcd_wr_error == 1'b1,
                 "invalid lane count (0x101=3) was not NACKed");

        // Invalid rate: HBR3 exceeds the configured HBR2 sink capability.
        inject(20'h00100, 8'h1E);
        dp_check(st.dpcd_wr_error == 1'b1,
                 "unsupported rate (0x100=HBR3) was not NACKed");

        // Invalid coding set value.
        inject(20'h00108, 8'h02);
        dp_check(st.dpcd_wr_error == 1'b1,
                 "invalid coding set (0x108=2) was not NACKed");

        // Valid I2C-over-AUX write to the EDID segment register.
        inject(20'h00030, 8'h00, 1'b0, 1'b1);
        dp_check(st.dpcd_wr_error == 1'b0,
                 "valid I2C write (0x30) was NACKed");

        // Unsupported I2C address must be NACKed by the sink.
        inject(20'h00051, 8'h00, 1'b0, 1'b1);
        dp_check(st.dpcd_wr_error == 1'b1,
                 "unsupported I2C address (0x51) was not NACKed");

        // Native DPCD read: SINK_COUNT (0x200) must be 1.
        inject(20'h00200, 8'h00, 1'b1, 1'b0);
        dp_check(st.dpcd_wr_error == 1'b0 && st.dpcd_rdata == 8'h01,
                 $sformatf("SINK_COUNT read=%h expected 01", st.dpcd_rdata));

        // Native DPCD read: MAX_LINK_RATE must match the configured sink cap.
        inject(20'h00001, 8'h00, 1'b1, 1'b0);
        dp_check(st.dpcd_wr_error == 1'b0 && st.dpcd_rdata == 8'h14,
                 $sformatf("MAX_LINK_RATE read=%h expected 14", st.dpcd_rdata));

        // Additional valid rate / lane-count writes (restore link config).
        inject(20'h00100, 8'h06);
        dp_check(st.dpcd_wr_error == 1'b0,
                 "valid RBR rate write (0x100=0x06) was NACKed");
        if (cfg.lanes >= 2) begin
            inject(20'h00101, 8'h02);
            dp_check(st.dpcd_wr_error == 1'b0,
                     "valid 2-lane count write (0x101=0x02) was NACKed");
        end
        inject(20'h00100, 8'h14);
        inject(20'h00101, cfg.lanes[7:0]);

        // Training-pattern code matrix (0x102): illegal codes are NACKed.
        inject(20'h00102, 8'h04);
        dp_check(st.dpcd_wr_error == 1'b1,
                 "illegal TPS code 0x04 was not NACKed");
        inject(20'h00102, 8'h08);
        dp_check(st.dpcd_wr_error == 1'b1,
                 "illegal TPS code 0x08 was not NACKed");
        inject(20'h00102, 8'hFF);
        dp_check(st.dpcd_wr_error == 1'b1,
                 "illegal TPS code 0xFF was not NACKed");

        // Lane-set registers store and return the written value.
        inject(20'h00103, 8'h05);
        dp_check(st.dpcd_wr_error == 1'b0,
                 "lane-set 0x103 write was NACKed");
        inject(20'h00103, 8'h00, 1'b1, 1'b0);
        dp_check(st.dpcd_wr_error == 1'b0 && st.dpcd_rdata == 8'h05,
                 $sformatf("lane-set 0x103 read=%h expected 05", st.dpcd_rdata));
        inject(20'h00103, 8'h00);

        // DOWNSPREAD_CTRL write/readback, then restore.
        inject(20'h00107, 8'h01);
        dp_check(st.dpcd_wr_error == 1'b0,
                 "DOWNSPREAD_CTRL write 0x01 was NACKed");
        inject(20'h00107, 8'h00, 1'b1, 1'b0);
        dp_check(st.dpcd_wr_error == 1'b0 && st.dpcd_rdata == 8'h01,
                 $sformatf("DOWNSPREAD_CTRL read=%h expected 01", st.dpcd_rdata));
        inject(20'h00107, 8'h00);

        `uvm_info("DPCD_WR", "DPCD write/read/I2C NACK handling verified", UVM_NONE)
    endtask
endclass
