`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rx_audio_sdp_1lane
//   - 1-lane Audio_Stream SDP 解析
//   - 逆交织 Figure 2-40 头部与 Figure 2-38 负载
//   - 输出头部、8 字节逻辑负载、两个子帧与 ECC 状态
// -----------------------------------------------------------------------------
module dp_rx_audio_sdp_1lane (
    input  logic        clk,
    input  logic        rst,

    input  logic [7:0]  sym,
    input  logic        k,
    input  logic        row_valid,

    output logic [7:0]  hb0,
    output logic [7:0]  hb1,
    output logic [7:0]  hb2,
    output logic [7:0]  hb3,
    output logic [63:0] payload,
    output logic [5:0]  payload_len,
    output logic        pkt_valid,
    output logic        ecc_ok,
    output logic [63:0] subframe,
    output logic        subframe_valid
);

    import dp_kcodes_pkg::*;

    typedef enum logic [1:0] {
        ST_IDLE,
        ST_ROW,
        ST_FINISH
    } state_t;

    state_t state_q;

    logic [4:0]  row;
    logic [7:0]  b [0:17];
    logic [7:0]  hb0_q, hb1_q, hb2_q, hb3_q;
    logic [31:0] w0_q, w1_q;
    logic        ecc_ok_r;
    logic        pkt_valid_r;

    assign hb0 = hb0_q;
    assign hb1 = hb1_q;
    assign hb2 = hb2_q;
    assign hb3 = hb3_q;
    assign payload_len = 6'd8;
    assign pkt_valid = pkt_valid_r;
    assign ecc_ok = ecc_ok_r;
    assign subframe = {w1_q, w0_q};
    assign subframe_valid = pkt_valid_r;

    always_comb begin
        payload[7:0]   = w0_q[7:0];
        payload[15:8]  = w1_q[7:0];
        payload[23:16] = w0_q[15:8];
        payload[31:24] = w1_q[15:8];
        payload[39:32] = w0_q[23:16];
        payload[47:40] = w1_q[23:16];
        payload[55:48] = w0_q[31:24];
        payload[63:56] = w1_q[31:24];
    end

    // 组合逆交织
    logic [31:0] h0, h1;
    logic [79:0] pv;
    logic [7:0]  hb0_c, hb1_c, hb2_c, hb3_c;
    logic [7:0]  pb0_c, pb1_c, pb2_c, pb3_c;
    logic [31:0] w0_c, w1_c;
    logic [7:0]  wp0_c, wp1_c;
    logic [3:0]  d0l, d1l, d0h, d1h;

    always_comb begin
        h0 = {b[3], b[2], b[1], b[0]};
        h1 = {b[7], b[6], b[5], b[4]};
        pv = {b[17], b[16], b[15], b[14], b[13], b[12],
              b[11], b[10], b[9], b[8]};

        hb0_c = {h0[19:16], h0[7:4]};
        hb1_c = {h0[23:20], h0[3:0]};
        pb0_c = {h0[27:24], h0[15:12]};
        pb1_c = {h0[31:28], h0[11:8]};
        hb2_c = {h1[19:16], h1[7:4]};
        hb3_c = {h1[23:20], h1[3:0]};
        pb2_c = {h1[27:24], h1[15:12]};
        pb3_c = {h1[31:28], h1[11:8]};

        for (int unsigned r = 0; r < 4; r++) begin
            d0l = pv[r*8 + 4 +: 4];
            d1l = pv[r*8 +: 4];
            d1h = pv[(5+r)*8 + 4 +: 4];
            d0h = pv[(5+r)*8 +: 4];
            w0_c[r*8 +: 8] = {d0h, d0l};
            w1_c[r*8 +: 8] = {d1h, d1l};
        end
        wp0_c = {pv[75:72], pv[39:36]};
        wp1_c = {pv[79:76], pv[35:32]};
    end

    logic ss_row;
    always_comb begin
        ss_row = row_valid && k && (sym == DP_CTRL_SS);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state_q     <= ST_IDLE;
            row         <= 5'd0;
            hb0_q       <= 8'h0;
            hb1_q       <= 8'h0;
            hb2_q       <= 8'h0;
            hb3_q       <= 8'h0;
            w0_q        <= 32'h0;
            w1_q        <= 32'h0;
            ecc_ok_r    <= 1'b0;
            pkt_valid_r <= 1'b0;
            for (int unsigned i = 0; i < 18; i++) begin
                b[i] <= 8'h0;
            end
        end else begin
            pkt_valid_r <= 1'b0;

            case (state_q)
                ST_IDLE: begin
                    if (ss_row) begin
                        ecc_ok_r <= 1'b1;
                        row      <= 5'd1;
                        state_q  <= ST_ROW;
                    end
                end

                ST_ROW: begin
                    if (row_valid) begin
                        b[row - 5'd1] <= sym;
                        if (row == 5'd18) begin
                            state_q <= ST_FINISH;
                        end else begin
                            row <= row + 5'd1;
                        end
                    end
                end

                ST_FINISH: begin
                    hb0_q <= hb0_c;
                    hb1_q <= hb1_c;
                    hb2_q <= hb2_c;
                    hb3_q <= hb3_c;
                    w0_q  <= w0_c;
                    w1_q  <= w1_c;
                    if ((pb0_c != dp_audio_pkg::ecc_byte(hb0_c)) ||
                        (pb1_c != dp_audio_pkg::ecc_byte(hb1_c)) ||
                        (pb2_c != dp_audio_pkg::ecc_byte(hb2_c)) ||
                        (pb3_c != dp_audio_pkg::ecc_byte(hb3_c)) ||
                        (wp0_c != dp_audio_pkg::ecc_word(w0_c)) ||
                        (wp1_c != dp_audio_pkg::ecc_word(w1_c))) begin
                        ecc_ok_r <= 1'b0;
                    end
                    pkt_valid_r <= 1'b1;
                    state_q     <= ST_IDLE;
                end

                default: state_q <= ST_IDLE;
            endcase
        end
    end

endmodule
