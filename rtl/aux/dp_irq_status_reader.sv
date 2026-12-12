`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_irq_status_reader
//   - IRQ_HPD 服务流程：先通过 native AUX 读取 DPCD SINK_STATUS (0x205)，
//     观察 LINK_STATUS_CHANGED / RX_CAP_CHANGED，再决定是否重新训练
//   - 读完成后输出 retrain 单拍脉冲（当前模型：任一 IRQ 都重训，同时把读到的
//     状态暴露给上层/验证）
//   - 与 dp_aux_master 的请求/应答接口一致，AUX 总线由 dp_tx_top 复用
// -----------------------------------------------------------------------------
module dp_irq_status_reader (
    input  logic         clk,
    input  logic         rst,

    input  logic         irq,        // IRQ_HPD pulse
    input  logic         link_up,

    output logic         req_start,
    output logic         req_write,
    output logic         req_i2c,
    output logic [19:0]  req_addr,
    output logic [4:0]   req_len,
    output logic [127:0] req_wdata,
    input  logic         req_done,
    input  logic         req_error,
    input  logic [127:0] rsp_rdata,

    output logic         busy,
    output logic         retrain,          // one-cycle pulse
    output logic         link_changed,
    output logic [7:0]   read_count
);

    localparam logic [19:0] SINK_STATUS_ADDR = 20'h00205;

    typedef enum logic [1:0] {
        ST_IDLE,
        ST_RD,
        ST_WAIT,
        ST_DONE
    } state_t;

    state_t state_q;

    assign busy = (state_q != ST_IDLE);

    always_comb begin
        req_start = 1'b0;
        req_write = 1'b0;
        req_i2c   = 1'b0;
        req_addr  = SINK_STATUS_ADDR;
        req_len   = 5'd1;
        req_wdata = '0;
        if (state_q == ST_RD) begin
            req_start = 1'b1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state_q       <= ST_IDLE;
            retrain       <= 1'b0;
            link_changed  <= 1'b0;
            read_count    <= 8'd0;
        end else begin
            retrain <= 1'b0;
            case (state_q)
                ST_IDLE: begin
                    if (irq && link_up) begin
                        link_changed <= 1'b0;
                        state_q      <= ST_RD;
                    end
                end
                ST_RD: begin
                    state_q <= ST_WAIT;
                end
                ST_WAIT: begin
                    if (req_done) begin
                        link_changed <= rsp_rdata[1];
                        if (read_count != 8'hFF)
                            read_count <= read_count + 8'd1;
                        retrain <= 1'b1;
                        state_q <= ST_DONE;
                    end
                end
                ST_DONE: begin
                    state_q <= ST_IDLE;
                end
                default: state_q <= ST_IDLE;
            endcase
        end
    end

    /* verilator lint_off UNUSEDSIGNAL */
    logic unused_err;
    assign unused_err = req_error;
    /* verilator lint_on UNUSEDSIGNAL */

endmodule
