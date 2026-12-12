`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rx_audio_sdp
//   - 4-lane 音频 SDP 解析：Audio_Stream (02h)、Audio_TimeStamp (01h)、
//     INFOFRAME v1.2 (84h)
//   - 检测 SS，恢复头部/头部 ECC，按 lane 对逆交织负载并校验 4 字节 ECC 块
//   - 输出 32 字节负载、长度、ECC 状态；Audio_Stream 额外输出 4 个
//     IEC60958 子帧（lane0..3）
// -----------------------------------------------------------------------------
module dp_rx_audio_sdp (
    input  logic         clk,
    input  logic         rst,

    input  logic [31:0]  sym,
    input  logic [3:0]   k,
    input  logic         row_valid,

    output logic [7:0]   hb0,
    output logic [7:0]   hb1,
    output logic [7:0]   hb2,
    output logic [7:0]   hb3,
    output logic [255:0] payload,
    output logic [5:0]   payload_len,
    output logic         pkt_valid,
    output logic         ecc_ok,
    output logic [127:0] subframe,
    output logic         subframe_valid
);

    import dp_kcodes_pkg::*;

    typedef enum logic [2:0] {
        ST_IDLE,
        ST_HDR,
        ST_HDR_P,
        ST_DATA
    } state_t;

    state_t state_q;

    logic [31:0]  hdr_raw;
    logic [7:0]   db [0:31];
    logic [7:0]   hb0_q, hb1_q, hb2_q, hb3_q;
    logic [5:0]   total_rows_q;
    logic [5:0]   payload_len_q;
    logic [3:0]   row_idx;
    logic         ecc_ok_r;
    logic         pkt_valid_r;
    logic [7:0]   pkt_type_q;

    // 头部数据行逆交织
    logic [7:0] hb0_c, hb1_c, hb2_c, hb3_c;
    always_comb begin
        hb0_c = {hdr_raw[15:12], hdr_raw[3:0]};
        hb1_c = {hdr_raw[7:4],   hdr_raw[11:8]};
        hb2_c = {hdr_raw[31:28], hdr_raw[19:16]};
        hb3_c = {hdr_raw[23:20], hdr_raw[27:24]};
    end

    // 头部 ECC 行逆交织（当前 sym）
    logic [7:0] hp0_s, hp1_s, hp2_s, hp3_s;
    always_comb begin
        hp0_s = {sym[15:12], sym[3:0]};
        hp1_s = {sym[7:4],   sym[11:8]};
        hp2_s = {sym[31:28], sym[19:16]};
        hp3_s = {sym[23:20], sym[27:24]};
    end

    logic [3:0] hdr_par_ok;
    always_comb begin
        hdr_par_ok[0] = (hp0_s == dp_audio_pkg::ecc_byte(hb0_c));
        hdr_par_ok[1] = (hp1_s == dp_audio_pkg::ecc_byte(hb1_c));
        hdr_par_ok[2] = (hp2_s == dp_audio_pkg::ecc_byte(hb2_c));
        hdr_par_ok[3] = (hp3_s == dp_audio_pkg::ecc_byte(hb3_c));
    end

    // 负载字节逆交织
    function automatic logic [7:0] rec_byte(input logic [31:0] s, input int unsigned lane);
        case (lane)
            0:       return {s[15:12], s[3:0]};
            1:       return {s[7:4],   s[11:8]};
            2:       return {s[31:28], s[19:16]};
            default: return {s[23:20], s[27:24]};
        endcase
    endfunction

    logic [1:0]  group;
    logic [2:0]  sub;
    logic [3:0]  pay_par_ok;
    logic [31:0] lane_word [0:3];

    always_comb begin
        if (row_idx < 4'd5) begin
            group = 2'd0;
            sub   = row_idx[2:0];
        end else begin
            group = 2'd1;
            sub   = 3'(int'(row_idx) - 5);
        end

        for (int unsigned l = 0; l < 4; l++) begin
            lane_word[l] = {db[group*16 + 12 + l],
                            db[group*16 + 8 + l],
                            db[group*16 + 4 + l],
                            db[group*16 + l]};
            pay_par_ok[l] = (rec_byte(sym, l) ==
                             dp_audio_pkg::ecc_word(lane_word[l]));
        end
    end

    always_comb begin
        payload = 256'h0;
        for (int unsigned i = 0; i < 32; i++) begin
            payload[i*8 +: 8] = db[i];
        end
    end

    always_comb begin
        subframe = 128'h0;
        for (int unsigned l = 0; l < 4; l++) begin
            subframe[l*32 +: 32] = {db[12 + l], db[8 + l], db[4 + l], db[l]};
        end
    end

    assign hb0 = hb0_q;
    assign hb1 = hb1_q;
    assign hb2 = hb2_q;
    assign hb3 = hb3_q;
    assign payload_len = payload_len_q;
    assign pkt_valid = pkt_valid_r;
    assign ecc_ok = ecc_ok_r;
    assign subframe_valid = pkt_valid_r && (pkt_type_q == 8'h02);

    logic ss_row;
    always_comb begin
        ss_row = row_valid && (&k) && (sym[7:0] == DP_CTRL_SS) &&
                 (sym[15:8] == DP_CTRL_SS) && (sym[23:16] == DP_CTRL_SS) &&
                 (sym[31:24] == DP_CTRL_SS);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state_q       <= ST_IDLE;
            hdr_raw       <= 32'h0;
            hb0_q         <= 8'h0;
            hb1_q         <= 8'h0;
            hb2_q         <= 8'h0;
            hb3_q         <= 8'h0;
            total_rows_q  <= 6'd0;
            payload_len_q <= 6'd0;
            pkt_type_q    <= 8'h0;
            row_idx       <= 4'd0;
            ecc_ok_r      <= 1'b0;
            pkt_valid_r   <= 1'b0;
            for (int unsigned i = 0; i < 32; i++) begin
                db[i] <= 8'h0;
            end
        end else begin
            pkt_valid_r <= 1'b0;

            case (state_q)
                ST_IDLE: begin
                    if (ss_row) begin
                        for (int unsigned i = 0; i < 32; i++) begin
                            db[i] <= 8'h0;
                        end
                        ecc_ok_r <= 1'b1;
                        state_q  <= ST_HDR;
                    end
                end

                ST_HDR: begin
                    if (row_valid) begin
                        hdr_raw <= sym;
                        state_q <= ST_HDR_P;
                    end
                end

                ST_HDR_P: begin
                    if (row_valid) begin
                        hb0_q      <= hb0_c;
                        hb1_q      <= hb1_c;
                        hb2_q      <= hb2_c;
                        hb3_q      <= hb3_c;
                        pkt_type_q <= hb1_c;
                        if (!(&hdr_par_ok)) begin
                            ecc_ok_r <= 1'b0;
                        end
                        if (hb1_c == 8'h02) begin
                            total_rows_q  <= 6'd5;
                            payload_len_q <= 6'd16;
                            row_idx       <= 4'd0;
                            state_q       <= ST_DATA;
                        end else if (hb1_c == 8'h01) begin
                            total_rows_q  <= 6'd11;
                            payload_len_q <= 6'd24;
                            row_idx       <= 4'd0;
                            state_q       <= ST_DATA;
                        end else if (hb1_c == 8'h84) begin
                            total_rows_q  <= 6'd11;
                            payload_len_q <= 6'd32;
                            row_idx       <= 4'd0;
                            state_q       <= ST_DATA;
                        end else begin
                            total_rows_q  <= 6'd0;
                            payload_len_q <= 6'd0;
                            ecc_ok_r      <= 1'b0;
                            pkt_valid_r   <= 1'b1;
                            state_q       <= ST_IDLE;
                        end
                    end
                end

                ST_DATA: begin
                    if (row_valid) begin
                        if (sub < 3'd4) begin
                            for (int unsigned l = 0; l < 4; l++) begin
                                db[group*16 + sub*4 + l] <= rec_byte(sym, l);
                            end
                        end else if (row_idx < 4'd10) begin
                            if (!(&pay_par_ok)) begin
                                ecc_ok_r <= 1'b0;
                            end
                        end

                        if ({2'b00, row_idx} == (total_rows_q - 6'd1)) begin
                            pkt_valid_r <= 1'b1;
                            state_q     <= ST_IDLE;
                        end else begin
                            row_idx <= row_idx + 4'd1;
                        end
                    end
                end

                default: state_q <= ST_IDLE;
            endcase
        end
    end

endmodule
