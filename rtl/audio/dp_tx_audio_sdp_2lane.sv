`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_audio_sdp_2lane
//   - 2-lane、2ch LPCM Audio_Stream SDP
//   - 行序列：SS、HB0/HB1、PB0/PB1、HB2/HB3、PB2/PB3、
//     S0 的 4 个数据行、PB4/PB5（共 10 行）
//   - 头部与负载按 lane0/1 对做 nibble 交织
// -----------------------------------------------------------------------------
module dp_tx_audio_sdp_2lane #(
    parameter logic [7:0] SDP_ID = 8'h00
) (
    input  logic        clk,
    input  logic        rst,
    input  logic        start,

    input  logic [23:0] s0_l,
    input  logic [23:0] s0_r,

    output logic [15:0] sym,
    output logic [1:0]  k,
    output logic        row_valid,
    output logic        done
);

    import dp_kcodes_pkg::*;

    localparam logic [7:0] HB0 = SDP_ID;
    localparam logic [7:0] HB1 = 8'h02;
    localparam logic [7:0] HB2 = 8'h00;
    localparam logic [7:0] HB3 = 8'h01;

    typedef enum logic [1:0] {
        ST_IDLE,
        ST_ROW,
        ST_DONE
    } state_t;

    state_t state_q;

    logic [23:0] s0_l_q, s0_r_q;
    logic [3:0]  row;
    logic        done_r;

    logic [31:0] w0, w1;
    logic [7:0]  wp0, wp1;
    logic [7:0]  hp0, hp1, hp2, hp3;

    always_comb begin
        w0  = dp_audio_pkg::iec60958_word(
            .sample(s0_l_q), .preamble(2'b01), .validity(1'b0),
            .user(1'b0), .channel_status(1'b0), .sample_present(1'b1));
        w1  = dp_audio_pkg::iec60958_word(
            .sample(s0_r_q), .preamble(2'b10), .validity(1'b0),
            .user(1'b0), .channel_status(1'b0), .sample_present(1'b1));
        wp0 = dp_audio_pkg::ecc_word(w0);
        wp1 = dp_audio_pkg::ecc_word(w1);
        hp0 = dp_audio_pkg::ecc_byte(HB0);
        hp1 = dp_audio_pkg::ecc_byte(HB1);
        hp2 = dp_audio_pkg::ecc_byte(HB2);
        hp3 = dp_audio_pkg::ecc_byte(HB3);
    end

    // A/B 交织：lane0 = {B_high, A_low}，lane1 = {A_high, B_low}
    function automatic logic [7:0] ilv0(input logic [3:0] a_lo, input logic [3:0] b_hi);
        return {b_hi, a_lo};
    endfunction
    function automatic logic [7:0] ilv1(input logic [3:0] a_hi, input logic [3:0] b_lo);
        return {a_hi, b_lo};
    endfunction

    assign done = done_r;

    always_comb begin
        sym       = 16'h0;
        k         = 2'h0;
        row_valid = 1'b0;

        if (state_q == ST_ROW) begin
            row_valid = 1'b1;
            if (row == 4'd0) begin
                sym = {DP_CTRL_SS, DP_CTRL_SS};
                k   = 2'h3;
            end else if (row == 4'd1) begin
                sym[7:0]   = ilv0(HB0[3:0], HB1[7:4]);
                sym[15:8]  = ilv1(HB0[7:4], HB1[3:0]);
            end else if (row == 4'd2) begin
                sym[7:0]   = ilv0(hp0[3:0], hp1[7:4]);
                sym[15:8]  = ilv1(hp0[7:4], hp1[3:0]);
            end else if (row == 4'd3) begin
                sym[7:0]   = ilv0(HB2[3:0], HB3[7:4]);
                sym[15:8]  = ilv1(HB2[7:4], HB3[3:0]);
            end else if (row == 4'd4) begin
                sym[7:0]   = ilv0(hp2[3:0], hp3[7:4]);
                sym[15:8]  = ilv1(hp2[7:4], hp3[3:0]);
            end else if (row == 4'd9) begin
                sym[7:0]   = ilv0(wp0[3:0], wp1[7:4]);
                sym[15:8]  = ilv1(wp0[7:4], wp1[3:0]);
            end else if (row == 4'd10) begin
                // DP 2.0 Figure 2-23: ending SE on all lanes.
                sym = {DP_CTRL_SE, DP_CTRL_SE};
                k   = 2'h3;
            end else begin
                case (row)
                    4'd5: begin
                        sym[7:0]  = ilv0(w0[3:0],   w1[7:4]);
                        sym[15:8] = ilv1(w0[7:4],   w1[3:0]);
                    end
                    4'd6: begin
                        sym[7:0]  = ilv0(w0[11:8],  w1[15:12]);
                        sym[15:8] = ilv1(w0[15:12], w1[11:8]);
                    end
                    4'd7: begin
                        sym[7:0]  = ilv0(w0[19:16], w1[23:20]);
                        sym[15:8] = ilv1(w0[23:20], w1[19:16]);
                    end
                    default: begin
                        sym[7:0]  = ilv0(w0[27:24], w1[31:28]);
                        sym[15:8] = ilv1(w0[31:28], w1[27:24]);
                    end
                endcase
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state_q <= ST_IDLE;
            row     <= 4'd0;
            done_r  <= 1'b0;
            s0_l_q  <= 24'h0;
            s0_r_q  <= 24'h0;
        end else begin
            done_r <= 1'b0;

            case (state_q)
                ST_IDLE: begin
                    if (start) begin
                        s0_l_q  <= s0_l;
                        s0_r_q  <= s0_r;
                        row     <= 4'd0;
                        state_q <= ST_ROW;
                    end
                end

                ST_ROW: begin
                    if (row == 4'd10) begin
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
