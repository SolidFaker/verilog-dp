`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_vsc_sdp
//   - 4-lane VSC SDP（3D + PR + Pixel Encoding/Colorimetry，revision 07h）
//   - 32 字节负载：每 lane 8 字节（DB0..7 在 lane0，DB8..15 在 lane1，
//     DB16..23 在 lane2，DB24..31 在 lane3），每 4 字节一个 ECC 组
//   - 行序列：SS、头/头 ECC、组 0（4 行 + ECC）、组 1（4 行 + ECC）、SE
//   - 头/负载按 lane 对 nibble 交织
// -----------------------------------------------------------------------------
module dp_tx_vsc_sdp #(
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
    localparam logic [7:0] HB1 = 8'h07;
    localparam logic [7:0] HB2 = 8'h07;
    localparam logic [7:0] HB3 = 8'h13;

    typedef enum logic [1:0] {
        ST_IDLE,
        ST_ROW,
        ST_DONE
    } state_t;

    state_t state_q;

    logic [255:0] pay_q;
    logic [3:0]   row;
    logic         done_r;

    logic [31:0] w0 [0:3];
    logic [31:0] w1 [0:3];
    logic [7:0]  p0 [0:3];
    logic [7:0]  p1 [0:3];
    logic [7:0]  hdr_p [0:3];

    always_comb begin
        for (int unsigned l = 0; l < 4; l++) begin
            w0[l] = {pay_q[(l*8 + 3)*8 +: 8],
                     pay_q[(l*8 + 2)*8 +: 8],
                     pay_q[(l*8 + 1)*8 +: 8],
                     pay_q[(l*8 + 0)*8 +: 8]};
            w1[l] = {pay_q[(l*8 + 7)*8 +: 8],
                     pay_q[(l*8 + 6)*8 +: 8],
                     pay_q[(l*8 + 5)*8 +: 8],
                     pay_q[(l*8 + 4)*8 +: 8]};
            p0[l] = dp_audio_pkg::ecc_word(w0[l]);
            p1[l] = dp_audio_pkg::ecc_word(w1[l]);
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

    // 数据行交织：even lane 取对端高 nibble + 本端低 nibble
    function automatic logic [7:0] data_byte(
        input logic [3:0] r,
        input logic [1:0] lane,
        input logic       grp
    );
        logic [7:0] a_byte, b_byte;
        logic [31:0] wa, wb;
        if ((lane == 2'd0) || (lane == 2'd1)) begin
            wa = grp ? w1[0] : w0[0];
            wb = grp ? w1[1] : w0[1];
        end else begin
            wa = grp ? w1[2] : w0[2];
            wb = grp ? w1[3] : w0[3];
        end
        a_byte = wa[r*8 +: 8];
        b_byte = wb[r*8 +: 8];
        if ((lane == 2'd0) || (lane == 2'd2)) begin
            return {b_byte[7:4], a_byte[3:0]};
        end else begin
            return {a_byte[7:4], b_byte[3:0]};
        end
    endfunction

    function automatic logic [7:0] par_byte(
        input logic [1:0] lane,
        input logic       grp
    );
        logic [7:0] pa, pb;
        if (lane == 2'd0) begin
            pa = p0[0]; pb = p0[1];
        end else if (lane == 2'd1) begin
            pa = p0[0]; pb = p0[1];
        end else if (lane == 2'd2) begin
            pa = p0[2]; pb = p0[3];
        end else begin
            pa = p0[2]; pb = p0[3];
        end
        if (grp) begin
            if (lane == 2'd0) begin pa = p1[0]; pb = p1[1]; end
            else if (lane == 2'd1) begin pa = p1[0]; pb = p1[1]; end
            else if (lane == 2'd2) begin pa = p1[2]; pb = p1[3]; end
            else begin pa = p1[2]; pb = p1[3]; end
        end
        if ((lane == 2'd0) || (lane == 2'd2)) begin
            return {pb[7:4], pa[3:0]};
        end else begin
            return {pa[7:4], pb[3:0]};
        end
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
                    sym[l*8 +: 8] = par_byte(l[1:0], 1'b0);
                end
            end else if (row == 4'd12) begin
                for (int unsigned l = 0; l < 4; l++) begin
                    sym[l*8 +: 8] = par_byte(l[1:0], 1'b1);
                end
            end else if (row == 4'd13) begin
                for (int unsigned l = 0; l < 4; l++) begin
                    sym[l*8 +: 8] = DP_CTRL_SE;
                end
                k = 4'hF;
            end else if (row < 4'd7) begin
                for (int unsigned l = 0; l < 4; l++) begin
                    sym[l*8 +: 8] = data_byte(row - 4'd3, l[1:0], 1'b0);
                end
            end else begin
                for (int unsigned l = 0; l < 4; l++) begin
                    sym[l*8 +: 8] = data_byte(row - 4'd8, l[1:0], 1'b1);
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
