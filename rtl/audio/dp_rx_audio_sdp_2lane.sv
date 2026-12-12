`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rx_audio_sdp_2lane
//   - 2-lane Audio_Stream SDP 解析
//   - 行序：SS、HB0/HB1、PB0/PB1、HB2/HB3、PB2/PB3、
//     S0_Ch1/Ch2 的 4 个数据行、PB4/PB5
//   - 逆交织恢复头部、子帧与 ECC
// -----------------------------------------------------------------------------
module dp_rx_audio_sdp_2lane (
    input  logic        clk,
    input  logic        rst,

    input  logic [15:0] sym,
    input  logic [1:0]  k,
    input  logic        row_valid,

    output logic [7:0]  hb0,
    output logic [7:0]  hb1,
    output logic [7:0]  hb2,
    output logic [7:0]  hb3,
    output logic [63:0] payload,       // DB0..DB7
    output logic [5:0]  payload_len,
    output logic        pkt_valid,
    output logic        ecc_ok,
    output logic [63:0] subframe,      // lane0=Ch1, lane1=Ch2
    output logic        subframe_valid
);

    import dp_kcodes_pkg::*;

    typedef enum logic [2:0] {
        ST_IDLE,
        ST_ROW
    } state_t;

    state_t state_q;

    logic [3:0]  row;
    logic [7:0]  hb0_q, hb1_q, hb2_q, hb3_q;
    logic [31:0] w0_q, w1_q;
    logic [7:0]  w0_b [0:3];
    logic [7:0]  w1_b [0:3];
    logic        ecc_ok_r;
    logic        pkt_valid_r;
    logic [1:0]  bidx_c;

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
        payload[7:0]   = w0_b[0];
        payload[15:8]  = w1_b[0];
        payload[23:16] = w0_b[1];
        payload[31:24] = w1_b[1];
        payload[39:32] = w0_b[2];
        payload[47:40] = w1_b[2];
        payload[55:48] = w0_b[3];
        payload[63:56] = w1_b[3];
    end

    function automatic logic [7:0] rec_a(input logic [3:0] hi, input logic [3:0] lo);
        return {hi, lo};
    endfunction
    function automatic logic [7:0] rec_b(input logic [3:0] hi, input logic [3:0] lo);
        return {hi, lo};
    endfunction

    always_comb begin
        if ((row >= 4'd5) && (row <= 4'd8)) begin
            bidx_c = 2'(row - 4'd5);
        end else begin
            bidx_c = 2'd0;
        end
    end

    logic ss_row;
    always_comb begin
        ss_row = row_valid && (&k) && (sym[7:0] == DP_CTRL_SS) &&
                 (sym[15:8] == DP_CTRL_SS);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state_q     <= ST_IDLE;
            row         <= 4'd0;
            hb0_q       <= 8'h0;
            hb1_q       <= 8'h0;
            hb2_q       <= 8'h0;
            hb3_q       <= 8'h0;
            w0_q        <= 32'h0;
            w1_q        <= 32'h0;
            ecc_ok_r    <= 1'b0;
            pkt_valid_r <= 1'b0;
            for (int unsigned i = 0; i < 4; i++) begin
                w0_b[i] <= 8'h0;
                w1_b[i] <= 8'h0;
            end
        end else begin
            pkt_valid_r <= 1'b0;

            case (state_q)
                ST_IDLE: begin
                    if (ss_row) begin
                        ecc_ok_r <= 1'b1;
                        row      <= 4'd1;
                        state_q  <= ST_ROW;
                    end
                end

                ST_ROW: begin
                    if (row_valid) begin
                        case (row)
                            4'd1: begin
                                hb0_q <= rec_a(sym[15:12], sym[3:0]);
                                hb1_q <= rec_b(sym[7:4], sym[11:8]);
                            end
                            4'd2: begin
                                if (rec_a(sym[15:12], sym[3:0]) != dp_audio_pkg::ecc_byte(hb0_q) ||
                                    rec_b(sym[7:4], sym[11:8]) != dp_audio_pkg::ecc_byte(hb1_q)) begin
                                    ecc_ok_r <= 1'b0;
                                end
                            end
                            4'd3: begin
                                hb2_q <= rec_a(sym[15:12], sym[3:0]);
                                hb3_q <= rec_b(sym[7:4], sym[11:8]);
                            end
                            4'd4: begin
                                if (rec_a(sym[15:12], sym[3:0]) != dp_audio_pkg::ecc_byte(hb2_q) ||
                                    rec_b(sym[7:4], sym[11:8]) != dp_audio_pkg::ecc_byte(hb3_q)) begin
                                    ecc_ok_r <= 1'b0;
                                end
                            end
                            4'd5, 4'd6, 4'd7, 4'd8: begin
                                w0_b[bidx_c] <= rec_a(sym[15:12], sym[3:0]);
                                w1_b[bidx_c] <= rec_b(sym[7:4], sym[11:8]);
                            end
                            4'd9: begin
                                w0_q <= {w0_b[3], w0_b[2], w0_b[1], w0_b[0]};
                                w1_q <= {w1_b[3], w1_b[2], w1_b[1], w1_b[0]};
                                if (rec_a(sym[15:12], sym[3:0]) != dp_audio_pkg::ecc_word(
                                        {w0_b[3], w0_b[2], w0_b[1], w0_b[0]}) ||
                                    rec_b(sym[7:4], sym[11:8]) != dp_audio_pkg::ecc_word(
                                        {w1_b[3], w1_b[2], w1_b[1], w1_b[0]})) begin
                                    ecc_ok_r <= 1'b0;
                                end
                                pkt_valid_r <= 1'b1;
                                state_q     <= ST_IDLE;
                            end
                            default: begin end
                        endcase
                        row <= row + 4'd1;
                    end
                end

                default: state_q <= ST_IDLE;
            endcase
        end
    end

endmodule
