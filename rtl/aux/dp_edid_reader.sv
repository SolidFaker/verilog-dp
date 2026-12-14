`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_edid_reader
//   - Link-up 后通过 I2C-over-AUX 读取完整 EDID：
//       基块 128B -> 按 0x7E 扩展计数读取扩展块（最多 MAX_EXT 个）
//   - 每个 128B 块先写 I2C offset（0x50），再按 LEN 字节突发读取并做模 256
//     校验和检查；扩展块 #1 位于 segment 0 + 0x80，#2 位于 segment 1 + 0x00。
//   - segment 通过 I2C 地址 0x30 选择；每个扩展块读取前显式写 segment/offset。
//   - 全部校验和正确后 valid 置位并保持到复位；任一步失败 error 置位
//   - data/ext_data/ext2_data 输出各块前 16 字节，供上层/验证观察
// -----------------------------------------------------------------------------
module dp_edid_reader #(
    parameter logic [19:0] EDID_ADDR  = 20'h00050,
    parameter logic [19:0] SEG_ADDR   = 20'h00030,
    parameter int unsigned LEN        = 16,
    parameter int unsigned BASE_BYTES = 128,
    parameter int unsigned MAX_EXT    = 2
) (
    input  logic         clk,
    input  logic         rst,

    input  logic         start,
    input  logic         clear,   // e.g. HPD deassert: re-read after replug

    output logic         req_start,
    output logic         req_write,
    output logic         req_i2c,
    output logic [19:0]  req_addr,
    output logic [4:0]   req_len,
    output logic [127:0] req_wdata,
    input  logic         req_busy,
    input  logic         req_done,
    input  logic         req_error,
    input  logic [127:0] rsp_rdata,
    input  logic [4:0]   rsp_len,

    output logic         valid,
    output logic [127:0] data,
    output logic         error,
    output logic         busy,

    // Extended-block status (EDID 1.4 / CEA-861 / DisplayID)
    output logic [7:0]   ext_count,
    output logic         checksum_ok,
    output logic         ext_checksum_ok,
    output logic [127:0] ext_data,
    output logic         ext2_checksum_ok,
    output logic [127:0] ext2_data
);

    typedef enum logic [3:0] {
        ST_IDLE,
        ST_WR_SEG,
        ST_WR_SEG_WAIT,
        ST_WR_OFS,
        ST_WR_OFS_WAIT,
        ST_RD,
        ST_RD_WAIT,
        ST_DONE,
        ST_ERR
    } state_t;

    state_t state_q;

    localparam int unsigned BURSTS = BASE_BYTES / LEN;
    localparam int unsigned BCW    = (BURSTS <= 1) ? 1 : $clog2(BURSTS);

    logic [BCW-1:0] burst_cnt;
    logic           ext_phase;
    logic [7:0]     sum_q;
    logic [7:0]     ext_total;
    logic [3:0]     ext_idx;      // 1-based extension currently being read
    logic [2:0]     seg_req;
    logic [7:0]     ofs_req;
    logic [3:0]     next_ext;
    logic [7:0]     rsp_sum;

    assign next_ext = ext_idx + 4'd1;

    function automatic logic [7:0] burst_sum(input logic [127:0] v);
        logic [7:0] s;
        s = 8'h00;
        for (int unsigned i = 0; i < LEN; i++) begin
            s = s + v[i*8 +: 8];
        end
        return s;
    endfunction

    assign rsp_sum = burst_sum(rsp_rdata);

    assign busy = (state_q != ST_IDLE) && (state_q != ST_DONE);

    always_comb begin
        req_start = 1'b0;
        req_write = 1'b0;
        req_i2c   = 1'b1;
        req_addr  = EDID_ADDR;
        req_len   = 5'd1;
        req_wdata = '0;
        case (state_q)
            ST_WR_SEG: begin
                req_start = 1'b1;
                req_write = 1'b1;
                req_addr  = SEG_ADDR;
                req_len   = 5'd1;
                req_wdata = {126'h0, seg_req};
            end
            ST_WR_OFS: begin
                req_start = 1'b1;
                req_write = 1'b1;
                req_addr  = EDID_ADDR;
                req_len   = 5'd1;
                req_wdata = {120'h0, ofs_req};
            end
            ST_RD: begin
                req_start = 1'b1;
                req_write = 1'b0;
                req_addr  = EDID_ADDR;
                req_len   = LEN[4:0];
            end
            default: begin
            end
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst || clear) begin
            state_q          <= ST_IDLE;
            valid            <= 1'b0;
            error            <= 1'b0;
            data             <= '0;
            ext_data         <= '0;
            ext2_data        <= '0;
            ext_count        <= 8'h00;
            checksum_ok      <= 1'b0;
            ext_checksum_ok  <= 1'b0;
            ext2_checksum_ok <= 1'b0;
            burst_cnt        <= '0;
            ext_phase        <= 1'b0;
            sum_q            <= 8'h00;
            ext_total        <= 8'h00;
            ext_idx          <= 4'd0;
            seg_req          <= 3'd0;
            ofs_req          <= 8'h00;
        end else begin
            case (state_q)
                ST_IDLE: begin
                    if (start && !valid && !error) begin
                        burst_cnt  <= '0;
                        ext_phase  <= 1'b0;
                        sum_q      <= 8'h00;
                        ext_total  <= 8'h00;
                        ext_idx    <= 4'd0;
                        seg_req    <= 3'd0;
                        ofs_req    <= 8'h00;
                        checksum_ok     <= 1'b0;
                        ext_checksum_ok <= 1'b0;
                        ext2_checksum_ok<= 1'b0;
                        // Reset the I2C segment pointer so a re-plug cannot
                        // inherit a stale segment.
                        state_q    <= ST_WR_SEG;
                    end
                end
                ST_WR_SEG: begin
                    state_q <= ST_WR_SEG_WAIT;
                end
                ST_WR_SEG_WAIT: begin
                    if (req_done) begin
                        if (req_error) state_q <= ST_ERR;
                        else           state_q <= ST_WR_OFS;
                    end
                end
                ST_WR_OFS: begin
                    state_q <= ST_WR_OFS_WAIT;
                end
                ST_WR_OFS_WAIT: begin
                    if (req_done) begin
                        if (req_error) state_q <= ST_ERR;
                        else           state_q <= ST_RD;
                    end
                end
                ST_RD: begin
                    state_q <= ST_RD_WAIT;
                end
                ST_RD_WAIT: begin
                    if (req_done) begin
                        if (req_error) begin
                            state_q <= ST_ERR;
                        end else if (burst_cnt != BCW'(BURSTS - 1)) begin
                            if (!ext_phase && burst_cnt == '0) data <= rsp_rdata;
                            if (ext_phase && burst_cnt == '0) begin
                                if (ext_idx == 4'd1)      ext_data  <= rsp_rdata;
                                else if (ext_idx == 4'd2) ext2_data <= rsp_rdata;
                            end
                            burst_cnt <= burst_cnt + 1'b1;
                            sum_q     <= sum_q + rsp_sum;
                            state_q   <= ST_RD;
                        end else begin
                            // Last burst of the current 128-byte block.
                            if ((sum_q + rsp_sum) != 8'h00) begin
                                state_q <= ST_ERR;
                            end else if (!ext_phase) begin
                                if (burst_cnt == '0) data <= rsp_rdata;
                                checksum_ok <= 1'b1;
                                ext_total   <= rsp_rdata[14*8 +: 8];
                                ext_count   <= rsp_rdata[14*8 +: 8];
                                if ((rsp_rdata[14*8 +: 8] == 8'h00) ||
                                    (MAX_EXT == 0)) begin
                                    valid   <= 1'b1;
                                    state_q <= ST_DONE;
                                end else begin
                                    ext_phase <= 1'b1;
                                    ext_idx   <= 4'd1;
                                    seg_req   <= 3'd0;      // ext #1: seg 0
                                    ofs_req   <= 8'h80;     // ext #1: 0x80
                                    sum_q     <= 8'h00;
                                    burst_cnt <= '0;
                                    state_q   <= ST_WR_SEG;
                                end
                            end else begin
                                if (burst_cnt == '0) begin
                                    if (ext_idx == 4'd1)      ext_data  <= rsp_rdata;
                                    else if (ext_idx == 4'd2) ext2_data <= rsp_rdata;
                                end
                                if (ext_idx == 4'd1)      ext_checksum_ok  <= 1'b1;
                                if (ext_idx == 4'd2)      ext2_checksum_ok <= 1'b1;
                                if ((ext_idx >= ext_total) ||
                                    (ext_idx >= MAX_EXT[3:0])) begin
                                    valid   <= 1'b1;
                                    state_q <= ST_DONE;
                                end else begin
                                    ext_idx   <= next_ext;
                                    // ext n: segment n>>1, offset 0x80/0x00
                                    seg_req   <= next_ext[3:1]; // E-DDC segment number = n>>1
                                    ofs_req   <= next_ext[0] ? 8'h80 : 8'h00;
                                    sum_q     <= 8'h00;
                                    burst_cnt <= '0;
                                    state_q   <= ST_WR_SEG;
                                end
                            end
                        end
                    end
                end
                ST_DONE: begin
                    state_q <= ST_IDLE;
                end
                ST_ERR: begin
                    error   <= 1'b1;
                    state_q <= ST_IDLE;
                end
                default: state_q <= ST_IDLE;
            endcase
        end
    end

    /* verilator lint_off UNUSEDSIGNAL */
    logic unused_rsp_len;
    assign unused_rsp_len = ^rsp_len;
    logic unused_busy;
    assign unused_busy = req_busy;
    /* verilator lint_on UNUSEDSIGNAL */

endmodule
