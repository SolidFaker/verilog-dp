`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_aux_slave
//   - DP AUX 宿端事务层：解析 native AUX read/write，访问 DPCD
//   - 请求头：COMM|ADDR19:16, ADDR15:8, ADDR7:0, LEN-1
//   - 回复：ACK/NACK + 读数据；写只读地址返回 NACK + 已写字节数
//   - 与 dp_aux_phy 的 RX/TX FIFO 对接；PHY wait_reply=0
// -----------------------------------------------------------------------------
module dp_aux_slave #(
    parameter int unsigned REPLY_DELAY_CLKS = 2000
) (
    input  logic        clk,
    input  logic        rst,

    // Verification-only: force the native AUX reply type
    //   0 = normal, 1 = NACK, 2 = DEFER
    input  logic [1:0]  rsp_fault,

    // Verification-only EDID content faults:
    //   0 = normal, 1 = no extensions (ext_count=0), 2 = corrupt base checksum
    input  logic [1:0]  edid_fault,

    input  logic        phy_rx_empty,
    input  logic        rx_stop,
    input  logic [7:0]  phy_rx_data,
    output logic        phy_rx_rd_en,

    output logic        phy_tx_wr_en,
    output logic [7:0]  phy_tx_data,
    input  logic        phy_tx_full,

    // DPCD 寄存器文件接口（由上层实例化 dp_dpcd_slave）
    output logic [19:0] dpcd_addr,
    output logic        dpcd_wr,
    output logic        dpcd_rd,
    output logic [7:0]  dpcd_wdata,
    input  logic [7:0]  dpcd_rdata,
    input  logic        dpcd_wr_ok
);

    localparam logic [3:0] CMD_NATIVE_WRITE = 4'h8;
    localparam logic [3:0] CMD_NATIVE_READ  = 4'h9;

    localparam logic [3:0]  REPLY_ACK  = 4'h0;
    localparam logic [3:0]  REPLY_NACK = 4'h1;
    localparam logic [15:0] REPLY_DELAY_16 = REPLY_DELAY_CLKS[15:0];

    typedef enum logic [3:0] {
        ST_IDLE,
        ST_RD_REQ,
        ST_RD_CAP,
        ST_RX_DATA,
        ST_RX_DATA_CAP,
        ST_EXEC_READ,
        ST_EXEC_READ_CAP,
        ST_EXEC_WRITE_SET,
        ST_EXEC_WRITE_DO,
        ST_EXEC_WRITE_DONE,
        ST_EXEC_I2C_READ,
        ST_EXEC_I2C_READ_CAP,
        ST_EXEC_I2C_WRITE_DONE,
        ST_ADDR_ONLY,
        ST_FLUSH,
        ST_TX_REPLY
    } state_t;

    state_t state_q, state_d;
    logic   stop_seen;
    logic [16:0] gap_cnt;

    logic [1:0]  byte_idx;
    logic [3:0]  cmd;
    logic [19:0] req_addr;
    logic [4:0]  req_len;
    logic [4:0]  data_idx;
    logic [7:0]  wr_buf [0:15];
    logic [7:0]  rsp_buf [0:16];
    logic [4:0]  rsp_nbytes;
    logic [3:0]  rsp_cmd;
    logic [4:0]  written;
    logic        nack;
    logic [4:0]  tx_idx;
    logic [15:0] reply_wait;

    logic [7:0]  edid_ptr;
    logic [7:0]  edid_seg;
    logic [7:0]  edid_addr;
    logic [7:0]  edid_data_raw;
    logic [7:0]  edid_data;

    dp_edid_rom u_edid (
        .addr (edid_addr),
        .seg  (edid_seg[1:0]),
        .data (edid_data_raw)
    );

    always_comb begin
        edid_data = edid_data_raw;
        if (edid_fault == 2'd1) begin
            // Claim no extension blocks, with a matching base checksum.
            if (edid_addr == 8'h7E)      edid_data = 8'h00;
            else if (edid_addr == 8'h7F) edid_data = 8'hB9;
        end else if (edid_fault == 2'd2) begin
            // Corrupt one base-block byte without fixing the checksum.
            if (edid_addr == 8'h08) edid_data = edid_data_raw ^ 8'hFF;
        end
    end

    // 首个应答字节：{I2C reply[1:0], native reply[1:0], 4'b0}
    logic [7:0] rsp_first_byte;
    always_comb begin
        rsp_first_byte = {rsp_cmd, 4'h0};
        if (cmd[3]) begin // native request
            if (rsp_fault == 2'd1)      rsp_first_byte[5:4] = 2'b01; // NACK
            else if (rsp_fault == 2'd2) rsp_first_byte[5:4] = 2'b10; // DEFER
        end
    end

    // 组合次态/控制
    always_comb begin
        state_d     = state_q;
        phy_rx_rd_en = 1'b0;
        phy_tx_wr_en = 1'b0;
        phy_tx_data  = 8'h00;
        dpcd_wr      = 1'b0;
        dpcd_rd      = (state_q == ST_EXEC_READ_CAP);

        case (state_q)
            ST_IDLE: begin
                if (!phy_rx_empty) begin
                    phy_rx_rd_en = 1'b1;
                    state_d = ST_RD_CAP;
                end
            end

            ST_RD_REQ: begin
                if (!phy_rx_empty) begin
                    phy_rx_rd_en = 1'b1;
                    state_d = ST_RD_CAP;
                end else if (rx_stop || stop_seen) begin
                    // Address-only I2C-over-AUX request (COMM+ADDR+ADDR then
                    // STOP, no LEN byte).
                    state_d = ST_ADDR_ONLY;
                end else if (gap_cnt >= 17'd100000) begin
                    state_d = ST_FLUSH;
                end
            end

            ST_FLUSH: begin
                if (!phy_rx_empty) phy_rx_rd_en = 1'b1;
                else               state_d = ST_IDLE;
            end

            ST_RX_DATA: begin
                if (!phy_rx_empty) begin
                    phy_rx_rd_en = 1'b1;
                    state_d = ST_RX_DATA_CAP;
                end else if (gap_cnt >= 17'd100000) begin
                    state_d = ST_FLUSH;
                end
            end

            ST_EXEC_WRITE_DO: begin
                if (dpcd_wr_ok) begin
                    dpcd_wr = 1'b1;
                end
            end

            ST_TX_REPLY: begin
                if ((reply_wait >= REPLY_DELAY_16) &&
                    (tx_idx < rsp_nbytes) && !phy_tx_full) begin
                    phy_tx_wr_en = 1'b1;
                    phy_tx_data  = (tx_idx == 5'd0) ? rsp_first_byte : rsp_buf[tx_idx];
                end
            end

            default: state_d = state_q;
        endcase
    end

    // 时序：请求解析 / 执行 / 回复
    always_ff @(posedge clk) begin
        if (rst) begin
            state_q   <= ST_IDLE;
            stop_seen <= 1'b0;
            gap_cnt   <= 17'd0;
            byte_idx  <= 2'd0;
            cmd       <= 4'h0;
            req_addr  <= 20'h0;
            req_len   <= 5'd1;
            data_idx  <= 5'd0;
            rsp_nbytes<= 5'd0;
            rsp_cmd   <= REPLY_ACK;
            written   <= 5'd0;
            nack      <= 1'b0;
            tx_idx    <= 5'd0;
            reply_wait<= 16'd0;
            dpcd_addr <= 20'h0;
            dpcd_wdata<= 8'h0;
            edid_ptr  <= 8'h0;
            edid_seg  <= 8'd0;
            edid_addr <= 8'h0;
            for (int unsigned i = 0; i < 16; i++) wr_buf[i] <= 8'h00;
            for (int unsigned i = 0; i < 17; i++) rsp_buf[i] <= 8'h00;
        end else begin
            state_q <= state_d;

            if (rx_stop) stop_seen <= 1'b1;
            if ((state_q == ST_RD_REQ) || (state_q == ST_RX_DATA)) begin
                if (!phy_rx_empty) gap_cnt <= 17'd0;
                else if (gap_cnt != 17'h1FFFF) gap_cnt <= gap_cnt + 17'd1;
            end else begin
                gap_cnt <= 17'd0;
            end

            case (state_q)
                ST_IDLE: begin
                    if (!phy_rx_empty) stop_seen <= 1'b0;
                    byte_idx <= 2'd0;
                    data_idx <= 5'd0;
                    written  <= 5'd0;
                    nack     <= 1'b0;
                    tx_idx   <= 5'd0;
                end

                ST_RD_CAP: begin
                    if (byte_idx == 2'd0) begin
                        cmd       <= phy_rx_data[7:4];
                        req_addr  <= {phy_rx_data[3:0], 16'h0000};
                        byte_idx  <= 2'd1;
                        state_q   <= ST_RD_REQ;
                    end else if (byte_idx == 2'd1) begin
                        req_addr[15:8] <= phy_rx_data;
                        byte_idx       <= 2'd2;
                        state_q        <= ST_RD_REQ;
                    end else if (byte_idx == 2'd2) begin
                        req_addr[7:0] <= phy_rx_data;
                        byte_idx      <= 2'd3;
                        state_q       <= ST_RD_REQ;
                    end else begin
                        req_len <= {1'b0, phy_rx_data[3:0]} + 5'd1;
                        byte_idx <= 2'd0;
                        data_idx <= 5'd0;

                        if (cmd == CMD_NATIVE_WRITE) begin
                            state_q <= ST_RX_DATA;
                        end else if (cmd == CMD_NATIVE_READ) begin
                            state_q <= ST_EXEC_READ;
                        end else if (!cmd[3]) begin
                            // I2C-over-AUX
                            if (cmd[1:0] == 2'b00) begin
                                state_q <= ST_RX_DATA;       // I2C write payload
                            end else if (cmd[1:0] == 2'b01) begin
                                state_q <= ST_EXEC_I2C_READ; // I2C read
                            end else begin
                                rsp_cmd    <= 4'b0100; // I2C NACK + native ACK
                                rsp_nbytes <= 5'd1;
                                tx_idx     <= 5'd0;
                                reply_wait <= 16'd0;
                                state_q    <= ST_TX_REPLY;
                            end
                        end else begin
                            rsp_cmd    <= REPLY_NACK;
                            rsp_nbytes <= 5'd1;
                            tx_idx     <= 5'd0;
                            reply_wait <= 16'd0;
                            state_q    <= ST_TX_REPLY;
                        end
                    end
                end

                ST_RX_DATA_CAP: begin
                    wr_buf[data_idx[3:0]] <= phy_rx_data;
                    if (data_idx == (req_len - 5'd1)) begin
                        data_idx <= 5'd0;
                        if (!cmd[3]) begin
                            state_q <= ST_EXEC_I2C_WRITE_DONE;
                        end else begin
                            state_q <= ST_EXEC_WRITE_SET;
                        end
                    end else begin
                        data_idx <= data_idx + 5'd1;
                        state_q  <= ST_RX_DATA;
                    end
                end

                ST_EXEC_READ: begin
                    if (data_idx < req_len) begin
                        dpcd_addr <= req_addr + {15'h0000, data_idx};
                        state_q   <= ST_EXEC_READ_CAP;
                    end else begin
                        rsp_cmd    <= REPLY_ACK;
                        rsp_nbytes <= req_len + 5'd1;
                        tx_idx     <= 5'd0;
                        reply_wait <= 16'd0;
                        state_q    <= ST_TX_REPLY;
                    end
                end

                ST_EXEC_READ_CAP: begin
                    rsp_buf[{1'b0, data_idx[3:0]} + 5'd1] <= dpcd_rdata;
                    data_idx <= data_idx + 5'd1;
                    state_q  <= ST_EXEC_READ;
                end

                ST_EXEC_WRITE_SET: begin
                    if (data_idx < req_len) begin
                        dpcd_addr  <= req_addr + {15'h0000, data_idx};
                        dpcd_wdata <= wr_buf[data_idx[3:0]];
                        state_q    <= ST_EXEC_WRITE_DO;
                    end else begin
                        state_q <= ST_EXEC_WRITE_DONE;
                    end
                end

                ST_EXEC_WRITE_DO: begin
                    if (dpcd_wr_ok) begin
                        written <= written + 5'd1;
                        data_idx <= data_idx + 5'd1;
                        state_q <= ST_EXEC_WRITE_SET;
                    end else begin
                        nack    <= 1'b1;
                        state_q <= ST_EXEC_WRITE_DONE;
                    end
                end

                ST_EXEC_WRITE_DONE: begin
                    if (nack) begin
                        rsp_cmd    <= REPLY_NACK;
                        rsp_buf[1] <= {3'b000, written};
                        rsp_nbytes <= 5'd2;
                    end else begin
                        rsp_cmd    <= REPLY_ACK;
                        rsp_nbytes <= 5'd1;
                    end
                    tx_idx     <= 5'd0;
                    reply_wait <= 16'd0;
                    state_q    <= ST_TX_REPLY;
                end

                ST_EXEC_I2C_WRITE_DONE: begin
                    if ((req_addr[19:8] == 12'h000) &&
                        (req_addr[7:0]  == 8'h50)  &&
                        (req_len >= 5'd1)) begin
                        edid_ptr <= wr_buf[0];
                        rsp_cmd  <= 4'b0000; // I2C ACK + native ACK
                    end else if ((req_addr[19:8] == 12'h000) &&
                                 (req_addr[7:0]  == 8'h30)  &&
                                 (req_len >= 5'd1)) begin
                        // EDID segment pointer (I2C address 0x30)
                        edid_seg <= wr_buf[0]; // E-DDC segment number
                        rsp_cmd  <= 4'b0000; // I2C ACK + native ACK
                    end else begin
                        rsp_cmd  <= 4'b0100; // I2C NACK + native ACK
                    end
                    rsp_nbytes <= 5'd1;
                    tx_idx     <= 5'd0;
                    reply_wait <= 16'd0;
                    state_q    <= ST_TX_REPLY;
                end

                ST_EXEC_I2C_READ: begin
                    if ((req_addr[19:8] == 12'h000) &&
                        (req_addr[7:0]  == 8'h50)  &&
                        (req_len != 5'd0)) begin
                        if (data_idx < req_len) begin
                            edid_addr <= edid_ptr + {3'b000, data_idx[4:0]};
                            state_q   <= ST_EXEC_I2C_READ_CAP;
                        end else begin
                            edid_ptr   <= edid_ptr + {3'b000, req_len[4:0]};
                            rsp_cmd    <= 4'b0000;
                            rsp_nbytes <= req_len + 5'd1;
                            tx_idx     <= 5'd0;
                            reply_wait <= 16'd0;
                            state_q    <= ST_TX_REPLY;
                        end
                    end else begin
                        rsp_cmd    <= 4'b0100;
                        rsp_nbytes <= 5'd1;
                        tx_idx     <= 5'd0;
                        reply_wait <= 16'd0;
                        state_q    <= ST_TX_REPLY;
                    end
                end

                ST_EXEC_I2C_READ_CAP: begin
                    rsp_buf[{1'b0, data_idx[3:0]} + 5'd1] <= edid_data;
                    data_idx <= data_idx + 5'd1;
                    state_q  <= ST_EXEC_I2C_READ;
                end

                ST_ADDR_ONLY: begin
                    stop_seen  <= 1'b0;
                    rsp_cmd    <= cmd[3] ? REPLY_NACK : REPLY_ACK;
                    rsp_nbytes <= 5'd1;
                    tx_idx     <= 5'd0;
                    reply_wait <= 16'd0;
                    byte_idx   <= 2'd0;
                    state_q    <= ST_TX_REPLY;
                end

                ST_TX_REPLY: begin
                    if (reply_wait < REPLY_DELAY_16) begin
                        reply_wait <= reply_wait + 16'd1;
                    end else if ((tx_idx < rsp_nbytes) && !phy_tx_full) begin
                        if ((tx_idx + 5'd1) == rsp_nbytes) begin
                            state_q <= ST_IDLE;
                        end else begin
                            tx_idx <= tx_idx + 5'd1;
                        end
                    end
                end

                default: state_q <= state_d;
            endcase
        end
    end

endmodule
