`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_audio_infoframe
//   - 4-lane INFOFRAME SDP v1.2（Audio InfoFrame）打包
//   - 32 字节 CTA 负载（DB0..DB31，后 4 字节通常为零填充）
//   - 行序列：SS、头/头 ECC、组 0（4×4 字节）/ECC、组 1/ECC、SE
//   - 头部与负载按 lane 对 nibble 交织（Figure 2-37/2-39）
// -----------------------------------------------------------------------------
module dp_tx_audio_infoframe #(
    parameter logic [7:0] SDP_ID = 8'h00
) (
    input  logic         clk,
    input  logic         rst,
    input  logic         start,

    input  logic [255:0] payload,

    output logic [31:0]  sym,
    output logic [3:0]   k,
    output logic         row_valid,
    output logic         done
);

    import dp_kcodes_pkg::*;

    localparam logic [7:0] HB0 = SDP_ID;
    localparam logic [7:0] HB1 = 8'h84; // 80h + Audio InfoFrame (04h)
    localparam logic [7:0] HB2 = 8'h1B; // 28-byte CTA payload
    localparam logic [7:0] HB3 = 8'h48; // version 0x12 << 2

    typedef enum logic [1:0] {
        ST_IDLE,
        ST_ROW,
        ST_DONE
    } state_t;

    state_t state_q;

    logic [255:0] pay_q;
    logic [3:0]   row;
    logic         done_r;

    logic [31:0] word   [0:7];
    logic [7:0]  word_p [0:7];
    logic [7:0]  hdr_p  [0:3];

    function automatic logic [7:0] pl(input int unsigned i);
        return pay_q[i*8 +: 8];
    endfunction

    always_comb begin
        word[0] = {pl(12), pl(8),  pl(4),  pl(0)};
        word[1] = {pl(13), pl(9),  pl(5),  pl(1)};
        word[2] = {pl(14), pl(10), pl(6),  pl(2)};
        word[3] = {pl(15), pl(11), pl(7),  pl(3)};
        word[4] = {pl(28), pl(24), pl(20), pl(16)};
        word[5] = {pl(29), pl(25), pl(21), pl(17)};
        word[6] = {pl(30), pl(26), pl(22), pl(18)};
        word[7] = {pl(31), pl(27), pl(23), pl(19)};
        for (int unsigned i = 0; i < 8; i++) begin
            word_p[i] = dp_audio_pkg::ecc_word(word[i]);
        end
        hdr_p[0] = dp_audio_pkg::ecc_byte(HB0);
        hdr_p[1] = dp_audio_pkg::ecc_byte(HB1);
        hdr_p[2] = dp_audio_pkg::ecc_byte(HB2);
        hdr_p[3] = dp_audio_pkg::ecc_byte(HB3);
    end

    function automatic logic [7:0] hdr_data(input logic [1:0] lane);
        case (lane)
            2'd0:    return {HB1[7:4], HB0[3:0]};
            2'd1:    return {HB0[7:4], HB1[3:0]};
            2'd2:    return {HB3[7:4], HB2[3:0]};
            default: return {HB2[7:4], HB3[3:0]};
        endcase
    endfunction

    function automatic logic [7:0] hdr_par(input logic [1:0] lane);
        case (lane)
            2'd0:    return {hdr_p[1][7:4], hdr_p[0][3:0]};
            2'd1:    return {hdr_p[0][7:4], hdr_p[1][3:0]};
            2'd2:    return {hdr_p[3][7:4], hdr_p[2][3:0]};
            default: return {hdr_p[2][7:4], hdr_p[3][3:0]};
        endcase
    endfunction

    // group 选择（0/1），row 内字节索引
    function automatic logic [7:0] pay_byte(
        input logic [3:0] r,       // 3..6 -> group0 byte 0..3, 8..11 -> group1
        input logic [1:0] lane
    );
        logic [1:0]  b;
        logic [2:0]  gi;
        logic [7:0]  a_byte, b_byte;
        if (r < 4'd7) begin
            gi = 3'd0;
            b  = r[1:0] - 2'd3;
        end else begin
            gi = 3'd1;
            b  = r[1:0];
        end
        if ((lane == 2'd0) || (lane == 2'd1)) begin
            a_byte = word[gi*4 + 0][b*8 +: 8];
            b_byte = word[gi*4 + 1][b*8 +: 8];
        end else begin
            a_byte = word[gi*4 + 2][b*8 +: 8];
            b_byte = word[gi*4 + 3][b*8 +: 8];
        end
        if ((lane == 2'd0) || (lane == 2'd2)) begin
            return {b_byte[7:4], a_byte[3:0]};
        end else begin
            return {a_byte[7:4], b_byte[3:0]};
        end
    endfunction

    function automatic logic [7:0] pay_par(input logic [2:0] gi, input logic [1:0] lane);
        case (lane)
            2'd0:    return {word_p[gi*4 + 1][7:4], word_p[gi*4 + 0][3:0]};
            2'd1:    return {word_p[gi*4 + 0][7:4], word_p[gi*4 + 1][3:0]};
            2'd2:    return {word_p[gi*4 + 3][7:4], word_p[gi*4 + 2][3:0]};
            default: return {word_p[gi*4 + 2][7:4], word_p[gi*4 + 3][3:0]};
        endcase
    endfunction

    assign done = done_r;

    always_comb begin
        sym       = 32'h0;
        k         = 4'h0;
        row_valid = 1'b0;

        if (state_q == ST_ROW) begin
            row_valid = 1'b1;
            if (row == 4'd0) begin
                for (int unsigned l = 0; l < 4; l++) begin
                    sym[l*8 +: 8] = DP_CTRL_SS;
                end
                k = 4'hF;
            end else if (row == 4'd1) begin
                for (int unsigned l = 0; l < 4; l++) begin
                    sym[l*8 +: 8] = hdr_data(l[1:0]);
                end
            end else if (row == 4'd2) begin
                for (int unsigned l = 0; l < 4; l++) begin
                    sym[l*8 +: 8] = hdr_par(l[1:0]);
                end
            end else if (row == 4'd7) begin
                for (int unsigned l = 0; l < 4; l++) begin
                    sym[l*8 +: 8] = pay_par(3'd0, l[1:0]);
                end
            end else if (row == 4'd12) begin
                for (int unsigned l = 0; l < 4; l++) begin
                    sym[l*8 +: 8] = pay_par(3'd1, l[1:0]);
                end
            end else if (row == 4'd13) begin
                for (int unsigned l = 0; l < 4; l++) begin
                    sym[l*8 +: 8] = DP_CTRL_SE;
                end
                k = 4'hF;
            end else begin
                for (int unsigned l = 0; l < 4; l++) begin
                    sym[l*8 +: 8] = pay_byte(row, l[1:0]);
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state_q <= ST_IDLE;
            row     <= 4'd0;
            done_r  <= 1'b0;
            pay_q   <= 256'h0;
        end else begin
            done_r <= 1'b0;

            case (state_q)
                ST_IDLE: begin
                    if (start) begin
                        pay_q   <= payload;
                        row     <= 4'd0;
                        state_q <= ST_ROW;
                    end
                end

                ST_ROW: begin
                    if (row == 4'd13) begin
                        state_q <= ST_DONE;
                    end else begin
                        row <= row + 4'd1;
                    end
                end

                ST_DONE: begin
                    done_r  <= 1'b1;
                    state_q <= ST_IDLE;
                end

                default: state_q <= ST_IDLE;
            endcase
        end
    end

endmodule
