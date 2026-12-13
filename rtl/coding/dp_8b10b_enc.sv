`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_8b10b_enc
//   - DP 8b/10b 编码器，每 lane 每时钟 SPL 个符号
//   - 运行不一致性（RD）由 disparity 状态维护，初始 RD-
//   - 输出符号 bit0 = 8b/10b 码组位 a（最先上线）
//   - 输出寄存 1 拍；disp_rst 同步复位 RD 与输出
//   - 码表来源: MIT-licensed encdec8b10b 参考表 + ANSI INCITS 230 码组
// -----------------------------------------------------------------------------
module dp_8b10b_enc #(
    parameter int unsigned SPL = 4
) (
    input  logic                 clk,
    input  logic                 rst,
    input  logic                 disp_rst,
    input  logic [SPL*8-1:0]     data,
    input  logic [SPL-1:0]       k,
    output logic [SPL*10-1:0]    sym,
    output logic                 disparity,
    output logic                 k_err
);

    logic [SPL*10-1:0] sym_d;
    logic              disparity_d;
    logic              k_err_d;

    logic [7:0]  byte_s;
    logic [4:0]  low5;
    logic [2:0]  high3;
    logic [6:0]  e6;
    logic [4:0]  e4;
    logic [11:0] ek;
    logic [9:0]  sym_s;
    logic        rd;
    logic        nrd;

    // 组合：按 SPL 串行展开，保持符号间的 RD 依赖
    always_comb begin
        rd          = disp_rst ? 1'b0 : disparity;
        sym_d       = '0;
        k_err_d     = 1'b0;
        byte_s      = '0;
        low5        = '0;
        high3       = '0;
        e6          = '0;
        e4          = '0;
        ek          = '0;
        sym_s       = '0;
        nrd         = rd;
        disparity_d = disparity;

        for (int unsigned s = 0; s < SPL; s++) begin
            byte_s = data[s*8 +: 8];

            if (k[s]) begin
                ek = dp_enc_k(rd, byte_s);
                if (!ek[11]) begin
                    k_err_d = 1'b1;
                end
                sym_s = ek[9:0];
                nrd   = ek[10];
            end else begin
                low5  = byte_s[4:0];
                high3 = byte_s[7:5];
                e6    = dp_enc6(rd, low5);

                if (high3 == 3'd7) begin
                    e4 = dp_enc4_special(rd, low5);
                end else begin
                    e4 = dp_enc4(e6[6], high3);
                end

                sym_s = {e4[3:0], e6[5:0]};
                nrd   = e4[4];
            end

            sym_d[s*10 +: 10] = sym_s;
            rd = nrd;
        end

        disparity_d = rd;
    end

    // 时序：只寄存编码结果与 RD
    always_ff @(posedge clk) begin
        if (rst) begin
            sym       <= '0;
            disparity <= 1'b0;
            k_err     <= 1'b0;
        end else begin
            sym       <= sym_d;
            disparity <= disp_rst ? 1'b0 : disparity_d;
            k_err     <= k_err_d;
        end
    end

    // 5b/6b 编码表：{rd_after, b6}
    function automatic logic [6:0] dp_enc6(input logic rd_i, input logic [4:0] low5_i);
        logic [5:0] key;
        key = {rd_i, low5_i};
        unique case (key)
        6'h00: dp_enc6 = 7'h79;
        6'h01: dp_enc6 = 7'h6E;
        6'h02: dp_enc6 = 7'h6D;
        6'h03: dp_enc6 = 7'h23;
        6'h04: dp_enc6 = 7'h6B;
        6'h05: dp_enc6 = 7'h25;
        6'h06: dp_enc6 = 7'h26;
        6'h07: dp_enc6 = 7'h07;
        6'h08: dp_enc6 = 7'h67;
        6'h09: dp_enc6 = 7'h29;
        6'h0A: dp_enc6 = 7'h2A;
        6'h0B: dp_enc6 = 7'h0B;
        6'h0C: dp_enc6 = 7'h2C;
        6'h0D: dp_enc6 = 7'h0D;
        6'h0E: dp_enc6 = 7'h0E;
        6'h0F: dp_enc6 = 7'h7A;
        6'h10: dp_enc6 = 7'h76;
        6'h11: dp_enc6 = 7'h31;
        6'h12: dp_enc6 = 7'h32;
        6'h13: dp_enc6 = 7'h13;
        6'h14: dp_enc6 = 7'h34;
        6'h15: dp_enc6 = 7'h15;
        6'h16: dp_enc6 = 7'h16;
        6'h17: dp_enc6 = 7'h57;
        6'h18: dp_enc6 = 7'h73;
        6'h19: dp_enc6 = 7'h19;
        6'h1A: dp_enc6 = 7'h1A;
        6'h1B: dp_enc6 = 7'h5B;
        6'h1C: dp_enc6 = 7'h1C;
        6'h1D: dp_enc6 = 7'h5D;
        6'h1E: dp_enc6 = 7'h5E;
        6'h1F: dp_enc6 = 7'h75;
        6'h20: dp_enc6 = 7'h06;
        6'h21: dp_enc6 = 7'h11;
        6'h22: dp_enc6 = 7'h12;
        6'h23: dp_enc6 = 7'h63;
        6'h24: dp_enc6 = 7'h14;
        6'h25: dp_enc6 = 7'h65;
        6'h26: dp_enc6 = 7'h66;
        6'h27: dp_enc6 = 7'h78;
        6'h28: dp_enc6 = 7'h18;
        6'h29: dp_enc6 = 7'h69;
        6'h2A: dp_enc6 = 7'h6A;
        6'h2B: dp_enc6 = 7'h4B;
        6'h2C: dp_enc6 = 7'h6C;
        6'h2D: dp_enc6 = 7'h4D;
        6'h2E: dp_enc6 = 7'h4E;
        6'h2F: dp_enc6 = 7'h05;
        6'h30: dp_enc6 = 7'h09;
        6'h31: dp_enc6 = 7'h71;
        6'h32: dp_enc6 = 7'h72;
        6'h33: dp_enc6 = 7'h53;
        6'h34: dp_enc6 = 7'h74;
        6'h35: dp_enc6 = 7'h55;
        6'h36: dp_enc6 = 7'h56;
        6'h37: dp_enc6 = 7'h28;
        6'h38: dp_enc6 = 7'h0C;
        6'h39: dp_enc6 = 7'h59;
        6'h3A: dp_enc6 = 7'h5A;
        6'h3B: dp_enc6 = 7'h24;
        6'h3C: dp_enc6 = 7'h5C;
        6'h3D: dp_enc6 = 7'h22;
        6'h3E: dp_enc6 = 7'h21;
        6'h3F: dp_enc6 = 7'h0A;
            default: dp_enc6 = 7'h00;
        endcase
    endfunction

    // 3b/4b 编码表（high3 != 7）：{new_rd, b4}
    function automatic logic [4:0] dp_enc4(input logic rd_after_i, input logic [2:0] high3_i);
        logic [3:0] key;
        key = {rd_after_i, high3_i};
        unique case (key)
        4'h0: dp_enc4 = 5'h1D;
        4'h1: dp_enc4 = 5'h09;
        4'h2: dp_enc4 = 5'h0A;
        4'h3: dp_enc4 = 5'h03;
        4'h4: dp_enc4 = 5'h1B;
        4'h5: dp_enc4 = 5'h05;
        4'h6: dp_enc4 = 5'h06;
        4'h8: dp_enc4 = 5'h02;
        4'h9: dp_enc4 = 5'h19;
        4'hA: dp_enc4 = 5'h1A;
        4'hB: dp_enc4 = 5'h1C;
        4'hC: dp_enc4 = 5'h04;
        4'hD: dp_enc4 = 5'h15;
        4'hE: dp_enc4 = 5'h16;
            default: dp_enc4 = 5'h00;
        endcase
    endfunction

    // 3b/4b 编码表（high3 == 7，D.x.7 特例）：{new_rd, b4}
    function automatic logic [4:0] dp_enc4_special(input logic rd_i, input logic [4:0] low5_i);
        logic [5:0] key;
        key = {rd_i, low5_i};
        unique case (key)
        6'h00: dp_enc4_special = 5'h08;
        6'h01: dp_enc4_special = 5'h08;
        6'h02: dp_enc4_special = 5'h08;
        6'h03: dp_enc4_special = 5'h17;
        6'h04: dp_enc4_special = 5'h08;
        6'h05: dp_enc4_special = 5'h17;
        6'h06: dp_enc4_special = 5'h17;
        6'h07: dp_enc4_special = 5'h17;
        6'h08: dp_enc4_special = 5'h08;
        6'h09: dp_enc4_special = 5'h17;
        6'h0A: dp_enc4_special = 5'h17;
        6'h0B: dp_enc4_special = 5'h17;
        6'h0C: dp_enc4_special = 5'h17;
        6'h0D: dp_enc4_special = 5'h17;
        6'h0E: dp_enc4_special = 5'h17;
        6'h0F: dp_enc4_special = 5'h08;
        6'h10: dp_enc4_special = 5'h08;
        6'h11: dp_enc4_special = 5'h1E;
        6'h12: dp_enc4_special = 5'h1E;
        6'h13: dp_enc4_special = 5'h17;
        6'h14: dp_enc4_special = 5'h1E;
        6'h15: dp_enc4_special = 5'h17;
        6'h16: dp_enc4_special = 5'h17;
        6'h17: dp_enc4_special = 5'h08;
        6'h18: dp_enc4_special = 5'h08;
        6'h19: dp_enc4_special = 5'h17;
        6'h1A: dp_enc4_special = 5'h17;
        6'h1B: dp_enc4_special = 5'h08;
        6'h1C: dp_enc4_special = 5'h17;
        6'h1D: dp_enc4_special = 5'h08;
        6'h1E: dp_enc4_special = 5'h08;
        6'h1F: dp_enc4_special = 5'h08;
        6'h20: dp_enc4_special = 5'h17;
        6'h21: dp_enc4_special = 5'h17;
        6'h22: dp_enc4_special = 5'h17;
        6'h23: dp_enc4_special = 5'h08;
        6'h24: dp_enc4_special = 5'h17;
        6'h25: dp_enc4_special = 5'h08;
        6'h26: dp_enc4_special = 5'h08;
        6'h27: dp_enc4_special = 5'h08;
        6'h28: dp_enc4_special = 5'h17;
        6'h29: dp_enc4_special = 5'h08;
        6'h2A: dp_enc4_special = 5'h08;
        6'h2B: dp_enc4_special = 5'h01;
        6'h2C: dp_enc4_special = 5'h08;
        6'h2D: dp_enc4_special = 5'h01;
        6'h2E: dp_enc4_special = 5'h01;
        6'h2F: dp_enc4_special = 5'h17;
        6'h30: dp_enc4_special = 5'h17;
        6'h31: dp_enc4_special = 5'h08;
        6'h32: dp_enc4_special = 5'h08;
        6'h33: dp_enc4_special = 5'h08;
        6'h34: dp_enc4_special = 5'h08;
        6'h35: dp_enc4_special = 5'h08;
        6'h36: dp_enc4_special = 5'h08;
        6'h37: dp_enc4_special = 5'h17;
        6'h38: dp_enc4_special = 5'h17;
        6'h39: dp_enc4_special = 5'h08;
        6'h3A: dp_enc4_special = 5'h08;
        6'h3B: dp_enc4_special = 5'h17;
        6'h3C: dp_enc4_special = 5'h08;
        6'h3D: dp_enc4_special = 5'h17;
        6'h3E: dp_enc4_special = 5'h17;
        6'h3F: dp_enc4_special = 5'h17;
            default: dp_enc4_special = 5'h00;
        endcase
    endfunction

    // K 字符编码表：{valid, new_rd, sym10}
    function automatic logic [11:0] dp_enc_k(input logic rd_i, input logic [7:0] ch_i);
        logic [8:0] key;
        key = {rd_i, ch_i};
        unique case (key)
        9'h0F7: dp_enc_k = 12'h857; // K23_7
        9'h1F7: dp_enc_k = 12'hFA8; // K23_7
        9'h0FB: dp_enc_k = 12'h85B; // K27_7
        9'h1FB: dp_enc_k = 12'hFA4; // K27_7
        9'h01C: dp_enc_k = 12'h8BC; // K28_0
        9'h11C: dp_enc_k = 12'hF43; // K28_0
        9'h03C: dp_enc_k = 12'hE7C; // K28_1
        9'h13C: dp_enc_k = 12'h983; // K28_1
        9'h05C: dp_enc_k = 12'hEBC; // K28_2
        9'h15C: dp_enc_k = 12'h943; // K28_2
        9'h07C: dp_enc_k = 12'hF3C; // K28_3
        9'h17C: dp_enc_k = 12'h8C3; // K28_3
        9'h09C: dp_enc_k = 12'h93C; // K28_4
        9'h19C: dp_enc_k = 12'hEC3; // K28_4
        9'h0BC: dp_enc_k = 12'hD7C; // K28_5
        9'h1BC: dp_enc_k = 12'hA83; // K28_5
        9'h0DC: dp_enc_k = 12'hDBC; // K28_6
        9'h1DC: dp_enc_k = 12'hA43; // K28_6
        9'h0FC: dp_enc_k = 12'h87C; // K28_7
        9'h1FC: dp_enc_k = 12'hF83; // K28_7
        9'h0FD: dp_enc_k = 12'h85D; // K29_7
        9'h1FD: dp_enc_k = 12'hFA2; // K29_7
        9'h0FE: dp_enc_k = 12'h85E; // K30_7
        9'h1FE: dp_enc_k = 12'hFA1; // K30_7
            default: dp_enc_k = {1'b0, rd, 10'h000};
        endcase
    endfunction

endmodule
