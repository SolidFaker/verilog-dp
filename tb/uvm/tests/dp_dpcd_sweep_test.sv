`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_dpcd_sweep_test
//   Post-link DPCD read sweep through the verification-only AUX writer.
//   - Every native DPCD address in 0x000-0x2FF must ACK.
//   - Capability, source-programmed link-config and sink-status registers are
//     checked against the UVM configuration / observed link state.
//   - Unmapped addresses (0x300, 0x3FF) must ACK with 0 data (no aliasing).
// -----------------------------------------------------------------------------
class dp_dpcd_sweep_test extends dp_base_test;
    `uvm_component_utils(dp_dpcd_sweep_test)

    function new(string name = "dp_dpcd_sweep_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        cfg.num_frames = 0;
    endfunction

    task automatic rd(input logic [19:0] addr, output logic [7:0] data,
                      output logic err);
        st.dpcd_wr_addr = addr;
        st.dpcd_wr_data = 8'h00;
        st.dpcd_rd      = 1'b1;
        st.dpcd_i2c     = 1'b0;
        @(negedge vout.clk); st.dpcd_wr_start = 1'b1;
        @(negedge vout.clk); st.dpcd_wr_start = 1'b0;
        wait (st.dpcd_wr_done);
        repeat (2) @(posedge vout.clk);
        data = st.dpcd_rdata;
        err  = st.dpcd_wr_error;
        st.dpcd_rd = 1'b0;
    endtask

    virtual task run_stimulus();
        logic [7:0]  d;
        logic        e;
        logic [7:0]  exp_rate, exp_lanes, exp_ds, exp_bw;
        logic [7:0]  sym_lo[4];
        logic [7:0]  sym_hi[4];
        int unsigned sym_total;
        int unsigned nack_count;
        int unsigned read_count;
        int unsigned r;

        wait_link_and_edid();

        case (cfg.sink_max_rate)
            0:       exp_rate = 8'h06; // RBR
            1:       exp_rate = 8'h0A; // HBR
            2:       exp_rate = 8'h14; // HBR2
            default: exp_rate = 8'h1E; // HBR3
        endcase
        exp_lanes = 8'h80 | (cfg.sink_tps3 ? 8'h40 : 8'h00) |
                    cfg.sink_max_lanes[7:0];
        exp_ds    = 8'h80 | (cfg.sink_tps4 ? 8'h01 : 8'h00);
        r         = (cfg.sink_max_rate > 2) ? 2 : cfg.sink_max_rate;
        case (r)
            0:       exp_bw = 8'h06;
            1:       exp_bw = 8'h0A;
            2:       exp_bw = 8'h14;
            default: exp_bw = 8'h1E;
        endcase

        // Full DPCD window sweep: every read must ACK.
        nack_count = 0;
        read_count = 0;
        for (int unsigned a = 0; a < 20'h00300; a++) begin
            rd(a[19:0], d, e);
            read_count++;
            if (e) begin
                nack_count++;
                if (nack_count <= 8)
                    `uvm_info("DPCD_SWEEP",
                        $sformatf("read 0x%03h NACKed", a), UVM_NONE)
            end else begin
                case (a)
                    20'h00000: dp_check(d == 8'h14,
                        $sformatf("0x000 DPCD_REV=%h expected 14", d));
                    20'h00001: dp_check(d == exp_rate,
                        $sformatf("0x001 MAX_LINK_RATE=%h expected %h", d, exp_rate));
                    20'h00002: dp_check(d == exp_lanes,
                        $sformatf("0x002 MAX_LANE_COUNT=%h expected %h", d, exp_lanes));
                    20'h00003: dp_check(d == exp_ds,
                        $sformatf("0x003 MAX_DOWNSPREAD=%h expected %h", d, exp_ds));
                    20'h0000E: dp_check(d == 8'h01,
                        $sformatf("0x00E TRAINING_AUX_RD_INTERVAL=%h expected 01", d));
                    20'h00100: dp_check(d == exp_bw,
                        $sformatf("0x100 LINK_BW_SET=%h expected %h", d, exp_bw));
                    20'h00101: dp_check(d[4:0] == cfg.lanes[4:0],
                        $sformatf("0x101 LANE_COUNT_SET=%h expected %0d", d, cfg.lanes));
                    20'h00102: dp_check(d == 8'h00,
                        $sformatf("0x102 TRAINING_PATTERN_SET=%h expected 00", d));
                    20'h00107: dp_check(d == 8'h00,
                        $sformatf("0x107 DOWNSPREAD_CTRL=%h expected 00", d));
                    20'h00108: dp_check(d == 8'h01,
                        $sformatf("0x108 CODING_SET=%h expected 01", d));
                    20'h00200: dp_check(d == 8'h01,
                        $sformatf("0x200 SINK_COUNT=%h expected 01", d));
                    20'h00202: dp_check(d[2:0] != 3'b000,
                        $sformatf("0x202 lane0/1 status empty: %h", d));
                    20'h00203: if (cfg.lanes > 2)
                        dp_check(d[2:0] != 3'b000,
                            $sformatf("0x203 lane2/3 status empty: %h", d));
                    20'h00210: sym_lo[0] = d;
                    20'h00211: sym_hi[0] = d;
                    20'h00212: sym_lo[1] = d;
                    20'h00213: sym_hi[1] = d;
                    20'h00214: sym_lo[2] = d;
                    20'h00215: sym_hi[2] = d;
                    20'h00216: sym_lo[3] = d;
                    20'h00217: sym_hi[3] = d;
                    default: ;
                endcase
            end
        end
        dp_check(nack_count == 0,
                 $sformatf("%0d/%0d DPCD reads NACKed", nack_count, read_count));

        // 0x210-0x217 = {valid, 15-bit saturating error count} per lane.
        sym_total = 0;
        for (int unsigned l = 0; l < 4; l++)
            sym_total += sym_lo[l] | ((sym_hi[l] & 8'h7F) << 8);
        dp_check(sym_total <= 8,
                 $sformatf("symbol error counters (0x210-0x217) total=%0d",
                           sym_total));

        // Unmapped window: no alias into the implemented registers.
        rd(20'h00300, d, e);
        dp_check(!e && d == 8'h00,
                 $sformatf("0x300 read: err=%b data=%h expected 00", e, d));
        rd(20'h003FF, d, e);
        dp_check(!e && d == 8'h00,
                 $sformatf("0x3FF read: err=%b data=%h expected 00", e, d));

        `uvm_info("DPCD_SWEEP",
                  $sformatf("swept %0d DPCD addresses, all ACKed", read_count),
                  UVM_NONE)
    endtask
endclass
