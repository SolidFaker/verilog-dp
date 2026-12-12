`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_phy_adapter
//   Vendor-neutral adapters between the DP IP's PRE-8b/10b boundary and a PHY
//   parallel-symbol interface (one symbol per lane per phy clock, SPL=1).
//
//   TX adapter:
//     - passes data/K/raw symbols to the PHY;
//     - when the IP has no valid symbol (line load gaps, warm-up), drives BF
//       (K28.3) on all lanes so the link stays continuous.  The RX line/blank
//       parsers ignore BF outside a BS/BF/BF/BS line-end sequence;
//     - exposes per-symbol disparity controls.  This IP keeps disparity in
//       the external encoder/PHY, so both controls are tied to "automatic".
//
//   RX adapter:
//     - converts the PHY's continuous decoded symbols back to the IP
//       pre-8b/10b data/K/error interface.  A real GT outputs one symbol per
//       clock (no valid gaps), so ip_valid is always asserted.
//
//   Vendor wrappers (dp_phy_amd/intel/lsc) map these signals onto the
//   respective generated PHY user interfaces (data, K, disparity controls).
// -----------------------------------------------------------------------------
module dp_phy_tx_adapter #(
    parameter int unsigned LANES = 4
) (
    // DP IP side (pre-8b/10b, one symbol per lane per clock)
    input  logic [LANES*8-1:0]  ip_data,
    input  logic [LANES-1:0]    ip_k,
    input  logic                ip_valid,
    input  logic [LANES*10-1:0] ip_raw,
    input  logic                ip_raw_sel,

    // PHY side (continuous parallel symbols)
    output logic [LANES*8-1:0]  phy_data,
    output logic [LANES-1:0]    phy_k,
    output logic [LANES*10-1:0] phy_raw,
    output logic                phy_raw_sel,
    output logic [LANES-1:0]    phy_disp_ctl,
    output logic [LANES-1:0]    phy_disp_val
);

    import dp_kcodes_pkg::*;

    always_comb begin
        phy_raw      = ip_raw;
        phy_raw_sel  = ip_raw_sel;
        phy_disp_ctl = '0; // automatic disparity
        phy_disp_val = '0;

        if (ip_valid) begin
            phy_data = ip_data;
            phy_k    = ip_k;
        end else begin
            // Idle fill keeps the PHY transmitter continuous.
            phy_data = {LANES{DP_CTRL_BF}};
            phy_k    = {LANES{1'b1}};
        end
    end

endmodule


module dp_phy_rx_adapter #(
    parameter int unsigned LANES = 4
) (
    // PHY side (continuous decoded symbols)
    input  logic [LANES*8-1:0]  phy_data,
    input  logic [LANES-1:0]    phy_k,
    input  logic [LANES-1:0]    phy_code_err,
    input  logic [LANES-1:0]    phy_disp_err,
    input  logic                phy_valid,

    // DP IP side (pre-8b/10b)
    output logic [LANES*8-1:0]  ip_data,
    output logic [LANES-1:0]    ip_k,
    output logic [LANES-1:0]    ip_code_err,
    output logic [LANES-1:0]    ip_disp_err,
    output logic                ip_valid
);

    assign ip_data     = phy_data;
    assign ip_k        = phy_k;
    assign ip_code_err = phy_code_err;
    assign ip_disp_err = phy_disp_err;
    assign ip_valid    = phy_valid;

endmodule
