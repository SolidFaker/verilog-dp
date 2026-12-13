`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_phy_top
//   Board-level PHY integration wrapper between the DP IP's pre-8b/10b
//   boundary and a vendor GT/PHY parallel-symbol interface (SPL=1).
//
//   The vendor-specific mapping (AMD GTH/GTY, Intel native PHY, LSC) lives in
//   dp_phy_amd/intel/lsc; this wrapper supplies the vendor-neutral adapters
//   and a single synthesizable integration point.  A board instantiates this
//   module and connects the PHY-side ports to the selected vendor wrapper.
// -----------------------------------------------------------------------------
module dp_phy_top #(
    parameter int unsigned LANES = 4
) (
    // clk/rst are reserved for future registered adapters; the current
    // TX/RX adapters are purely combinational.
    input  logic                    clk,
    input  logic                    rst,

    // DP IP TX side (pre-8b/10b, one symbol per lane per clock)
    input  logic [LANES*8-1:0]      tx_data,
    input  logic [LANES-1:0]        tx_k,
    input  logic                    tx_valid,
    input  logic [LANES*10-1:0]     tx_raw,
    input  logic                    tx_raw_sel,

    // PHY TX parallel side (continuous; connect to the GT user interface)
    output logic [LANES*8-1:0]      phy_tx_data,
    output logic [LANES-1:0]        phy_tx_k,
    output logic [LANES*10-1:0]     phy_tx_raw,
    output logic                    phy_tx_raw_sel,
    output logic [LANES-1:0]        phy_tx_disp_ctl,
    output logic [LANES-1:0]        phy_tx_disp_val,

    // PHY RX parallel side (continuous decoded symbols from the GT)
    input  logic [LANES*8-1:0]      phy_rx_data,
    input  logic [LANES-1:0]        phy_rx_k,
    input  logic [LANES-1:0]        phy_rx_code_err,
    input  logic [LANES-1:0]        phy_rx_disp_err,
    input  logic                    phy_rx_valid,
    input  logic [LANES*10-1:0]     phy_rx_raw,   // TPS4 10-bit raw mode

    // DP IP RX side (pre-8b/10b)
    output logic [LANES*8-1:0]      rx_data,
    output logic [LANES-1:0]        rx_k,
    output logic [LANES-1:0]        rx_code_err,
    output logic [LANES-1:0]        rx_disp_err,
    output logic                    rx_valid,
    output logic [LANES*10-1:0]     rx_raw
);

    dp_phy_tx_adapter #(
        .LANES (LANES)
    ) u_tx_adapter (
        .ip_data     (tx_data),
        .ip_k        (tx_k),
        .ip_valid    (tx_valid),
        .ip_raw      (tx_raw),
        .ip_raw_sel  (tx_raw_sel),
        .phy_data    (phy_tx_data),
        .phy_k       (phy_tx_k),
        .phy_raw     (phy_tx_raw),
        .phy_raw_sel (phy_tx_raw_sel),
        .phy_disp_ctl(phy_tx_disp_ctl),
        .phy_disp_val(phy_tx_disp_val)
    );

    dp_phy_rx_adapter #(
        .LANES (LANES)
    ) u_rx_adapter (
        .phy_data    (phy_rx_data),
        .phy_k       (phy_rx_k),
        .phy_code_err(phy_rx_code_err),
        .phy_disp_err(phy_rx_disp_err),
        .phy_valid   (phy_rx_valid),
        .ip_data     (rx_data),
        .ip_k        (rx_k),
        .ip_code_err (rx_code_err),
        .ip_disp_err (rx_disp_err),
        .ip_valid    (rx_valid)
    );

    assign rx_raw = phy_rx_raw;

endmodule
