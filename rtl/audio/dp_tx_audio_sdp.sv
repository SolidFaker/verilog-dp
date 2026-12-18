`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_audio_sdp
//   - 4-lane、2 声道 LPCM Audio_Stream SDP 打包
//   - 每次 start 发送一个最小时长包：SS + 头/头 ECC + 4 字节负载/负载 ECC
//   - 负载按 Figure 2-23 的 2 声道 4-lane 映射：
//       lane0=S0_Ch1, lane1=S0_Ch2, lane2=S1_Ch1, lane3=S1_Ch2
//   - ECC 使用 dp_audio_pkg 的 RS(15,13)/GF(16) 编码，并按 Figure 2-37/2-39
//     做 lane 对（0/1、2/3）的 nibble 交织
// -----------------------------------------------------------------------------
module dp_tx_audio_sdp #(
    parameter logic [7:0] SDP_ID        = 8'h00,
    parameter logic [3:0] CODING_TYPE   = 4'h0,
    parameter logic [2:0] CHANNEL_COUNT = 3'd1
) (
    input  logic        clk,
    input  logic        rst,
    input  logic        start,

    input  logic [23:0] s0_l,
    input  logic [23:0] s0_r,
    input  logic [23:0] s1_l,
    input  logic [23:0] s1_r,

    output logic [31:0] sym,
    output logic [3:0]  k,
    output logic        row_valid,
    output logic        done
);

    import dp_kcodes_pkg::*;

    localparam logic [7:0] HB0 = SDP_ID;
    localparam logic [7:0] HB1 = 8'h02; // Audio_Stream
    localparam logic [7:0] HB2 = 8'h00;
    localparam logic [7:0] HB3 = {CODING_TYPE, 1'b0, CHANNEL_COUNT};

    typedef enum logic [1:0] {
        ST_IDLE,
        ST_ROW,
        ST_DONE
    } state_t;

    state_t state_q;

    logic [23:0] s0_l_q, s0_r_q, s1_l_q, s1_r_q;
    logic [3:0]  row;
    logic        done_r;

    logic [31:0] word    [0:3];
    logic [7:0]  word_p  [0:3];
    logic [7:0]  hdr_p   [0:3];

    // IEC60958 子帧（L=子帧1、R=子帧2；24-bit LPCM，SP=1）
    always_comb begin
        word[0] = dp_audio_pkg::iec60958_word(
            .sample(s0_l_q), .preamble(2'b01), .validity(1'b0),
            .user(1'b0), .channel_status(1'b0), .sample_present(1'b1));
        word[1] = dp_audio_pkg::iec60958_word(
            .sample(s0_r_q), .preamble(2'b10), .validity(1'b0),
            .user(1'b0), .channel_status(1'b0), .sample_present(1'b1));
        word[2] = dp_audio_pkg::iec60958_word(
            .sample(s1_l_q), .preamble(2'b01), .validity(1'b0),
            .user(1'b0), .channel_status(1'b0), .sample_present(1'b1));
        word[3] = dp_audio_pkg::iec60958_word(
            .sample(s1_r_q), .preamble(2'b10), .validity(1'b0),
            .user(1'b0), .channel_status(1'b0), .sample_present(1'b1));
        for (int unsigned l = 0; l < 4; l++) begin
            word_p[l] = dp_audio_pkg::ecc_word(word[l]);
        end
        hdr_p[0] = dp_audio_pkg::ecc_byte(HB0);
        hdr_p[1] = dp_audio_pkg::ecc_byte(HB1);
        hdr_p[2] = dp_audio_pkg::ecc_byte(HB2);
        hdr_p[3] = dp_audio_pkg::ecc_byte(HB3);
    end

    // 头部字节按 lane 对交织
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

    // 负载字节按 lane 对交织：偶数 lane 取对端高 nibble + 本端低 nibble
    function automatic logic [7:0] pay_data(input logic [1:0] lane, input logic [1:0] b);
        logic [7:0] a_byte;
        logic [7:0] b_byte;
        if ((lane == 2'd0) || (lane == 2'd1)) begin
            a_byte = word[0][b*8 +: 8];
            b_byte = word[1][b*8 +: 8];
        end else begin
            a_byte = word[2][b*8 +: 8];
            b_byte = word[3][b*8 +: 8];
        end
        if ((lane == 2'd0) || (lane == 2'd2)) begin
            return {b_byte[7:4], a_byte[3:0]};
        end else begin
            return {a_byte[7:4], b_byte[3:0]};
        end
    endfunction

    function automatic logic [7:0] pay_par(input logic [1:0] lane);
        case (lane)
            2'd0:    return {word_p[1][7:4], word_p[0][3:0]};
            2'd1:    return {word_p[0][7:4], word_p[1][3:0]};
            2'd2:    return {word_p[3][7:4], word_p[2][3:0]};
            default: return {word_p[2][7:4], word_p[3][3:0]};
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
            end else if (row < 4'd7) begin
                for (int unsigned l = 0; l < 4; l++) begin
                    sym[l*8 +: 8] = pay_data(l[1:0], row[1:0] - 2'd3);
                end
            end else if (row == 4'd7) begin
                for (int unsigned l = 0; l < 4; l++) begin
                    sym[l*8 +: 8] = pay_par(l[1:0]);
                end
            end else begin
                // DP 2.0 Figure 2-23: the SDP ends with SE on all lanes.
                for (int unsigned l = 0; l < 4; l++) begin
                    sym[l*8 +: 8] = DP_CTRL_SE;
                end
                k = 4'hF;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state_q <= ST_IDLE;
            row     <= 3'd0;
            done_r  <= 1'b0;
            s0_l_q  <= 24'h0;
            s0_r_q  <= 24'h0;
            s1_l_q  <= 24'h0;
            s1_r_q  <= 24'h0;
        end else begin
            done_r <= 1'b0;

            case (state_q)
                ST_IDLE: begin
                    if (start) begin
                        s0_l_q  <= s0_l;
                        s0_r_q  <= s0_r;
                        s1_l_q  <= s1_l;
                        s1_r_q  <= s1_r;
                        row     <= 4'd0;
                        state_q <= ST_ROW;
                    end
                end

                ST_ROW: begin
                    if (row == 4'd8) begin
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
