`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_phy_amd
//   AMD UltraScale/UltraScale+ GTH/GTY integration mapping for the DP IP's
//   pre-8b/10b boundary.  This module is a pure mapping layer: the vendor's
//   generated "phy" wrapper (gtwiz_*) connects the ports below to the GT.
//
//   Mapping follows the AMD gtwiz user-interface conventions:
//     gtwiz_userdata_tx_in   <- symbol data
//     txctrl2_in             <- K character
//     txctrl0_in             <- disparity value (0=negative, 1=positive)
//     txctrl1_in             <- disparity control (0=auto, 1=force)
//
//   Control ports carry 2 bits per symbol in the gtwiz user interface; the
//   first bit of each symbol's pair is used (as in the reference design).
//
//   TPS4 raw symbols need the GT 8b/10b bypass (tx8b10ben=0) and a 10-bit
//   datapath; tx_raw_data provides the raw symbols for wrappers that support
//   that mode.  RX error flags are mapped from rxctrl1/rxctrl2.
// -----------------------------------------------------------------------------
module dp_phy_amd #(
    parameter int unsigned LANES = 4,
    parameter int unsigned SPL   = 1
) (
    // ---------------------------------------------------------------------
    // DP IP TX side (pre-8b/10b, phy_clk = GT txclk)
    // ---------------------------------------------------------------------
    input  logic [LANES*8-1:0]   tx_data,
    input  logic [LANES-1:0]     tx_k,
    input  logic                 tx_valid,
    input  logic [LANES*10-1:0]  tx_raw,
    input  logic                 tx_raw_sel,
    input  logic                 tx_disp_rst, // RD reset for soft encoders

    // GT TX user interface
    output logic [LANES*SPL*8-1:0] gtwiz_userdata_tx_in,
    output logic [LANES*SPL*2-1:0] txctrl0_in, // disparity value
    output logic [LANES*SPL*2-1:0] txctrl1_in, // disparity control
    output logic [LANES*SPL*2-1:0] txctrl2_in, // K character
    output logic [LANES*10-1:0]    tx_raw_data,
    output logic [LANES*10-1:0]    gtwiz_rawdata_tx_in, // 10-bit TPS4 raw
    output logic                   tx8b10ben,
    output logic [LANES-1:0]       txpolarity_in,

    // ---------------------------------------------------------------------
    // DP IP RX side (pre-8b/10b, phy_clk = GT rxclk)
    // ---------------------------------------------------------------------
    output logic [LANES*8-1:0]   rx_data,
    output logic [LANES-1:0]     rx_k,
    output logic [LANES-1:0]     rx_code_err,
    output logic [LANES-1:0]     rx_disp_err,
    output logic                 rx_valid,
    output logic [LANES*10-1:0]  rx_raw,   // TPS4 raw symbols (10-bit mode)

    // GT RX user interface
    input  logic [LANES*SPL*8-1:0] gtwiz_userdata_rx_out,
    input  logic [LANES*SPL*2-1:0] rxctrl0_out, // K character
    input  logic [LANES*SPL*2-1:0] rxctrl1_out, // disparity error
    input  logic [LANES*SPL*2-1:0] rxctrl2_out, // not-in-table / code error
    input  logic [LANES*10-1:0]    gtwiz_rawdata_rx_out, // 10-bit raw TPS4 path
    output logic [LANES-1:0]       rxpolarity_in
);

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

    assign tx_raw_data  = phy_raw;
    assign gtwiz_rawdata_tx_in = phy_raw;
    assign tx8b10ben    = ~phy_raw_sel; // 1 = GT internal 8b/10b encoder
    assign txpolarity_in = '0;

    generate
        for (genvar l = 0; l < LANES; l++) begin : g_tx_lane
            for (genvar s = 0; s < SPL; s++) begin : g_tx_sym
                assign gtwiz_userdata_tx_in[(l*SPL + s)*8 +: 8] =
                    phy_data[(l*SPL + s)*8 +: 8];
                assign txctrl0_in[(l*SPL + s)*2] = phy_disp_val[l*SPL + s];
                assign txctrl0_in[(l*SPL + s)*2 + 1] = 1'b0;
                assign txctrl1_in[(l*SPL + s)*2] = phy_disp_ctl[l*SPL + s];
                assign txctrl1_in[(l*SPL + s)*2 + 1] = 1'b0;
                assign txctrl2_in[(l*SPL + s)*2] = phy_k[l*SPL + s];
                assign txctrl2_in[(l*SPL + s)*2 + 1] = 1'b0;
            end
        end
    endgenerate

    // ---------------------------------------------------------------------
    // RX mapping
    // ---------------------------------------------------------------------
    logic [LANES*8-1:0] rx_code;
    logic [LANES-1:0]   rx_k_i;
    logic [LANES-1:0]   rx_code_err_i;
    logic [LANES-1:0]   rx_disp_err_i;

    generate
        for (genvar l = 0; l < LANES; l++) begin : g_rx_lane
            for (genvar s = 0; s < SPL; s++) begin : g_rx_sym
                assign rx_code[(l*SPL + s)*8 +: 8] =
                    gtwiz_userdata_rx_out[(l*SPL + s)*8 +: 8];
                assign rx_k_i[l*SPL + s]       = rxctrl0_out[(l*SPL + s)*2];
                assign rx_disp_err_i[l*SPL + s] = rxctrl1_out[(l*SPL + s)*2];
                assign rx_code_err_i[l*SPL + s] = rxctrl2_out[(l*SPL + s)*2];
            end
        end
    endgenerate

    assign rx_raw = gtwiz_rawdata_rx_out;

    dp_phy_rx_adapter #(
        .LANES (LANES)
    ) u_rx_adapter (
        .phy_data    (rx_code),
        .phy_k       (rx_k_i),
        .phy_code_err(rx_code_err_i),
        .phy_disp_err(rx_disp_err_i),
        .phy_valid   (1'b1),
        .ip_data     (rx_data),
        .ip_k        (rx_k),
        .ip_code_err (rx_code_err),
        .ip_disp_err (rx_disp_err),
        .ip_valid    (rx_valid)
    );

    assign rxpolarity_in = '0;

endmodule
