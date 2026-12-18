`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_blank
//   - VBlank 边带序列：VB-ID、Mvid[7:0]、Maud[7:0]、MSA、若干 dummy 行、BE
//   - 前置的 BS/BF/BF/BS 由行末 TU packer 产生；本模块从 VB-ID 开始
//   - MSA 由 dp_tx_msa 产生（每 lane 一个符号/拍，SS/SS…SE）
//   - dummy 行数可配置（0 表示 MSA 后立即 BE）
// -----------------------------------------------------------------------------
module dp_tx_blank #(
    parameter int unsigned LANES = 4
) (
    input  logic        clk,
    input  logic        rst,
    input  logic        start,

    input  logic [7:0]  vbid,
    input  logic [7:0]  mvid_lo,
    input  logic [7:0]  maud,
    input  logic [15:0] dummy_rows,

    input  logic [23:0] msa_mvid,
    input  logic [23:0] msa_nvid,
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
    output logic               row_valid,
    output logic               done
);

    import dp_kcodes_pkg::*;

    typedef enum logic [3:0] {
        ST_IDLE,
        ST_VBID,
        ST_MVID,
        ST_MAUD,
        ST_MSA_START,
        ST_MSA,
        ST_DUMMY,
        ST_BE,
        ST_DONE
    } state_t;

    // Four transports total: 1 row with 4 lanes, 4 rows with 1 lane.
    localparam int unsigned REP_ROWS = (LANES >= 4) ? 1 : (4 / LANES);

    state_t state_q;

    logic        msa_start;
    logic [LANES*8-1:0] msa_sym;
    logic [LANES-1:0]   msa_k;
    logic               msa_valid;
    logic               msa_done;

    logic [15:0] dummy_cnt;
    logic [7:0]  vbid_byte;

    // Assemble the VB-ID per DP 2.0 Table 2-6 (bit0 is forced to 1 here:
    // this module only runs during vertical blanking).
    dp_tx_vbid u_vbid (
        .vblank    (1'b1),
        .field_id  (vbid[1]),
        .interlace (vbid[2]),
        .no_video  (vbid[3]),
        .audio_mute(vbid[4]),
        .hdcp_sync (vbid[5]),
        .compressed(vbid[6]),
        .vbid      (vbid_byte)
    );
    logic [1:0]  rep_cnt;   // VB-ID/Mvid/Maud rows per field (4/LANES)
    logic [1:0]  bs_idx;
    logic [1:0]  be_cnt;
    logic        done_r;

    // Completion is asserted in the last BE row so the video core switches
    // away from the blanking stream on the very next cycle (no gap).
    assign done = (state_q == ST_BE) && (be_cnt == 2'd3);

    // Start the MSA one row before ST_MSA (in the last Maud row) so the
    // first MSA row immediately follows Maud without a bubble.
    always_comb begin
        msa_start = (state_q == ST_MAUD) && (rep_cnt == (REP_ROWS - 1));
    end

    dp_tx_msa #(
        .LANES (LANES)
    ) u_msa (
        .clk        (clk),
        .rst        (rst),
        .start      (msa_start),
        .mvid       (msa_mvid),
        .nvid       (msa_nvid),
        .h_total    (h_total),
        .v_total    (v_total),
        .h_start    (h_start),
        .v_start    (v_start),
        .h_sync_width(h_sync_width),
        .v_sync_width(v_sync_width),
        .h_width    (h_width),
        .v_height   (v_height),
        .hsp        (hsp),
        .vsp        (vsp),
        .misc0      (misc0),
        .misc1      (misc1),
        .sym        (msa_sym),
        .k          (msa_k),
        .valid      (msa_valid),
        .done       (msa_done)
    );

    always_comb begin
        sym       = '0;
        k         = '0;
        row_valid = 1'b0;

        case (state_q)
            ST_VBID: begin
                row_valid = 1'b1;
                for (int unsigned l = 0; l < LANES; l++) begin
                    sym[l*8 +: 8] = vbid_byte;
                end
            end
            ST_MVID: begin
                row_valid = 1'b1;
                for (int unsigned l = 0; l < LANES; l++) begin
                    sym[l*8 +: 8] = mvid_lo;
                end
            end
            ST_MAUD: begin
                row_valid = 1'b1;
                for (int unsigned l = 0; l < LANES; l++) begin
                    sym[l*8 +: 8] = maud;
                end
            end
            ST_MSA: begin
                if (msa_valid) begin
                    sym       = msa_sym;
                    k         = msa_k;
                    row_valid = 1'b1;
                end else if (msa_done) begin
                    // First post-MSA row in the cycle the MSA completes.
                    row_valid = 1'b1;
                    if (dummy_rows == 16'd0) begin
                        for (int unsigned l = 0; l < LANES; l++) begin
                            sym[l*8 +: 8] = DP_CTRL_BE;
                        end
                        k = '1;
                    end else begin
                        sym = '0;
                        k   = '0;
                    end
                end
            end
            ST_DUMMY: begin
                if (dummy_cnt < dummy_rows) begin
                    row_valid = 1'b1;
                    sym       = '0;
                    k         = '0;
                end
            end
            ST_BE: begin
                row_valid = 1'b1;
                for (int unsigned l = 0; l < LANES; l++) begin
                    sym[l*8 +: 8] = DP_CTRL_BE;
                end
                k = '1;
            end
            default: begin
                row_valid = 1'b0;
            end
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state_q    <= ST_IDLE;
            dummy_cnt  <= 16'd0;
            rep_cnt    <= 2'd0;
            be_cnt     <= 2'd0;
            bs_idx     <= 2'd0;
            done_r     <= 1'b0;
        end else begin
            done_r <= 1'b0;

            case (state_q)
                ST_IDLE: begin
                    if (start) begin
                        dummy_cnt <= 16'd0;
                        rep_cnt   <= 2'd0;
                        bs_idx    <= 2'd0;
                        state_q   <= ST_VBID;
                    end
                end

                // DP 2.0 §2.2.1: VB-ID/Mvid/Maud are transported four times
                // in total (4/LANES rows per lane).
                ST_VBID: begin
                    if (rep_cnt == (REP_ROWS - 1)) begin
                        rep_cnt <= 2'd0;
                        state_q <= ST_MVID;
                    end else begin
                        rep_cnt <= rep_cnt + 2'd1;
                    end
                end
                ST_MVID: begin
                    if (rep_cnt == (REP_ROWS - 1)) begin
                        rep_cnt <= 2'd0;
                        state_q <= ST_MAUD;
                    end else begin
                        rep_cnt <= rep_cnt + 2'd1;
                    end
                end
                ST_MAUD: begin
                    if (rep_cnt == (REP_ROWS - 1)) begin
                        rep_cnt <= 2'd0;
                        state_q <= ST_MSA;
                    end else begin
                        rep_cnt <= rep_cnt + 2'd1;
                    end
                end

                ST_MSA: begin
                    if (msa_done) begin
                        if (dummy_rows == 16'd0) begin
                            // The done cycle already emitted BE #1.
                            be_cnt  <= 2'd1;
                            state_q <= ST_BE;
                        end else if (dummy_rows == 16'd1) begin
                            // The done cycle emitted the only dummy row.
                            be_cnt  <= 2'd0;
                            state_q <= ST_BE;
                        end else begin
                            dummy_cnt <= 16'd1;
                            state_q   <= ST_DUMMY;
                        end
                    end
                end

                ST_DUMMY: begin
                    if ((dummy_cnt + 16'd1) >= dummy_rows) begin
                        be_cnt  <= 2'd0;
                        state_q <= ST_BE;
                    end else begin
                        dummy_cnt <= dummy_cnt + 16'd1;
                    end
                end

                ST_BE: begin
                    if (be_cnt == 2'd3) begin
                        state_q <= ST_IDLE;
                    end else begin
                        be_cnt <= be_cnt + 2'd1;
                    end
                end

                default: state_q <= ST_IDLE;
            endcase
        end
    end

endmodule
