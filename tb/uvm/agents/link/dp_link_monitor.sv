`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_link_monitor
//   Passive monitor for HPD / link-up / training-pattern / EDID status.
//   Publishes an item whenever a monitored status changes.
// -----------------------------------------------------------------------------
class dp_link_monitor extends uvm_monitor;
    `uvm_component_utils(dp_link_monitor)

    virtual dp_link_status_if        vif;
    uvm_analysis_port #(dp_link_item) ap;
    bit overflow_seen = 1'b0;

    function new(string name = "dp_link_monitor", uvm_component parent = null);
        super.new(name, parent);
        ap = new("ap", this);
    endfunction

    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual dp_link_status_if)::get(this, "", "st", vif))
            `uvm_fatal("NOVIF", "dp_link_status_if not set")
    endfunction

    virtual task run_phase(uvm_phase phase);
        dp_link_item item;
        logic [2:0]  pattern_d;
        bit          tx_d, rx_d, hpd_d, edid_v_d, edid_e_d;
        bit          edid_ck_d, edid_eck_d, edid_eck2_d;

        wait (vif.rst == 1'b0);
        pattern_d = 3'd0;
        tx_d = 1'b0; rx_d = 1'b0; hpd_d = 1'b0;
        edid_v_d = 1'b0; edid_e_d = 1'b0;
        edid_ck_d = 1'b0; edid_eck_d = 1'b0; edid_eck2_d = 1'b0;

        forever begin
            @(posedge vif.clk);
            if (vif.vga_overflow) overflow_seen = 1'b1;
            if (!vif.rst &&
                ((vif.training_pattern !== pattern_d) ||
                 (vif.tx_link_up       !== tx_d) ||
                 (vif.rx_link_up       !== rx_d) ||
                 (vif.hpd              !== hpd_d) ||
                 (vif.edid_valid       !== edid_v_d) ||
                 (vif.edid_error       !== edid_e_d) ||
                 (vif.edid_checksum_ok !== edid_ck_d) ||
                 (vif.edid_ext_checksum_ok !== edid_eck_d) ||
                 (vif.edid_ext2_checksum_ok !== edid_eck2_d))) begin
                item = dp_link_item::type_id::create("item");
                item.pattern    = vif.training_pattern;
                item.tx_link_up = vif.tx_link_up;
                item.rx_link_up = vif.rx_link_up;
                item.hpd        = vif.hpd;
                item.edid_valid = vif.edid_valid;
                item.edid_error = vif.edid_error;
                item.edid_checksum_ok     = vif.edid_checksum_ok;
                item.edid_ext_checksum_ok = vif.edid_ext_checksum_ok;
                item.edid_ext_count       = vif.edid_ext_count;
                item.edid_ext_data        = vif.edid_ext_data;
                item.edid_ext2_checksum_ok= vif.edid_ext2_checksum_ok;
                item.edid_ext2_data       = vif.edid_ext2_data;
                item.vga_overflow        = vif.vga_overflow;
                item.adjust_req          = vif.rx_adjust_req;
                ap.write(item);
                pattern_d = vif.training_pattern;
                tx_d = vif.tx_link_up; rx_d = vif.rx_link_up; hpd_d = vif.hpd;
                edid_v_d = vif.edid_valid; edid_e_d = vif.edid_error;
                edid_ck_d = vif.edid_checksum_ok;
                edid_eck_d = vif.edid_ext_checksum_ok;
                edid_eck2_d = vif.edid_ext2_checksum_ok;
            end
        end
    endtask
endclass
