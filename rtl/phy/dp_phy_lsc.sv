`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_phy_lsc
//   Lattice (LSC) multi-protocol PHY mapping for the DP IP's pre-8b/10b
//   boundary.  Pure mapping layer; the generated "phy" IP connects the ports
//   below to the PMA/PCS.
//
//   Mapping follows the LSC multi-protocol PHY channel conventions:
//     mpcs_tx_ch_din  : one 10-bit slot per symbol, [8:0] = {K, data};
//                       disparity controls for symbols 0..3 at bits 40..47
//     mpcs_rx_ch_dout : one 10-bit slot per symbol, [8:0] = {K, data}
//
//   TPS4 raw symbols need a 10-bit raw mode in the PHY; tx_raw_data is
//   provided for wrappers/PHY configurations that support it.
// -----------------------------------------------------------------------------
module dp_phy_lsc #(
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

    // LSC TX channel (80 bits per lane)
    output logic [LANES*80-1:0]  mpcs_tx_ch_din,
    output logic [LANES*10-1:0]  tx_raw_data,
    output logic [LANES*10-1:0]  tx_raw_userdata, // 10-bit TPS4 raw
    output logic                 tx_8b10b_enable,

    // DP IP RX side (pre-8b/10b)
    output logic [LANES*8-1:0]   rx_data,
    output logic [LANES-1:0]     rx_k,
    output logic [LANES-1:0]     rx_code_err,
    output logic [LANES-1:0]     rx_disp_err,
    output logic                 rx_valid,
    output logic [LANES*10-1:0]  rx_raw,   // TPS4 raw symbols (10-bit mode)

    // LSC RX channel (80 bits per lane)
    input  logic [LANES*80-1:0]  mpcs_rx_ch_dout
);

    assign tx_raw_userdata = tx_raw_data;

    // TPS4 raw mode: the first 10 bits of each lane's 80-bit channel.
    generate
        for (genvar l = 0; l < LANES; l++) begin : g_rx_raw
            assign rx_raw[l*10 +: 10] = mpcs_rx_ch_dout[l*80 +: 10];
        end
    endgenerate;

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

    assign tx_raw_data     = phy_raw;
    assign tx_8b10b_enable = ~phy_raw_sel;

    always_comb begin
        mpcs_tx_ch_din = '0;
        for (int unsigned l = 0; l < LANES; l++) begin
            for (int unsigned s = 0; s < SPL; s++) begin
                // 9-bit symbol slot: {K, data}
                mpcs_tx_ch_din[l*80 + s*10 +: 9] =
                    {phy_k[l*SPL + s], phy_data[(l*SPL + s)*8 +: 8]};
                // Disparity controls for symbols 0..3 (reference layout)
                if (s < 4) begin
                    mpcs_tx_ch_din[l*80 + 40 + s] = phy_disp_ctl[l*SPL + s];
                    mpcs_tx_ch_din[l*80 + 44 + s] = phy_disp_val[l*SPL + s];
                end
            end
        end
    end

    // ---------------------------------------------------------------------
    // RX mapping
    // ---------------------------------------------------------------------
    logic [LANES*8-1:0] rx_code;
    logic [LANES-1:0]   rx_k_i;

    generate
        for (genvar l = 0; l < LANES; l++) begin : g_rx_lane
            for (genvar s = 0; s < SPL; s++) begin : g_rx_sym
                assign rx_code[(l*SPL + s)*8 +: 8] =
                    mpcs_rx_ch_dout[l*80 + s*10 +: 8];
                assign rx_k_i[l*SPL + s] =
                    mpcs_rx_ch_dout[l*80 + s*10 + 8];
            end
        end
    endgenerate

    dp_phy_rx_adapter #(
        .LANES (LANES)
    ) u_rx_adapter (
        .phy_data    (rx_code),
        .phy_k       (rx_k_i),
        .phy_code_err('0),
        .phy_disp_err('0),
        .phy_valid   (1'b1),
        .ip_data     (rx_data),
        .ip_k        (rx_k),
        .ip_code_err (rx_code_err),
        .ip_disp_err (rx_disp_err),
        .ip_valid    (rx_valid)
    );

endmodule
