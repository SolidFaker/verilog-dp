`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_rx_blank
//   - 解析 VBlank 行序列：VB-ID、Mvid[7:0]、Maud[7:0]、MSA（SS/SS…SE）、BE
//   - 按 DP 2.0 Figure 2-18 的 1/2/4 lane MSA 映射恢复字段
//   - start 后依次捕获前 3 行，然后等待 MSA；见到 BE 时 done
//   - 简化：假定输入行在 MSA 前没有缺失；MSA 前的 BS 序列由行解析模块处理
// -----------------------------------------------------------------------------
module dp_rx_blank #(
    parameter int unsigned LANES = 4
) (
    input  logic        clk,
    input  logic        rst,
    input  logic        start,

    input  logic [LANES*8-1:0] sym,
    input  logic [LANES-1:0]   k,
    input  logic               row_valid,

    output logic [7:0]  vbid,
    output logic [7:0]  mvid_lo,
    output logic [7:0]  maud,

    output logic [23:0] msa_mvid,
    output logic [23:0] msa_nvid,
    output logic [15:0] h_total,
    output logic [15:0] v_total,
    output logic [15:0] h_start,
    output logic [15:0] v_start,
    output logic [14:0] h_sync_width,
    output logic [14:0] v_sync_width,
    output logic [15:0] h_width,
    output logic [15:0] v_height,
    output logic        hsp,
    output logic        vsp,
    output logic [7:0]  misc0,
    output logic [7:0]  misc1,

    output logic        msa_valid,
    output logic        done
);

    import dp_kcodes_pkg::*;

    typedef enum logic [3:0] {
        ST_IDLE,
        ST_VBID,
        ST_VBID_R,
        ST_MVID,
        ST_MVID_R,
        ST_MAUD,
        ST_MAUD_R,
        ST_SS0,
        ST_SS1,
        ST_MSA,
        ST_BE,
        ST_DONE
    } state_t;

    state_t state_q;

    // DP 2.0 §2.2.1: each field is transported four times in total.
    localparam int unsigned REP_ROWS = (LANES >= 4) ? 1 : (4 / LANES);

    logic [7:0] vbid_r, mvid_lo_r, maud_r;
    logic [11:0] timeout_cnt;
    logic [1:0]  rep_cnt;
    logic [7:0] msa_rows [0:3][0:40];
    logic       k_all;
    logic [5:0] row_idx;
    logic       msa_valid_r;
    logic       done_r;

    logic [23:0] ext_mvid, ext_nvid;
    logic [15:0] ext_h_total, ext_v_total, ext_h_start, ext_v_start;
    logic [14:0] ext_hsw, ext_vsw;
    logic [15:0] ext_h_width, ext_v_height;
    logic        ext_hsp, ext_vsp;
    logic [7:0]  ext_misc0, ext_misc1;

    // Active (committed) MSA fields: only a complete, plausible MSA updates
    // them, so a corrupted MSA cannot disturb the running timing.
    logic [23:0] act_mvid, act_nvid;
    logic [15:0] act_h_total, act_v_total, act_h_start, act_v_start;
    logic [14:0] act_hsw, act_vsw;
    logic [15:0] act_h_width, act_v_height;
    logic        act_hsp, act_vsp;
    logic [7:0]  act_misc0, act_misc1;

    assign vbid      = vbid_r;
    assign mvid_lo   = mvid_lo_r;
    assign maud      = maud_r;
    assign msa_valid = msa_valid_r;
    assign done      = done_r;
    assign k_all     = &k;

    assign msa_mvid     = act_mvid;
    assign msa_nvid     = act_nvid;
    assign h_total      = act_h_total;
    assign v_total      = act_v_total;
    assign h_start      = act_h_start;
    assign v_start      = act_v_start;
    assign h_sync_width = act_hsw;
    assign v_sync_width = act_vsw;
    assign h_width      = act_h_width;
    assign v_height     = act_v_height;
    assign hsp          = act_hsp;
    assign vsp          = act_vsp;
    assign misc0        = act_misc0;
    assign misc1        = act_misc1;

    // 从存储的 MSA 行提取字段
    always_comb begin
        ext_mvid   = {msa_rows[0][2], msa_rows[0][3], msa_rows[0][4]};
        ext_nvid   = 24'h0;
        ext_h_total = 16'h0;
        ext_v_total = 16'h0;
        ext_h_start = 16'h0;
        ext_v_start = 16'h0;
        ext_hsw     = 15'h0;
        ext_vsw     = 15'h0;
        ext_h_width = 16'h0;
        ext_v_height= 16'h0;
        ext_hsp     = 1'b0;
        ext_vsp     = 1'b0;
        ext_misc0   = 8'h0;
        ext_misc1   = 8'h0;

        if (LANES == 4) begin
            ext_h_total = {msa_rows[0][5], msa_rows[0][6]};
            ext_v_total = {msa_rows[0][7], msa_rows[0][8]};
            ext_hsp     = msa_rows[0][9][7];
            ext_hsw     = {msa_rows[0][9][6:0], msa_rows[0][10]};
            ext_h_start = {msa_rows[1][5], msa_rows[1][6]};
            ext_v_start = {msa_rows[1][7], msa_rows[1][8]};
            ext_vsp     = msa_rows[1][9][7];
            ext_vsw     = {msa_rows[1][9][6:0], msa_rows[1][10]};
            ext_h_width = {msa_rows[2][5], msa_rows[2][6]};
            ext_v_height= {msa_rows[2][7], msa_rows[2][8]};
            ext_nvid    = {msa_rows[3][5], msa_rows[3][6], msa_rows[3][7]};
            ext_misc0   = msa_rows[3][8];
            ext_misc1   = msa_rows[3][9];
        end else if (LANES == 2) begin
            ext_h_total = {msa_rows[0][5], msa_rows[0][6]};
            ext_v_total = {msa_rows[0][7], msa_rows[0][8]};
            ext_hsp     = msa_rows[0][9][7];
            ext_hsw     = {msa_rows[0][9][6:0], msa_rows[0][10]};
            ext_h_width = {msa_rows[0][14], msa_rows[0][15]};
            ext_v_height= {msa_rows[0][16], msa_rows[0][17]};
            ext_h_start = {msa_rows[1][5], msa_rows[1][6]};
            ext_v_start = {msa_rows[1][7], msa_rows[1][8]};
            ext_vsp     = msa_rows[1][9][7];
            ext_vsw     = {msa_rows[1][9][6:0], msa_rows[1][10]};
            ext_nvid    = {msa_rows[1][14], msa_rows[1][15], msa_rows[1][16]};
            ext_misc0   = msa_rows[1][17];
            ext_misc1   = msa_rows[1][18];
        end else begin
            ext_h_total = {msa_rows[0][5], msa_rows[0][6]};
            ext_v_total = {msa_rows[0][7], msa_rows[0][8]};
            ext_hsp     = msa_rows[0][9][7];
            ext_hsw     = {msa_rows[0][9][6:0], msa_rows[0][10]};
            ext_h_start = {msa_rows[0][14], msa_rows[0][15]};
            ext_v_start = {msa_rows[0][16], msa_rows[0][17]};
            ext_vsp     = msa_rows[0][18][7];
            ext_vsw     = {msa_rows[0][18][6:0], msa_rows[0][19]};
            ext_h_width = {msa_rows[0][23], msa_rows[0][24]};
            ext_v_height= {msa_rows[0][25], msa_rows[0][26]};
            ext_nvid    = {msa_rows[0][32], msa_rows[0][33], msa_rows[0][34]};
            ext_misc0   = msa_rows[0][35];
            ext_misc1   = msa_rows[0][36];
        end
    end

    // Basic MSA plausibility: active area must fit in the totals and the
    // stream-clock ratio must be non-zero.  Invalid MSAs are ignored so the
    // core keeps the previous timing instead of adopting corrupt values.
    logic msa_ok;
    assign msa_ok = (ext_h_total != 16'd0) && (ext_v_total != 16'd0) &&
                    (({1'b0, ext_h_start} + {1'b0, ext_h_width}) <=
                     {1'b0, ext_h_total}) &&
                    (({1'b0, ext_v_start} + {1'b0, ext_v_height}) <=
                     {1'b0, ext_v_total}) &&
                    (ext_nvid != 24'd0) && (ext_mvid != 24'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            state_q     <= ST_IDLE;
            vbid_r      <= 8'h00;
            mvid_lo_r   <= 8'h00;
            maud_r      <= 8'h00;
            row_idx     <= 6'd0;
            msa_valid_r <= 1'b0;
            done_r      <= 1'b0;
            timeout_cnt <= 12'd0;
            rep_cnt     <= 2'd0;
            act_mvid    <= 24'd0;
            act_nvid    <= 24'd0;
            act_h_total <= 16'd0;
            act_v_total <= 16'd0;
            act_h_start <= 16'd0;
            act_v_start <= 16'd0;
            act_hsw     <= 15'd0;
            act_vsw     <= 15'd0;
            act_h_width <= 16'd0;
            act_v_height<= 16'd0;
            act_hsp     <= 1'b0;
            act_vsp     <= 1'b0;
            act_misc0   <= 8'd0;
            act_misc1   <= 8'd0;
        end else begin
            msa_valid_r <= 1'b0;
            done_r      <= 1'b0;

            case (state_q)
                ST_IDLE: begin
                    if (start) begin
                        timeout_cnt <= 12'd0;
                        rep_cnt     <= 2'd0;
                        if (row_valid && !k_all && sym[0] && !sym[3]) begin
                            // VB-ID arrives in the same cycle as start (no gap
                            // after the last BS sequence).
                            vbid_r  <= sym[7:0];
                            state_q <= (REP_ROWS == 1) ? ST_MVID : ST_VBID_R;
                        end else begin
                            state_q <= ST_VBID;
                        end
                    end
                end

                ST_VBID: begin
                    // Accept only a vertical-blanking VB-ID: bit0=1, and not
                    // a NoVideoStream idle VB-ID (bit3=1).  Active-line HBlank
                    // VB-IDs (bit0=0) are ignored so the parser can resync on
                    // the real frame VB-ID.
                    if (row_valid && !k_all) begin
                        if (sym[0] && !sym[3]) begin
                            vbid_r  <= sym[7:0];
                            rep_cnt <= 2'd0;
                            if (REP_ROWS == 1) state_q <= ST_MVID;
                            else               state_q <= ST_VBID_R;
                        end
                    end
                end

                // Skip the remaining REP_ROWS-1 copies.
                ST_VBID_R: begin
                    if (row_valid) begin
                        if (rep_cnt == (REP_ROWS - 2)) begin
                            rep_cnt <= 2'd0;
                            state_q <= ST_MVID;
                        end else begin
                            rep_cnt <= rep_cnt + 2'd1;
                        end
                    end
                end

                ST_MVID: begin
                    if (row_valid) begin
                        mvid_lo_r <= sym[7:0];
                        rep_cnt   <= 2'd0;
                        if (REP_ROWS == 1) state_q <= ST_MAUD;
                        else               state_q <= ST_MVID_R;
                    end
                end

                ST_MVID_R: begin
                    if (row_valid) begin
                        if (rep_cnt == (REP_ROWS - 2)) begin
                            rep_cnt <= 2'd0;
                            state_q <= ST_MAUD;
                        end else begin
                            rep_cnt <= rep_cnt + 2'd1;
                        end
                    end
                end

                ST_MAUD: begin
                    if (row_valid) begin
                        maud_r  <= sym[7:0];
                        rep_cnt <= 2'd0;
                        if (REP_ROWS == 1) state_q <= ST_SS0;
                        else               state_q <= ST_MAUD_R;
                    end
                end

                ST_MAUD_R: begin
                    if (row_valid) begin
                        if (rep_cnt == (REP_ROWS - 2)) begin
                            rep_cnt <= 2'd0;
                            state_q <= ST_SS0;
                        end else begin
                            rep_cnt <= rep_cnt + 2'd1;
                        end
                    end
                end

                ST_SS0: begin
                    if (row_valid) begin
                        if (k_all && (sym[7:0] == DP_CTRL_SS)) begin
                            for (int unsigned l = 0; l < LANES; l++) begin
                                msa_rows[l][0] <= sym[l*8 +: 8];
                            end
                            state_q <= ST_SS1;
                        end
                    end
                end

                ST_SS1: begin
                    if (row_valid) begin
                        if (k_all && (sym[7:0] == DP_CTRL_SS)) begin
                            for (int unsigned l = 0; l < LANES; l++) begin
                                msa_rows[l][1] <= sym[l*8 +: 8];
                            end
                            row_idx <= 6'd2;
                            state_q <= ST_MSA;
                        end else if (!k_all) begin
                            // Lone-SS fallback: the second SS was corrupted;
                            // treat this data row as MSA row 2 and continue.
                            for (int unsigned l = 0; l < LANES; l++) begin
                                msa_rows[l][2] <= sym[l*8 +: 8];
                            end
                            row_idx <= 6'd3;
                            state_q <= ST_MSA;
                        end else if (sym[7:0] == DP_CTRL_BE) begin
                            // Malformed MSA: abort this blank without updating
                            // the timing; the previous MSA stays in effect.
                            done_r  <= 1'b1;
                            state_q <= ST_DONE;
                        end
                    end
                end

                ST_MSA: begin
                    if (row_valid) begin
                        for (int unsigned l = 0; l < LANES; l++) begin
                            msa_rows[l][row_idx] <= sym[l*8 +: 8];
                        end

                        if (k_all && (sym[7:0] == DP_CTRL_SE)) begin
                            if (msa_ok) begin
                                msa_valid_r <= 1'b1;
                                act_mvid    <= ext_mvid;
                                act_nvid    <= ext_nvid;
                                act_h_total <= ext_h_total;
                                act_v_total <= ext_v_total;
                                act_h_start <= ext_h_start;
                                act_v_start <= ext_v_start;
                                act_hsw     <= ext_hsw;
                                act_vsw     <= ext_vsw;
                                act_h_width <= ext_h_width;
                                act_v_height<= ext_v_height;
                                act_hsp     <= ext_hsp;
                                act_vsp     <= ext_vsp;
                                act_misc0   <= ext_misc0;
                                act_misc1   <= ext_misc1;
                            end
                            state_q     <= ST_BE;
                        end else if (row_idx < 6'd40) begin
                            row_idx <= row_idx + 6'd1;
                        end
                    end
                end

                ST_BE: begin
                    if (row_valid && k_all && (sym[7:0] == DP_CTRL_BE)) begin
                        done_r  <= 1'b1;
                        state_q <= ST_DONE;
                    end
                end

                ST_DONE: begin
                    state_q <= ST_IDLE;
                end

                default: state_q <= ST_IDLE;
            endcase

            // Watchdog: a corrupted blank sequence must not stall the video
            // path forever.  Abort after ~4k input rows (the VBlank sequence
            // is well under 100 rows).
            if ((state_q != ST_IDLE) && (state_q != ST_DONE)) begin
                if (timeout_cnt == 12'hFFF) begin
                    done_r  <= 1'b1;
                    state_q <= ST_DONE;
                end else if (row_valid) begin
                    timeout_cnt <= timeout_cnt + 12'd1;
                end
            end
        end
    end

endmodule
