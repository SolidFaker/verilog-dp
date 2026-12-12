`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// vtg_line_checker（仅仿真）
//   - 逐行检查 DE 数、DE 是否越界、hsync 宽度
// -----------------------------------------------------------------------------
module vtg_line_checker #(
    parameter int unsigned H_ACTIVE = 1920,
    parameter int unsigned H_TOTAL  = 2200,
    parameter int unsigned H_SYNC   = 44
) (
    input  logic        clk,
    input  logic        rst,
    input  logic        enable,
    input  logic [15:0] x,
    input  logic        hsync,
    input  logic        de,
    output logic [31:0] errors
);

    localparam logic [15:0] H_ACT_16  = H_ACTIVE[15:0];
    localparam logic [15:0] H_LAST_16 = H_TOTAL[15:0] - 16'd1;
    localparam int unsigned H_SYNC_I = H_SYNC;

    int unsigned de_line;
    int unsigned hs_width;
    logic        prev_hs;

    always_ff @(posedge clk) begin
        if (rst) begin
            de_line  <= 0;
            hs_width <= 0;
            prev_hs  <= 1'b0;
            errors   <= 0;
        end else if (enable) begin
            if (de) begin
                if (x >= H_ACT_16) begin
                    errors <= errors + 1;
                end
                de_line <= de_line + 1;
            end

            if (x == H_LAST_16) begin
                if (de_line != H_ACTIVE) begin
                    errors <= errors + 1;
                end
                de_line <= 0;
            end

            if (hsync) begin
                hs_width <= hs_width + 1;
            end else if (prev_hs) begin
                if (hs_width != H_SYNC_I) begin
                    errors <= errors + 1;
                end
                hs_width <= 0;
            end
            prev_hs <= hsync;
        end
    end

endmodule
