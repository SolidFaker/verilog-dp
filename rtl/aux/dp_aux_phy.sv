`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_aux_phy
//   - DisplayPort AUX_CH Manchester-II PHY（三线外部芯片接口）
//   - aux_oe / aux_tx / aux_rx；差分电气由外部 AUX 芯片完成
//   - 1Mbps 标称；HALF_BIT_CLKS = 时钟频率 / 2Mbps（100MHz -> 50）
//   - TX/RX FIFO（32 字节），自动生成 precharge/SYNC/STOP
//   - 参考并改写自 MIT 许可的 hamsternz/DisplayPort_Verilog aux_interface.v
// -----------------------------------------------------------------------------
module dp_aux_phy #(
    parameter int unsigned HALF_BIT_CLKS     = 50,
    parameter int unsigned TIMEOUT_HALF_BITS = 800
) (
    input  logic        clk,
    input  logic        rst,

    input  logic        aux_rx,
    output logic        aux_tx,
    output logic        aux_oe,

    input  logic        tx_wr_en,
    input  logic [7:0]  tx_data,
    output logic        tx_full,

    input  logic        rx_rd_en,
    output logic [7:0]  rx_data,
    output logic        rx_empty,

    output logic        busy,
    input  logic        abort_req,
    input  logic        wait_reply,
    output logic        timeout,
    output logic        rx_stop   // STOP detected (request framing end)
);

    localparam logic [7:0]  HALF_MAX_8    = HALF_BIT_CLKS[7:0] - 8'd1;
    localparam logic [7:0]  HALF_RESYNC_8 = HALF_BIT_CLKS[7:0] / 8'd2;
    localparam logic [15:0] TIMEOUT_MAX_16 = TIMEOUT_HALF_BITS[15:0] - 16'd1;
    localparam int unsigned FIFO_DEPTH = 32;

    // Pre-charge + SYNC: DP 1.2 §3.4.1.2 requires 26-32 consecutive
    // Manchester zeros before the end of the SYNC pattern (10-16 pre-charge
    // plus 16 SYNC).  Each 0x5555 word is 8 zeros, so four words = 32 zeros:
    // IDLE + PRE = 16 pre-charge zeros, SYNC + SYNC2 = 16 SYNC zeros.
    localparam logic [3:0] TX_IDLE      = 4'd0;
    localparam logic [3:0] TX_PRE       = 4'd1;
    localparam logic [3:0] TX_SYNC      = 4'd2;
    localparam logic [3:0] TX_SYNC2     = 4'd3;
    localparam logic [3:0] TX_START     = 4'd4;
    localparam logic [3:0] TX_SEND_DATA = 4'd5;
    localparam logic [3:0] TX_STOP      = 4'd6;
    localparam logic [3:0] TX_FLUSH     = 4'd7;
    localparam logic [3:0] TX_WAITING   = 4'd8;

    localparam logic [2:0] RX_WAITING   = 3'd0;
    localparam logic [2:0] RX_DATA      = 3'd1;
    localparam logic [2:0] RX_DONE      = 3'd2;

    // TX state
    logic [3:0]  tx_state;
    logic [7:0]  bit_counter;
    logic [15:0] data_sr;
    logic [15:0] busy_sr;
    logic [9:0]  rx_holdoff;
    logic        rx_reset;
    logic        tx_rd_en;
    logic [7:0]  tx_rd_data;

    logic [7:0]  tx_fifo [0:FIFO_DEPTH-1];
    logic [4:0]  tx_wr_ptr;
    logic [4:0]  tx_rd_ptr;
    logic [4:0]  tx_wr_ptr_plus_1;
    logic        tx_empty;

    // RX state
    logic [2:0]  rx_state;
    logic [7:0]  rx_count;
    logic [15:0] rx_buffer;
    logic [15:0] rx_bits;
    logic        rx_a_bit;
    logic        rx_synced;
    logic [7:0]  alt_run;        // consecutive half-bit transitions
    logic        precharge_ok;   // >=16 Manchester zeros seen (>=32 transitions)
    logic        rx_samp_last;   // previous half-bit sample
    logic        rx_meta;
    logic        rx_last;
    logic        rx_finished;
    logic        rx_wr_en;
    logic [7:0]  rx_wr_data;

    logic [7:0]  rx_fifo [0:FIFO_DEPTH-1];
    logic [4:0]  rx_wr_ptr;
    logic [4:0]  rx_rd_ptr;
    logic [4:0]  rx_wr_ptr_plus_1;
    logic        rx_full;

    // timeout
    logic [15:0] timeout_count;
    logic        timeout_r;

    assign tx_wr_ptr_plus_1 = tx_wr_ptr + 5'd1;
    assign rx_wr_ptr_plus_1 = rx_wr_ptr + 5'd1;

    assign tx_full  = (tx_wr_ptr_plus_1 == tx_rd_ptr);
    assign rx_empty = (rx_wr_ptr == rx_rd_ptr);
    assign rx_full  = (rx_wr_ptr_plus_1 == rx_rd_ptr);
    assign tx_empty = (tx_wr_ptr == tx_rd_ptr);

    assign busy = !((tx_empty == 1'b1) && (tx_state == TX_IDLE));

    // -------------------------------------------------------------------------
    // TX：bit counter / Manchester shift / FSM
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_state    <= TX_IDLE;
            bit_counter <= '0;
            data_sr     <= '0;
            busy_sr     <= '0;
            rx_holdoff  <= '0;
            rx_reset    <= 1'b0;
            tx_rd_en    <= 1'b0;
            aux_tx      <= 1'b0;
            aux_oe      <= 1'b0;
            timeout_r   <= 1'b0;
            timeout_count <= '0;
        end else begin
            tx_rd_en  <= 1'b0;
            rx_reset  <= 1'b0;
            timeout_r <= 1'b0;

            if (abort_req) begin
                tx_state <= TX_IDLE;
            end

            if (bit_counter == HALF_MAX_8) begin
                bit_counter <= '0;
                aux_tx      <= data_sr[15];
                aux_oe      <= busy_sr[15];
                data_sr     <= {data_sr[14:0], 1'b0};
                busy_sr     <= {busy_sr[14:0], 1'b0};

                // master 在 idle 时屏蔽自身；slave 在 idle 时必须接收请求
                if ((tx_state == TX_WAITING) ||
                    ((tx_state == TX_IDLE) && !wait_reply)) begin
                    rx_holdoff <= {rx_holdoff[8:0], 1'b0};
                end else begin
                    rx_holdoff <= 10'h3FF;
                end

                if (busy_sr[14] == 1'b0) begin
                    case (tx_state)
                        TX_IDLE: begin
                            if (!tx_empty) begin
                                data_sr  <= 16'b0101_0101_0101_0101;
                                busy_sr  <= 16'hFFFF;
                                tx_state <= TX_PRE;
                            end
                        end
                        TX_PRE: begin
                            data_sr  <= 16'b0101_0101_0101_0101;
                            busy_sr  <= 16'hFFFF;
                            tx_state <= TX_SYNC;
                        end
                        TX_SYNC: begin
                            data_sr  <= 16'b0101_0101_0101_0101;
                            busy_sr  <= 16'hFFFF;
                            tx_state <= TX_SYNC2;
                        end
                        TX_SYNC2: begin
                            data_sr  <= 16'b0101_0101_0101_0101;
                            busy_sr  <= 16'hFFFF;
                            tx_state <= TX_START;
                        end
                        TX_START: begin
                            data_sr  <= 16'b1111_0000_0000_0000;
                            busy_sr  <= 16'b1111_1111_0000_0000;
                            tx_state <= TX_SEND_DATA;
                            rx_reset <= 1'b1;
                            tx_rd_en <= 1'b1;
                        end
                        TX_SEND_DATA: begin
                            data_sr <= {tx_rd_data[7], ~tx_rd_data[7],
                                        tx_rd_data[6], ~tx_rd_data[6],
                                        tx_rd_data[5], ~tx_rd_data[5],
                                        tx_rd_data[4], ~tx_rd_data[4],
                                        tx_rd_data[3], ~tx_rd_data[3],
                                        tx_rd_data[2], ~tx_rd_data[2],
                                        tx_rd_data[1], ~tx_rd_data[1],
                                        tx_rd_data[0], ~tx_rd_data[0]};
                            busy_sr <= 16'hFFFF;
                            if (tx_empty) begin
                                tx_state <= TX_STOP;
                            end else begin
                                tx_rd_en <= 1'b1;
                            end
                        end
                        TX_STOP: begin
                            data_sr  <= 16'b1111_0000_0000_0000;
                            busy_sr  <= 16'b1111_1111_0000_0000;
                            tx_state <= TX_FLUSH;
                        end
                        TX_FLUSH: begin
                            tx_state <= wait_reply ? TX_WAITING : TX_IDLE;
                        end
                        TX_WAITING: begin
                            tx_state <= TX_WAITING;
                        end
                        default: begin
                            tx_state <= tx_state;
                        end
                    endcase
                end

                // 等待 reply 结束 / 超时
                if (tx_state == TX_WAITING) begin
                    if (timeout_count == TIMEOUT_MAX_16) begin
                        tx_state    <= TX_IDLE;
                        timeout_r   <= 1'b1;
                        timeout_count <= '0;
                    end else begin
                        timeout_count <= timeout_count + 16'd1;
                    end
                end else begin
                    timeout_count <= '0;
                end
            end else begin
                bit_counter <= bit_counter + 8'd1;
            end

            if ((tx_state == TX_WAITING) && rx_finished) begin
                tx_state <= TX_IDLE;
            end
        end
    end

    // -------------------------------------------------------------------------
    // TX FIFO
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr   <= '0;
            tx_rd_ptr   <= '0;
            tx_rd_data  <= '0;
        end else begin
            if (tx_wr_en && !tx_full) begin
                tx_fifo[tx_wr_ptr] <= tx_data;
                tx_wr_ptr <= tx_wr_ptr + 5'd1;
            end

            if (tx_rd_en && !tx_empty) begin
                tx_rd_data <= tx_fifo[tx_rd_ptr];
                tx_rd_ptr  <= tx_rd_ptr + 5'd1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // RX 同步器（2FF + 边沿检测用 last）
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_meta   <= 1'b0;
            rx_synced <= 1'b0;
            rx_last   <= 1'b0;
        end else begin
            rx_meta   <= (aux_rx == 1'b1);
            rx_synced <= rx_meta;
            rx_last   <= rx_synced;
        end
    end

    // -------------------------------------------------------------------------
    // RX：半 bit 采样 / SYNC 检测 / 字节恢复 / STOP 检测
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_state    <= RX_WAITING;
            rx_count    <= '0;
            rx_buffer   <= '0;
            rx_bits     <= '0;
            rx_a_bit    <= 1'b0;
            rx_finished <= 1'b0;
            rx_wr_en    <= 1'b0;
            rx_wr_data  <= '0;
            alt_run     <= 8'd0;
            precharge_ok<= 1'b0;
            rx_samp_last<= 1'b0;
        end else begin
            rx_wr_en    <= 1'b0;
            rx_finished <= 1'b0;

            if (rx_count == HALF_MAX_8) begin
                rx_a_bit  <= 1'b1;
                rx_buffer <= {rx_buffer[14:0], rx_synced};
                rx_bits   <= {rx_bits[14:0], 1'b1};
                rx_count  <= '0;
            end else begin
                rx_count <= rx_count + 8'd1;
                rx_a_bit <= 1'b0;
            end

            if (rx_a_bit) begin
                // Pre-charge qualifier: the line must have shown a run of
                // alternating half-bit samples (Manchester 0s) before
                // SYNC/START.  Compare with the previous half-bit sample,
                // not the previous clock.
                rx_samp_last <= rx_synced;
                if (rx_synced != rx_samp_last) begin
                    if (alt_run != 8'hFF) alt_run <= alt_run + 8'd1;
                end else begin
                    alt_run <= 8'd0;
                end
                if ((alt_run >= 8'd32) || precharge_ok) precharge_ok <= 1'b1;

                case (rx_state)
                    RX_WAITING: begin
                        if ((rx_buffer == 16'b0101_0101_1111_0000) &&
                            precharge_ok) begin
                            rx_bits <= 16'h0000;
                            if (rx_holdoff[9] == 1'b0) begin
                                rx_state <= RX_DATA;
                            end
                        end
                    end
                    RX_DATA: begin
                        if (rx_bits[15] == 1'b1) begin
                            rx_bits <= 16'h0000;
                            if ((rx_buffer[15] == rx_buffer[14]) ||
                                (rx_buffer[13] == rx_buffer[12]) ||
                                (rx_buffer[11] == rx_buffer[10]) ||
                                (rx_buffer[9]  == rx_buffer[8])  ||
                                (rx_buffer[7]  == rx_buffer[6])  ||
                                (rx_buffer[5]  == rx_buffer[4])  ||
                                (rx_buffer[3]  == rx_buffer[2])  ||
                                (rx_buffer[1]  == rx_buffer[0])) begin
                                rx_state <= RX_WAITING;
                                if (rx_holdoff[9] == 1'b0) begin
                                    rx_finished <= 1'b1;
                                end
                            end else begin
                                rx_wr_data <= {rx_buffer[15], rx_buffer[13],
                                               rx_buffer[11], rx_buffer[9],
                                               rx_buffer[7],  rx_buffer[5],
                                               rx_buffer[3],  rx_buffer[1]};
                                rx_wr_en <= 1'b1;
                            end
                        end
                    end
                    RX_DONE: begin
                        rx_state <= RX_DONE;
                    end
                    default: begin
                        rx_state <= RX_WAITING;
                    end
                endcase
            end

            // 边沿后把采样点移到一个半 bit 的中间
            if (rx_synced != rx_last) begin
                rx_count <= HALF_RESYNC_8;
            end

            if (rx_reset || abort_req) begin
                rx_state    <= RX_WAITING;
                alt_run     <= 8'd0;
                precharge_ok<= 1'b0;
                rx_samp_last<= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------------------
    // RX FIFO
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_wr_ptr <= '0;
            rx_rd_ptr <= '0;
            rx_data   <= '0;
        end else begin
            if (rx_reset) begin
                rx_wr_ptr <= rx_rd_ptr;
            end else if (rx_wr_en && !rx_full) begin
                rx_fifo[rx_wr_ptr] <= rx_wr_data;
                rx_wr_ptr <= rx_wr_ptr + 5'd1;
            end

            if (rx_rd_en && !rx_empty) begin
                rx_data   <= rx_fifo[rx_rd_ptr];
                rx_rd_ptr <= rx_rd_ptr + 5'd1;
            end
        end
    end

    assign timeout = timeout_r;
    assign rx_stop = rx_finished;

endmodule
