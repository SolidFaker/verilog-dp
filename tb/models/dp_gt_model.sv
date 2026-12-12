`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_gt_model
//   FPGA GT / PHY simulation model with the DP IP's PRE-8b/10b interface.
//   - The DP IP outputs scrambled 8-bit data + K (and raw TPS4 symbols); this
//     model performs the GT-internal 8b/10b encode (or raw bypass) and drives
//     the modeled link.
//   - RX side provides both the 10-bit link (bridge) and the GT-decoded
//     pre-8b/10b data/K for a DP IP that takes the pre-decoded interface.
//   - err_inject: 1=CR training corruption, 2=EQ training corruption,
//     3=video/idle corruption (verification only).
// -----------------------------------------------------------------------------
module dp_gt_model #(
    parameter int unsigned LANES = 4
) (
    input  logic                 phy_clk,
    input  logic                 rst,

    // TX side: DP IP pre-8b/10b interface
    input  logic [LANES*8-1:0]   tx_data,
    input  logic [LANES-1:0]     tx_k,
    input  logic                 tx_valid,
    input  logic [LANES*10-1:0]  tx_raw,
    input  logic                 tx_raw_sel,
    input  logic                 tx_disp_rst,
    input  logic [2:0]           train_pattern,

    // Verification-only error injection
    input  logic [1:0]           err_inject,

    // Encoded link (monitor/legacy bridge)
    output logic [LANES*10-1:0]  gt_sym,
    output logic                 gt_valid,

    // RX side: 10-bit link (for raw TPS4 compare) and GT-decoded data/K
    output logic [LANES*10-1:0]  rx_raw,
    output logic                 rx_valid,

    // RX side: GT-decoded pre-8b/10b interface (DP RX IP boundary)
    output logic [LANES*8-1:0]   rx_data,
    output logic [LANES-1:0]     rx_k,
    output logic [LANES-1:0]     rx_code_err,
    output logic [LANES-1:0]     rx_disp_err,
    output logic                 rx_dec_valid
);

    // -------------------------------------------------------------------------
    // GT TX 8b/10b (or raw TPS4 bypass)
    // -------------------------------------------------------------------------
    logic [LANES*10-1:0] enc_sym;
    logic                enc_valid;
    logic [LANES*10-1:0] raw_q;
    logic                raw_sel_q;

    dp_8b10b_enc_lanes #(
        .LANES (LANES)
    ) u_enc (
        .clk      (phy_clk),
        .rst      (rst),
        .disp_rst (tx_disp_rst),
        .valid_in (tx_valid),
        .data     (tx_data),
        .k        (tx_k),
        .sym      (enc_sym),
        .valid_out(enc_valid)
    );

    always_ff @(posedge phy_clk or posedge rst) begin
        if (rst) begin
            raw_q     <= '0;
            raw_sel_q <= 1'b0;
        end else begin
            raw_q     <= tx_raw;
            raw_sel_q <= tx_raw_sel;
        end
    end

    assign gt_sym   = raw_sel_q ? raw_q : enc_sym;
    assign gt_valid = enc_valid;

    // -------------------------------------------------------------------------
    // Link error injection
    // -------------------------------------------------------------------------
    logic inject_active;
    assign inject_active = (err_inject == 2'd1) ||
                           ((err_inject == 2'd2) && (train_pattern >= 3'd2)) ||
                           ((err_inject == 2'd3) && (train_pattern == 3'd0) && tx_valid);
    logic [LANES*10-1:0] rx_link_sym;
    assign rx_link_sym = inject_active ? (gt_sym ^ {LANES{10'h001}}) : gt_sym;
    assign rx_valid    = gt_valid;

    always_ff @(posedge phy_clk or posedge rst) begin
        if (rst) rx_raw <= '0;
        else     rx_raw <= rx_link_sym;
    end

    // -------------------------------------------------------------------------
    // GT RX 8b/10b decode (pre-8b/10b interface for a future RX IP)
    // -------------------------------------------------------------------------
    logic [LANES-1:0] sr_det;
    logic [LANES-1:0] dec_k_q;
    logic [LANES*8-1:0] dec_data_q;
    assign sr_det = dec_k_q & {LANES{(dec_data_q[7:0] == 8'h1C)}};

    dp_8b10b_dec_lanes #(
        .LANES (LANES)
    ) u_dec (
        .clk       (phy_clk),
        .rst       (rst),
        .valid_in  (rx_valid),
        .rd_rst    (|sr_det),
        .sym       (rx_link_sym),
        .data      (rx_data),
        .k         (rx_k),
        .code_err  (rx_code_err),
        .disp_err  (rx_disp_err),
        .valid_out (rx_dec_valid)
    );

    always_ff @(posedge phy_clk or posedge rst) begin
        if (rst) begin
            dec_k_q    <= '0;
            dec_data_q <= '0;
        end else begin
            dec_k_q    <= rx_k;
            dec_data_q <= rx_data;
        end
    end

endmodule
