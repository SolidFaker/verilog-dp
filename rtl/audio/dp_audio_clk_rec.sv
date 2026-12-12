`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_audio_clk_rec
//   - 基础音频时钟恢复模型：由 Maud/Naud 产生 Fs 采样使能
//   - Maud/Naud = 512*Fs/f_LS_Clk，因此每 Naud*512/Maud 个链路时钟产生
//     一个 sample_en
//   - 40-bit 小数累加器；Naud*512 最大约 2^33
// -----------------------------------------------------------------------------
module dp_audio_clk_rec (
    input  logic        clk,
    input  logic        rst,
    input  logic        enable,

    input  logic [23:0] maud,
    input  logic [23:0] naud,

    output logic        sample_en
);

    localparam int unsigned ACC_W = 40;

    logic [ACC_W-1:0] acc;
    logic [ACC_W-1:0] inc;
    logic [ACC_W-1:0] threshold;
    logic [ACC_W-1:0] acc_next;

    assign inc       = {{(ACC_W-24){1'b0}}, maud};
    assign threshold = {{(ACC_W-33){1'b0}}, naud, 9'b0};

    assign sample_en = enable && (maud != 24'h0) && (naud != 24'h0) &&
                       ((acc + inc) >= threshold);

    assign acc_next  = (acc + inc) - threshold;

    always_ff @(posedge clk) begin
        if (rst) begin
            acc <= '0;
        end else if (!enable || (maud == 24'h0) || (naud == 24'h0)) begin
            acc <= '0;
        end else if ((acc + inc) >= threshold) begin
            acc <= acc_next;
        end else begin
            acc <= acc + inc;
        end
    end

endmodule
