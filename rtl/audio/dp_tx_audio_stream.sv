`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_audio_stream
//   - 2ch LPCM 音频流→Audio_Stream SDP 流控
//   - 立体声样本进入 FIFO；每凑齐 2 个立体声样本（S0/S1）启动一个 SDP 包
//   - 包内为 4-lane 映射：lane0=S0_L, lane1=S0_R, lane2=S1_L, lane3=S1_R
// -----------------------------------------------------------------------------
module dp_tx_audio_stream #(
    parameter int unsigned FIFO_DEPTH = 64,
    parameter logic [7:0]  SDP_ID     = 8'h00
) (
    input  logic        clk,
    input  logic        rst,

    input  logic        sample_valid,
    output logic        sample_ready,
    input  logic [23:0] sample_l,
    input  logic [23:0] sample_r,

    output logic [31:0] sym,
    output logic [3:0]  k,
    output logic        row_valid,
    output logic        pkt_done
);

    localparam int unsigned FIFO_W = 48;

    typedef enum logic [2:0] {
        ST_IDLE,
        ST_POP0,
        ST_POP1,
        ST_START,
        ST_TX
    } state_t;

    state_t state_q;

    logic               fifo_full;
    logic               fifo_empty;
    logic [FIFO_W-1:0]  fifo_rdata;
    logic               fifo_rd;
    logic [31:0]        fifo_level;

    logic [23:0] s0_l, s0_r, s1_l, s1_r;
    logic        pack_start;
    logic        pack_done;

    assign sample_ready = !fifo_full;
    assign pkt_done     = pack_done;

    dp_fifo #(
        .WIDTH(FIFO_W),
        .DEPTH(FIFO_DEPTH)
    ) u_fifo (
        .clk    (clk),
        .rst    (rst),
        .wr_en  (sample_valid && !fifo_full),
        .wr_data({sample_l, sample_r}),
        .full   (fifo_full),
        .rd_en  (fifo_rd),
        .rd_data(fifo_rdata),
        .empty  (fifo_empty),
        .level  (fifo_level)
    );

    dp_tx_audio_sdp #(
        .SDP_ID(SDP_ID)
    ) u_sdp (
        .clk      (clk),
        .rst      (rst),
        .start    (pack_start),
        .s0_l     (s0_l),
        .s0_r     (s0_r),
        .s1_l     (s1_l),
        .s1_r     (s1_r),
        .sym      (sym),
        .k        (k),
        .row_valid(row_valid),
        .done     (pack_done)
    );

    always_comb begin
        fifo_rd    = 1'b0;
        pack_start = 1'b0;
        case (state_q)
            ST_POP0: fifo_rd = 1'b1;
            ST_POP1: fifo_rd = 1'b1;
            ST_START: pack_start = 1'b1;
            default: begin end
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state_q <= ST_IDLE;
            s0_l    <= 24'h0;
            s0_r    <= 24'h0;
            s1_l    <= 24'h0;
            s1_r    <= 24'h0;
        end else begin
            case (state_q)
                ST_IDLE: begin
                    if (!fifo_empty && (fifo_level >= 32'd2)) begin
                        state_q <= ST_POP0;
                    end
                end

                ST_POP0: begin
                    s0_l    <= fifo_rdata[47:24];
                    s0_r    <= fifo_rdata[23:0];
                    state_q <= ST_POP1;
                end

                ST_POP1: begin
                    s1_l    <= fifo_rdata[47:24];
                    s1_r    <= fifo_rdata[23:0];
                    state_q <= ST_START;
                end

                ST_START: begin
                    state_q <= ST_TX;
                end

                ST_TX: begin
                    if (pack_done) begin
                        state_q <= ST_IDLE;
                    end
                end

                default: state_q <= ST_IDLE;
            endcase
        end
    end

endmodule
