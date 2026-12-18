`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rx_clk_rec
//   - RX 像素时钟恢复基础模型：由 Mvid/Nvid 产生像素使能
//   - Mvid/Nvid = Fpixel / F_LS_Clk；每个链路时钟累加 Mvid，达到 Nvid
//     时产生一个 pix_en 并减去 Nvid
//   - 仅生成使能，不生成真实时钟；上层可用 pix_en 门控时序发生器/像素 FIFO
// -----------------------------------------------------------------------------
module dp_rx_clk_rec #(
    parameter int unsigned ACC_W = 26
) (
    input  logic        clk,
    input  logic        rst,
    input  logic        enable,

    input  logic [23:0] mvid,
    input  logic [23:0] nvid,

    output logic        pix_en,
    output logic        unsupported
);

    logic [ACC_W-1:0] acc;
    logic [ACC_W-1:0] inc;
    logic [ACC_W-1:0] modv;

    assign inc   = {{(ACC_W-24){1'b0}}, mvid};
    assign modv  = {{(ACC_W-24){1'b0}}, nvid};
    assign unsupported = enable && (mvid != 24'h0) && (nvid != 24'h0) &&
                         (mvid >= nvid);
    assign pix_en = enable && (mvid != 24'h0) && (nvid != 24'h0) &&
                    (mvid < nvid) && ((acc + inc) >= modv);

    always_ff @(posedge clk) begin
        if (rst) begin
            acc <= '0;
        end else if (!enable || (mvid == 24'h0) || (nvid == 24'h0) ||
                     (mvid >= nvid)) begin
            acc <= '0;
        end else if ((acc + inc) >= modv) begin
            acc <= (acc + inc) - modv;
        end else begin
            acc <= acc + inc;
        end
    end

endmodule
