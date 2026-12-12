`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rx_link_train
//   - 宿端链路训练适配：解析 DPCD TRAINING_PATTERN_SET/LANE_COUNT_SET，
//     驱动 dp_rx_training，并将状态映射为 DPCD 0x202/0x203/0x204/0x206/0x207
//   - TRAINING_PATTERN_SET：0x00=off，0x01/0x02/0x03=TPS1/2/3，0x07=TPS4
//   - 当前调节请求固定为 0（仿真理想信道）；后续可接入误码率策略
// -----------------------------------------------------------------------------
module dp_rx_link_train #(
    parameter int unsigned LANES = 4,
    parameter int unsigned SPL   = 4
) (
    input  logic                    clk,
    input  logic                    rst,

    input  logic [4:0]              lane_count_set,
    input  logic [7:0]              training_pattern_set,

    input  logic [LANES*SPL*8-1:0]  rx_data,
    input  logic [LANES*SPL-1:0]    rx_k,
    input  logic [LANES-1:0]        rx_code_err,
    input  logic [LANES-1:0]        rx_disp_err,
    input  logic [LANES*SPL*10-1:0] rx_raw,
    input  logic [LANES-1:0]        rx_valid,

    output logic [11:0]             lane_status,
    output logic                    align_done,
    output logic [15:0]             adjust_req
);

    logic [2:0] pattern;
    logic [2:0] lane_count;

    always_comb begin
        // TPS4 由 bit2 指示，其余按 bits1:0
        if (training_pattern_set[3:0] == 4'h0) begin
            pattern = 3'd0;
        end else if (training_pattern_set[2]) begin
            pattern = 3'd4;
        end else begin
            pattern = {1'b0, training_pattern_set[1:0]};
        end
    end

    always_comb begin
        case (lane_count_set)
            5'd1:    lane_count = 3'd1;
            5'd2:    lane_count = 3'd2;
            5'd4:    lane_count = 3'd4;
            default: lane_count = 3'd0;
        endcase
    end

    logic [LANES-1:0] cr_done;
    logic [LANES-1:0] eq_done;
    logic [LANES-1:0] symbol_locked;

    dp_rx_training #(
        .LANES (LANES),
        .SPL   (SPL)
    ) u_train (
        .clk          (clk),
        .rst          (rst),
        .pattern      (pattern),
        .lane_count   (lane_count),
        .rx_data      (rx_data),
        .rx_k         (rx_k),
        .rx_code_err  (rx_code_err),
        .rx_disp_err  (rx_disp_err),
        .rx_raw       (rx_raw),
        .rx_valid     (rx_valid),
        .cr_done      (cr_done),
        .eq_done      (eq_done),
        .symbol_locked(symbol_locked),
        .align_done   (align_done),
        .adjust_req   (adjust_req)
    );

    genvar gi;
    generate
        for (gi = 0; gi < LANES; gi++) begin : g_status
            assign lane_status[gi*3 +: 3] = {symbol_locked[gi],
                                             eq_done[gi],
                                             cr_done[gi]};
        end
    endgenerate

    /* verilator lint_off UNUSEDSIGNAL */
    logic unused_tps_cfg;
    assign unused_tps_cfg = ^training_pattern_set[7:4];
    /* verilator lint_on UNUSEDSIGNAL */

endmodule
