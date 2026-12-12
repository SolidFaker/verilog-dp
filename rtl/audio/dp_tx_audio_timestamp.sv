`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_audio_timestamp
//   - 4-lane Audio_TimeStamp SDP：Maud[23:0] + Naud[23:0]
//   - 行序列（DP 2.0 Figure 2-22）：SS、头/头 ECC、Maud 组/ECC、
//     Naud 组/ECC、SE
//   - 每 lane 发送相同的 Maud/Naud 字节；头部按 lane 对 nibble 交织
// -----------------------------------------------------------------------------
module dp_tx_audio_timestamp #(
    parameter logic [7:0] SDP_ID = 8'h00
) (
    input  logic        clk,
    input  logic        rst,
    input  logic        start,

    input  logic [23:0] maud,
    input  logic [23:0] naud,

    output logic [31:0] sym,
    output logic [3:0]  k,
    output logic        row_valid,
    output logic        done
);

    import dp_kcodes_pkg::*;

    localparam logic [7:0] HB0 = SDP_ID;
    localparam logic [7:0] HB1 = 8'h01; // Audio_TimeStamp
    localparam logic [7:0] HB2 = 8'h17; // 24-byte payload
    localparam logic [7:0] HB3 = 8'h48; // version 0x12 << 2

    typedef enum logic [1:0] {
        ST_IDLE,
        ST_ROW,
        ST_DONE
    } state_t;

    state_t state_q;

    logic [23:0] maud_q, naud_q;
    logic [3:0]  row;
    logic        done_r;

    logic [31:0] maud_word, naud_word;
    logic [7:0]  maud_p, naud_p;
    logic [7:0]  hdr_p [0:3];

    always_comb begin
        // 传输顺序：Maud[23:16], Maud[15:8], Maud[7:0], 00h
        maud_word = {8'h00, maud_q[7:0], maud_q[15:8], maud_q[23:16]};
        naud_word = {8'h00, naud_q[7:0], naud_q[15:8], naud_q[23:16]};
        maud_p    = dp_audio_pkg::ecc_word(maud_word);
        naud_p    = dp_audio_pkg::ecc_word(naud_word);
        hdr_p[0]  = dp_audio_pkg::ecc_byte(HB0);
        hdr_p[1]  = dp_audio_pkg::ecc_byte(HB1);
        hdr_p[2]  = dp_audio_pkg::ecc_byte(HB2);
        hdr_p[3]  = dp_audio_pkg::ecc_byte(HB3);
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

    assign done = done_r;

    always_comb begin
        int unsigned bidx;
        sym       = 32'h0;
        k         = 4'h0;
        row_valid = 1'b0;
        bidx      = 0;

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
                bidx = int'(row) - 3;
                for (int unsigned l = 0; l < 4; l++) begin
                    sym[l*8 +: 8] = maud_word[bidx*8 +: 8];
                end
            end else if (row == 4'd7) begin
                for (int unsigned l = 0; l < 4; l++) begin
                    sym[l*8 +: 8] = maud_p;
                end
            end else if (row < 4'd12) begin
                bidx = int'(row) - 8;
                for (int unsigned l = 0; l < 4; l++) begin
                    sym[l*8 +: 8] = naud_word[bidx*8 +: 8];
                end
            end else if (row == 4'd12) begin
                for (int unsigned l = 0; l < 4; l++) begin
                    sym[l*8 +: 8] = naud_p;
                end
            end else begin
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
            row     <= 4'd0;
            done_r  <= 1'b0;
            maud_q  <= 24'h0;
            naud_q  <= 24'h0;
        end else begin
            done_r <= 1'b0;

            case (state_q)
                ST_IDLE: begin
                    if (start) begin
                        maud_q  <= maud;
                        naud_q  <= naud;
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
