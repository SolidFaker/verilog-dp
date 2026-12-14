`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_aux_master
//   - DP AUX 源端事务层：native AUX read/write
//   - 请求：COMM|ADDR19:16, ADDR15:8, ADDR7:0, LEN-1, [write data]
//   - 回复：解析 ACK/NACK/DEFER，读回数据
//   - 与 dp_aux_phy 的 TX/RX FIFO 对接；PHY wait_reply=1
// -----------------------------------------------------------------------------
module dp_aux_master #(
    parameter int unsigned MAX_LEN   = 16,
    parameter int unsigned RETRY_MAX = 3
) (
    input  logic                 clk,
    input  logic                 rst,

    input  logic                 req_start,
    input  logic                 req_write,
    input  logic                 req_i2c,
    input  logic [19:0]          req_addr,
    input  logic [4:0]           req_len,
    input  logic [MAX_LEN*8-1:0] req_wdata,
    output logic                 req_busy,
    output logic                 req_done,
    output logic                 req_error,
    output logic [MAX_LEN*8-1:0] rsp_rdata,
    output logic [4:0]           rsp_len,

    output logic                 phy_tx_wr_en,
    output logic [7:0]           phy_tx_data,
    input  logic                 phy_tx_full,
    input  logic                 phy_rx_empty,
    input  logic [7:0]           phy_rx_data,
    output logic                 phy_rx_rd_en,
    input  logic                 phy_busy,
    input  logic                 phy_timeout,
    output logic                 phy_abort
);

    localparam logic [3:0] CMD_NATIVE_WRITE = 4'h8;
    localparam logic [3:0] CMD_NATIVE_READ  = 4'h9;

    localparam logic [1:0] RPY_ACK   = 2'b00;
    localparam logic [1:0] RPY_NACK  = 2'b01;
    localparam logic [1:0] RPY_DEFER = 2'b10;

    localparam int unsigned RETRY_W = (RETRY_MAX <= 1) ? 1 : $clog2(RETRY_MAX + 1);
    localparam logic [RETRY_W-1:0] RETRY_LIMIT = RETRY_MAX[RETRY_W-1:0];

    typedef enum logic [3:0] {
        ST_IDLE,
        ST_BUILD,
        ST_SEND,
        ST_WAIT,
        ST_RD_REQ,
        ST_RD_CAP,
        ST_PARSE,
        ST_FAIL,
        ST_DONE
    } state_t;

    state_t state_q;

    logic        req_write_q;
    logic        req_i2c_q;
    logic [19:0] req_addr_q;
    logic [4:0]  req_len_q;
    logic [MAX_LEN*8-1:0] req_wdata_q;
    logic [4:0]  req_nbytes;
    logic [4:0]  tx_idx;
    logic [4:0]  rsp_cnt;
    logic [4:0]  rd_wait;
    logic [RETRY_W-1:0] retry_cnt;
    logic [7:0]  req_buf [0:19];
    logic [7:0]  rsp_buf [0:19];
    logic        done_r;
    logic        error_r;

    assign req_busy = (state_q != ST_IDLE);
    assign phy_abort = (state_q == ST_FAIL);

    // 组合 PHY 控制
    always_comb begin
        phy_tx_wr_en = 1'b0;
        phy_tx_data  = 8'h00;
        phy_rx_rd_en = 1'b0;

        if (state_q == ST_SEND) begin
            if ((tx_idx < req_nbytes) && !phy_tx_full) begin
                phy_tx_wr_en = 1'b1;
                phy_tx_data  = req_buf[tx_idx];
            end
        end

        if (state_q == ST_RD_REQ) begin
            if (!phy_rx_empty) begin
                phy_rx_rd_en = 1'b1;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state_q     <= ST_IDLE;
            req_write_q <= 1'b0;
            req_i2c_q   <= 1'b0;
            req_addr_q  <= 20'h0;
            req_len_q   <= 5'd1;
            req_wdata_q <= '0;
            req_nbytes  <= 5'd0;
            tx_idx      <= 5'd0;
            rsp_cnt     <= 5'd0;
            rd_wait     <= 5'd0;
            retry_cnt   <= '0;
            done_r      <= 1'b0;
            error_r     <= 1'b0;
            rsp_len     <= 5'd0;
            rsp_rdata   <= '0;
            for (int unsigned i = 0; i < 20; i++) begin
                req_buf[i] <= 8'h00;
                rsp_buf[i] <= 8'h00;
            end
        end else begin
            done_r  <= 1'b0;
            error_r <= 1'b0;

            case (state_q)
                ST_IDLE: begin
                    if (req_start && ((req_len > MAX_LEN[4:0]) ||
                                      ((req_len == 5'd0) && req_write))) begin
                        done_r  <= 1'b1;
                        error_r <= 1'b1;
                    end else if (req_start) begin
                        req_write_q <= req_write;
                        req_i2c_q   <= req_i2c;
                        req_addr_q  <= req_addr;
                        req_len_q   <= req_len;
                        req_wdata_q <= req_wdata;
                        retry_cnt   <= '0;
                        state_q     <= ST_BUILD;
                    end
                end

                ST_BUILD: begin
                    // 由锁存请求重建 AUX 请求头（首次发送与重试共用）
                    req_nbytes <= 5'd4 + (req_write_q ? req_len_q : 5'd0);
                    tx_idx     <= 5'd0;
                    rsp_cnt    <= 5'd0;
                    rd_wait    <= 5'd0;
                    rsp_len    <= 5'd0;
                    rsp_rdata  <= '0;

                    req_buf[0] <= {req_i2c_q ?
                                   (req_write_q ? 4'b0100 : 4'b0001) :
                                   (req_write_q ? CMD_NATIVE_WRITE : CMD_NATIVE_READ),
                                   req_addr_q[19:16]};
                    req_buf[1] <= req_addr_q[15:8];
                    req_buf[2] <= req_addr_q[7:0];
                    req_buf[3] <= {3'b000, req_len_q} - 8'd1;

                    for (int unsigned i = 0; i < MAX_LEN; i++) begin
                        if (i < req_len_q) begin
                            req_buf[4+i] <= req_wdata_q[i*8 +: 8];
                        end
                    end

                    state_q <= ST_SEND;
                end

                ST_SEND: begin
                    if (!phy_tx_full) begin
                        if ((tx_idx + 5'd1) == req_nbytes) begin
                            state_q <= ST_WAIT;
                        end else begin
                            tx_idx <= tx_idx + 5'd1;
                        end
                    end
                end

                ST_WAIT: begin
                    if (phy_timeout) begin
                        state_q <= ST_FAIL;
                    end else if (!phy_busy) begin
                        rd_wait <= 5'd0;
                        state_q <= ST_RD_REQ;
                    end
                end

                ST_RD_REQ: begin
                    rd_wait <= rd_wait + 5'd1;

                    if (!phy_rx_empty) begin
                        state_q <= ST_RD_CAP;
                        rd_wait <= 5'd0;
                    end else if (rsp_cnt != 5'd0) begin
                        // 已读到回复，再等几拍确认 FIFO 已排空
                        if (rd_wait >= 5'd3) begin
                            state_q <= ST_PARSE;
                        end
                    end else if (rd_wait >= 5'd15) begin
                        state_q <= ST_FAIL;
                    end
                end

                ST_RD_CAP: begin
                    if (rsp_cnt < 5'd20) begin
                        rsp_buf[rsp_cnt] <= phy_rx_data;
                        rsp_cnt <= rsp_cnt + 5'd1;
                    end
                    rd_wait <= 5'd0;
                    state_q <= ST_RD_REQ;
                end

                ST_PARSE: begin
                    // 默认按成功结束；任何解析错误改为进入重试/失败处理
                    done_r  <= 1'b1;
                    state_q <= ST_DONE;

                    if (rsp_cnt == 5'd0) begin
                        done_r  <= 1'b0;
                        state_q <= ST_FAIL;
                    end else if (req_i2c_q) begin
                        // I2C reply: bits3:2 = I2C ACK/NACK/DEFER
                        if ((rsp_buf[0][7:6] == 2'b00) &&
                            (rsp_buf[0][5:4] == RPY_ACK)) begin
                            if (!req_write_q) begin
                                if (rsp_cnt >= (req_len_q + 5'd1)) begin
                                    for (int unsigned i = 0; i < MAX_LEN; i++) begin
                                        if (i < req_len_q) begin
                                            rsp_rdata[i*8 +: 8] <= rsp_buf[1+i];
                                        end
                                    end
                                    rsp_len <= req_len_q;
                                end else begin
                                    done_r  <= 1'b0;
                                    state_q <= ST_FAIL;
                                end
                            end
                        end else begin
                            done_r  <= 1'b0;
                            state_q <= ST_FAIL;
                        end
                    end else begin
                        case (rsp_buf[0][5:4])
                            RPY_ACK: begin
                                if (!req_write_q) begin
                                    if (rsp_cnt >= (req_len_q + 5'd1)) begin
                                        for (int unsigned i = 0; i < MAX_LEN; i++) begin
                                            if (i < req_len_q) begin
                                                rsp_rdata[i*8 +: 8] <= rsp_buf[1+i];
                                            end
                                        end
                                        rsp_len <= req_len_q;
                                    end else begin
                                        done_r  <= 1'b0;
                                        state_q <= ST_FAIL;
                                    end
                                end
                            end
                            RPY_NACK: begin
                                done_r  <= 1'b0;
                                state_q <= ST_FAIL;
                            end
                            RPY_DEFER: begin
                                done_r  <= 1'b0;
                                state_q <= ST_FAIL;
                            end
                            default: begin
                                done_r  <= 1'b0;
                                state_q <= ST_FAIL;
                            end
                        endcase
                    end
                end

                ST_FAIL: begin
                    // 先等待 PHY 中止当前事务，再决定重试或报错
                    if (!phy_busy) begin
                        if (retry_cnt >= RETRY_LIMIT) begin
                            error_r <= 1'b1;
                            done_r  <= 1'b1;
                            state_q <= ST_DONE;
                        end else begin
                            retry_cnt <= retry_cnt + 1'b1;
                            state_q   <= ST_BUILD;
                        end
                    end
                end

                ST_DONE: begin
                    state_q <= ST_IDLE;
                end

                default: state_q <= ST_IDLE;
            endcase
        end
    end

    assign req_done  = done_r;
    assign req_error = error_r;

endmodule
