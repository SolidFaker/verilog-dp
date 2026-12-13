`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_phy_intel
//   Intel (Cyclone 10 GX / Arria 10 / Stratix 10) Native PHY mapping for the
//   DP IP's pre-8b/10b boundary.  Pure mapping layer; the generated Native
//   PHY instance connects the ports below.
//
//   Mapping follows the Intel Native PHY user-interface conventions:
//     tx_parallel_data <- symbol data
//     tx_datak         <- K character
//     tx_disp_ctl      <- disparity control (0=auto, 1=force)
//     tx_disp_val      <- disparity value (inverted for Intel PHYs)
//
//   Intel PHYs take one control bit per symbol.  TPS4 raw symbols require the
//   PHY 8b/10b bypass; tx_raw_data carries the 10-bit symbols for that mode.
// -----------------------------------------------------------------------------
module dp_phy_intel #(
    parameter int unsigned LANES = 4,
    parameter int unsigned SPL   = 1
) (
    // DP IP TX side (pre-8b/10b)
    input  logic [LANES*8-1:0]   tx_data,
    input  logic [LANES-1:0]     tx_k,
    input  logic                 tx_valid,
    input  logic [LANES*10-1:0]  tx_raw,
    input  logic                 tx_raw_sel,
    input  logic                 tx_disp_rst, // RD reset for soft encoders

    // Native PHY TX
    output logic [LANES*SPL*8-1:0] tx_parallel_data,
    output logic [LANES*SPL-1:0]   tx_datak,
    output logic [LANES*SPL-1:0]   tx_disp_ctl,
    output logic [LANES*SPL-1:0]   tx_disp_val,
    output logic [LANES*10-1:0]    tx_raw_data,
    output logic [LANES*10-1:0]    tx_raw_userdata, // 10-bit TPS4 raw
    output logic                   tx_8b10b_enable,

    // DP IP RX side (pre-8b/10b)
    output logic [LANES*8-1:0]   rx_data,
    output logic [LANES-1:0]     rx_k,
    output logic [LANES-1:0]     rx_code_err,
    output logic [LANES-1:0]     rx_disp_err,
    output logic                 rx_valid,
    output logic [LANES*10-1:0]  rx_raw,   // TPS4 raw symbols (10-bit mode)

    // Native PHY RX
    input  logic [LANES*SPL*8-1:0] rx_parallel_data,
    input  logic [LANES*SPL-1:0]   rx_datak,
    input  logic [LANES*SPL-1:0]   rx_disperr,
    input  logic [LANES*SPL-1:0]   rx_errdetect,
    input  logic [LANES*10-1:0]    rx_raw_data, // 10-bit TPS4 raw path
    output logic                   rx_8b10b_enable
);

    assign tx_raw_userdata = tx_raw_data;
    assign rx_raw = rx_raw_data;

    // ---------------------------------------------------------------------
    // TX mapping
    // ---------------------------------------------------------------------
    logic [LANES*8-1:0]  phy_data;
    logic [LANES-1:0]    phy_k;
    logic [LANES*10-1:0] phy_raw;
    logic                phy_raw_sel;
    logic [LANES-1:0]    phy_disp_ctl;
    logic [LANES-1:0]    phy_disp_val;

    dp_phy_tx_adapter #(
        .LANES (LANES)
    ) u_tx_adapter (
        .ip_data     (tx_data),
        .ip_k        (tx_k),
        .ip_valid    (tx_valid),
        .ip_raw      (tx_raw),
        .ip_raw_sel  (tx_raw_sel),
        .phy_data    (phy_data),
        .phy_k       (phy_k),
        .phy_raw     (phy_raw),
        .phy_raw_sel (phy_raw_sel),
        .phy_disp_ctl(phy_disp_ctl),
        .phy_disp_val(phy_disp_val)
    );

    assign tx_parallel_data = phy_data;
    assign tx_datak         = phy_k;
    assign tx_disp_ctl      = phy_disp_ctl;
    assign tx_disp_val      = ~phy_disp_val; // Intel polarity convention
    assign tx_raw_data      = phy_raw;
    assign tx_8b10b_enable  = ~phy_raw_sel;

    // ---------------------------------------------------------------------
    // RX mapping
    // ---------------------------------------------------------------------
    dp_phy_rx_adapter #(
        .LANES (LANES)
    ) u_rx_adapter (
        .phy_data    (rx_parallel_data),
        .phy_k       (rx_datak),
        .phy_code_err(rx_errdetect),
        .phy_disp_err(rx_disperr),
        .phy_valid   (1'b1),
        .ip_data     (rx_data),
        .ip_k        (rx_k),
        .ip_code_err (rx_code_err),
        .ip_disp_err (rx_disp_err),
        .ip_valid    (rx_valid)
    );

    assign rx_8b10b_enable = 1'b1;

endmodule
