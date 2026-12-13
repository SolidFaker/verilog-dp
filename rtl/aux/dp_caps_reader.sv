`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_caps_reader
//   - HPD 就绪/IRQ 后通过 native AUX 读取 DPCD 0x000-0x003 能力字段
//   - 解码 MAX_LINK_RATE / MAX_LANE_COUNT / TPS3 / TPS4，供 link policy 使用
//   - 读失败时使用保守默认（HBR3/4 lane/TPS3+TPS4），由 policy 再与源端上限取小
//   - 与 dp_aux_master 的请求/应答接口一致
// -----------------------------------------------------------------------------
module dp_caps_reader (
    input  logic         clk,
    input  logic         rst,

    input  logic         start,
    input  logic         clear,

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
    output logic         valid,
    output logic         done,       // one-cycle pulse
    output logic [1:0]   max_rate,
    output logic [2:0]   max_lanes,
    output logic         tps3,
    output logic         tps4
);

    localparam logic [19:0] CAPS_ADDR = 20'h00000;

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
        req_addr  = CAPS_ADDR;
        req_len   = 5'd4;
        req_wdata = '0;
        if (state_q == ST_RD)
            req_start = 1'b1;
    end

    function automatic logic [1:0] rate_sel(input logic [7:0] code);
        case (code)
            8'h06:   return 2'd0; // RBR
            8'h0A:   return 2'd1; // HBR
            8'h14:   return 2'd2; // HBR2
            8'h1E:   return 2'd3; // HBR3
            default: return 2'd3;
        endcase
    endfunction

    function automatic logic [2:0] lane_sel(input logic [4:0] n);
        case (n)
            5'd1:    return 3'd1;
            5'd2:    return 3'd2;
            5'd4:    return 3'd4;
            default: return 3'd4;
        endcase
    endfunction

    always_ff @(posedge clk) begin
        if (rst || clear) begin
            state_q   <= ST_IDLE;
            valid     <= 1'b0;
            done      <= 1'b0;
            max_rate  <= 2'd3;
            max_lanes <= 3'd4;
            tps3      <= 1'b1;
            tps4      <= 1'b1;
        end else begin
            done <= 1'b0;
            case (state_q)
                ST_IDLE: begin
                    if (start) begin
                        valid   <= 1'b0;
                        state_q <= ST_RD;
                    end
                end
                ST_RD: begin
                    state_q <= ST_WAIT;
                end
                ST_WAIT: begin
                    if (req_done) begin
                        if (req_error) begin
                            max_rate  <= 2'd3;
                            max_lanes <= 3'd4;
                            tps3      <= 1'b1;
                            tps4      <= 1'b1;
                        end else begin
                            max_rate  <= rate_sel(rsp_rdata[15:8]);
                            max_lanes <= lane_sel(rsp_rdata[20:16]);
                            tps3      <= rsp_rdata[22];
                            tps4      <= rsp_rdata[31];
                        end
                        valid   <= 1'b1;
                        done    <= 1'b1;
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

endmodule
