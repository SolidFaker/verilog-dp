`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_audio_sdp_1lane
//   - 1-lane、2ch LPCM Audio_Stream SDP
//   - 头部按 Figure 2-40 的 1-lane nibble 交织：
//       两对 (HB0,PB0)/(HB1,PB1) 与 (HB2,PB2)/(HB3,PB3) 各产生 4 字节
//   - 负载按 Figure 2-38 的 1-lane nibble 交织：
//       Ch1 的 4 字节+PB 与 Ch2 的 4 字节+PB 产生 10 字节
//   - 行序列：SS + 8 个头部交织字节 + 10 个负载交织字节 = 19 行
// -----------------------------------------------------------------------------
module dp_tx_audio_sdp_1lane #(
    parameter logic [7:0] SDP_ID = 8'h00
) (
    input  logic        clk,
    input  logic        rst,
    input  logic        start,

    input  logic [23:0] s0_l,
    input  logic [23:0] s0_r,

    output logic [7:0]  sym,
    output logic        k,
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
    logic [4:0]  row;
    logic        done_r;

    logic [31:0] w0, w1;
    logic [7:0]  wp0, wp1;
    logic [7:0]  hp0, hp1, hp2, hp3;
    logic [7:0]  hdr0 [0:3];
    logic [7:0]  hdr1 [0:3];
    logic [7:0]  pay  [0:9];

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

    // 1 字节码字对交织
    function automatic logic [31:0] ilv_byte(
        input logic [7:0] d0,
        input logic [7:0] p0,
        input logic [7:0] d1,
        input logic [7:0] p1
    );
        logic [31:0] o;
        o[7:0]   = {d0[3:0], d1[3:0]};
        o[15:8]  = {p0[3:0], p1[3:0]};
        o[23:16] = {d1[7:4], d0[7:4]};
        o[31:24] = {p1[7:4], p0[7:4]};
        return o;
    endfunction

    // 4 字节码字对交织
    function automatic logic [79:0] ilv_word(
        input logic [31:0] d0,
        input logic [7:0]  p0,
        input logic [31:0] d1,
        input logic [7:0]  p1
    );
        logic [79:0] o;
        o[7:0]   = {d0[3:0],   d1[3:0]};
        o[15:8]  = {d0[11:8],  d1[11:8]};
        o[23:16] = {d0[19:16], d1[19:16]};
        o[31:24] = {d0[27:24], d1[27:24]};
        o[39:32] = {p0[3:0],   p1[3:0]};
        o[47:40] = {d1[7:4],   d0[7:4]};
        o[55:48] = {d1[15:12], d0[15:12]};
        o[63:56] = {d1[23:20], d0[23:20]};
        o[71:64] = {d1[31:28], d0[31:28]};
        o[79:72] = {p1[7:4],   p0[7:4]};
        return o;
    endfunction

    logic [31:0] h0, h1;
    logic [79:0] pv;

    always_comb begin
        h0 = ilv_byte(HB0, hp0, HB1, hp1);
        h1 = ilv_byte(HB2, hp2, HB3, hp3);
        pv = ilv_word(w0, wp0, w1, wp1);
        for (int unsigned i = 0; i < 4; i++) begin
            hdr0[i] = h0[i*8 +: 8];
            hdr1[i] = h1[i*8 +: 8];
        end
        for (int unsigned i = 0; i < 10; i++) begin
            pay[i] = pv[i*8 +: 8];
        end
    end

    assign done = done_r;

    always_comb begin
        sym       = 8'h0;
        k         = 1'b0;
        row_valid = 1'b0;

        if (state_q == ST_ROW) begin
            row_valid = 1'b1;
            if (row == 5'd0) begin
                sym = DP_CTRL_SS;
                k   = 1'b1;
            end else if (row < 5'd5) begin
                sym = hdr0[row[1:0] - 2'd1];
            end else if (row < 5'd9) begin
                sym = hdr1[row[1:0] - 2'd1];
            end else if (row < 5'd19) begin
                sym = pay[4'(row - 5'd9)];
            end else begin
                // DP 2.0 Figure 2-23: ending SE.
                sym = DP_CTRL_SE;
                k   = 1'b1;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state_q <= ST_IDLE;
            row     <= 5'd0;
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
                        row     <= 5'd0;
                        state_q <= ST_ROW;
                    end
                end

                ST_ROW: begin
                    if (row == 5'd19) begin
                        state_q <= ST_DONE;
                    end else begin
                        row <= row + 5'd1;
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
