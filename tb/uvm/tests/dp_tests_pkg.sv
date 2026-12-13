`timescale 1ns/1ps

package dp_tests_pkg;

    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import dp_uvm_pkg::*;
    import dp_axis_video_pkg::*;
    import dp_link_pkg::*;
    import dp_env_pkg::*;
    import dp_sequences_pkg::*;

    `include "dp_base_test.sv"
    `include "dp_smoke_test.sv"
    `include "dp_random_test.sv"
    `include "dp_corner_test.sv"
    `include "dp_backpressure_test.sv"
    `include "dp_multi_frame_test.sv"
    `include "dp_hpd_test.sv"
    `include "dp_hpd_video_test.sv"
    `include "dp_tps3_test.sv"
    `include "dp_tps2_test.sv"
    `include "dp_link_cr_fail_test.sv"
    `include "dp_link_eq_err_test.sv"
    `include "dp_edid_fail_test.sv"
    `include "dp_hpd_replug_test.sv"
    `include "dp_aux_policy_fail_test.sv"
    `include "dp_rate_sweep_test.sv"
    `include "dp_aux_nack_test.sv"
    `include "dp_aux_defer_test.sv"
    `include "dp_edid_noext_test.sv"
    `include "dp_edid_badsum_test.sv"
    `include "dp_symbol_err_test.sv"
    `include "dp_caps_fail_test.sv"
    `include "dp_hpd_multi_test.sv"
    `include "dp_dpcd_wr_test.sv"
    `include "dp_dpcd_sweep_test.sv"
    `include "dp_coding_test.sv"

endpackage
