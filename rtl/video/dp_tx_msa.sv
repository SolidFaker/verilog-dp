`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_msa
//   - DP 8b/10b SST MSA 序列产生（每帧一次，VBlank 内发送）
//   - 按 DP 2.0 Figure 2-18 的 1/2/4 lane 映射，每 lane 同时输出一个符号
//   - 序列以两个 SS 开始、以 SE 结束；中间字段按 lane 分配
//   - 每 lane 序列长度：4 lane=12，2 lane=21，1 lane=39
// -----------------------------------------------------------------------------
module dp_tx_msa #(
    parameter int unsigned LANES = 4
) (
    input  logic        clk,
    input  logic        rst,
    input  logic        start,

    input  logic [23:0] mvid,
    input  logic [23:0] nvid,
    input  logic [15:0] h_total,
    input  logic [15:0] v_total,
    input  logic [15:0] h_start,
    input  logic [15:0] v_start,
    input  logic [14:0] h_sync_width,
    input  logic [14:0] v_sync_width,
    input  logic [15:0] h_width,
    input  logic [15:0] v_height,
    input  logic        hsp,
    input  logic        vsp,
    input  logic [7:0]  misc0,
    input  logic [7:0]  misc1,

    output logic [LANES*8-1:0] sym,
    output logic [LANES-1:0]   k,
    output logic               valid,
    output logic               done
);

    import dp_kcodes_pkg::*;

    localparam int unsigned MSA_LEN_4 = 12;
    localparam int unsigned MSA_LEN_2 = 21;
    localparam int unsigned MSA_LEN_1 = 39;

    logic [5:0] idx;
    logic       active;
    logic       done_r;

    logic [5:0] seq_len;

    assign done  = done_r;
    assign valid = active;

    always_comb begin
        case (LANES)
            1:       seq_len = MSA_LEN_1[5:0];
            2:       seq_len = MSA_LEN_2[5:0];
            default: seq_len = MSA_LEN_4[5:0];
        endcase
    end

    // 4-lane 映射
    function automatic logic [7:0] msa4_data(
        input logic [1:0]  lane,
        input logic [5:0]  i
    );
        case (lane)
            2'd0: begin
                case (i)
                    6'd2: return mvid[23:16];
                    6'd3: return mvid[15:8];
                    6'd4: return mvid[7:0];
                    6'd5: return h_total[15:8];
                    6'd6: return h_total[7:0];
                    6'd7: return v_total[15:8];
                    6'd8: return v_total[7:0];
                    6'd9: return {hsp, h_sync_width[14:8]};
                    6'd10: return h_sync_width[7:0];
                    default: return 8'h00;
                endcase
            end
            2'd1: begin
                case (i)
                    6'd2: return mvid[23:16];
                    6'd3: return mvid[15:8];
                    6'd4: return mvid[7:0];
                    6'd5: return h_start[15:8];
                    6'd6: return h_start[7:0];
                    6'd7: return v_start[15:8];
                    6'd8: return v_start[7:0];
                    6'd9: return {vsp, v_sync_width[14:8]};
                    6'd10: return v_sync_width[7:0];
                    default: return 8'h00;
                endcase
            end
            2'd2: begin
                case (i)
                    6'd2: return mvid[23:16];
                    6'd3: return mvid[15:8];
                    6'd4: return mvid[7:0];
                    6'd5: return h_width[15:8];
                    6'd6: return h_width[7:0];
                    6'd7: return v_height[15:8];
                    6'd8: return v_height[7:0];
                    default: return 8'h00;
                endcase
            end
            default: begin
                case (i)
                    6'd2: return mvid[23:16];
                    6'd3: return mvid[15:8];
                    6'd4: return mvid[7:0];
                    6'd5: return nvid[23:16];
                    6'd6: return nvid[15:8];
                    6'd7: return nvid[7:0];
                    6'd8: return misc0;
                    6'd9: return misc1;
                    default: return 8'h00;
                endcase
            end
        endcase
    endfunction

    // 2-lane 映射
    function automatic logic [7:0] msa2_data(
        input logic       lane,
        input logic [5:0] i
    );
        if (lane == 1'b0) begin
            case (i)
                6'd2:  return mvid[23:16];
                6'd3:  return mvid[15:8];
                6'd4:  return mvid[7:0];
                6'd5:  return h_total[15:8];
                6'd6:  return h_total[7:0];
                6'd7:  return v_total[15:8];
                6'd8:  return v_total[7:0];
                6'd9:  return {hsp, h_sync_width[14:8]};
                6'd10: return h_sync_width[7:0];
                6'd11: return mvid[23:16];
                6'd12: return mvid[15:8];
                6'd13: return mvid[7:0];
                6'd14: return h_width[15:8];
                6'd15: return h_width[7:0];
                6'd16: return v_height[15:8];
                6'd17: return v_height[7:0];
                6'd18: return 8'h00;
                6'd19: return 8'h00;
                default: return 8'h00;
            endcase
        end else begin
            case (i)
                6'd2:  return mvid[23:16];
                6'd3:  return mvid[15:8];
                6'd4:  return mvid[7:0];
                6'd5:  return h_start[15:8];
                6'd6:  return h_start[7:0];
                6'd7:  return v_start[15:8];
                6'd8:  return v_start[7:0];
                6'd9:  return {vsp, v_sync_width[14:8]};
                6'd10: return v_sync_width[7:0];
                6'd11: return mvid[23:16];
                6'd12: return mvid[15:8];
                6'd13: return mvid[7:0];
                6'd14: return nvid[23:16];
                6'd15: return nvid[15:8];
                6'd16: return nvid[7:0];
                6'd17: return misc0;
                6'd18: return misc1;
                6'd19: return 8'h00;
                default: return 8'h00;
            endcase
        end
    endfunction

    // 1-lane 映射
    function automatic logic [7:0] msa1_data(input logic [5:0] i);
        case (i)
            6'd2:  return mvid[23:16];
            6'd3:  return mvid[15:8];
            6'd4:  return mvid[7:0];
            6'd5:  return h_total[15:8];
            6'd6:  return h_total[7:0];
            6'd7:  return v_total[15:8];
            6'd8:  return v_total[7:0];
            6'd9:  return {hsp, h_sync_width[14:8]};
            6'd10: return h_sync_width[7:0];
            6'd11: return mvid[23:16];
            6'd12: return mvid[15:8];
            6'd13: return mvid[7:0];
            6'd14: return h_start[15:8];
            6'd15: return h_start[7:0];
            6'd16: return v_start[15:8];
            6'd17: return v_start[7:0];
            6'd18: return {vsp, v_sync_width[14:8]};
            6'd19: return v_sync_width[7:0];
            6'd20: return mvid[23:16];
            6'd21: return mvid[15:8];
            6'd22: return mvid[7:0];
            6'd23: return h_width[15:8];
            6'd24: return h_width[7:0];
            6'd25: return v_height[15:8];
            6'd26: return v_height[7:0];
            6'd27: return 8'h00;
            6'd28: return 8'h00;
            6'd29: return mvid[23:16];
            6'd30: return mvid[15:8];
            6'd31: return mvid[7:0];
            6'd32: return nvid[23:16];
            6'd33: return nvid[15:8];
            6'd34: return nvid[7:0];
            6'd35: return misc0;
            6'd36: return misc1;
            6'd37: return 8'h00;
            default: return 8'h00;
        endcase
    endfunction

    function automatic logic [7:0] msa_data(
        input logic [1:0] lane,
        input logic [5:0] i
    );
        case (LANES)
            1:       return msa1_data(i);
            2:       return msa2_data(lane[0], i);
            default: return msa4_data(lane, i);
        endcase
    endfunction

    // SS/SE 控制符号
    always_comb begin
        sym = '0;
        k   = '0;
        for (int unsigned l = 0; l < LANES; l++) begin
            if ((idx == 6'd0) || (idx == 6'd1)) begin
                sym[l*8 +: 8] = DP_CTRL_SS;
                k[l]          = 1'b1;
            end else if (idx == (seq_len - 6'd1)) begin
                sym[l*8 +: 8] = DP_CTRL_SE;
                k[l]          = 1'b1;
            end else begin
                sym[l*8 +: 8] = msa_data(l[1:0], idx);
                k[l]          = 1'b0;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            idx    <= 6'd0;
            active <= 1'b0;
            done_r <= 1'b0;
        end else begin
            done_r <= 1'b0;

            if (start) begin
                idx    <= 6'd0;
                active <= 1'b1;
            end else if (active) begin
                if (idx == (seq_len - 6'd1)) begin
                    active <= 1'b0;
                    done_r <= 1'b1;
                end else begin
                    idx <= idx + 6'd1;
                end
            end
        end
    end

endmodule
