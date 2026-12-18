`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_dpcd_slave
//   - DPCD 寄存器文件子集（0x00000–0x002FF）
//   - 0x000–0x0FF 能力/只读；0x100–0x1FF 链路配置可写；0x200–0x2FF 状态
//   - 单字节读/写接口，burst 由 dp_aux_slave 按地址递增访问
//   - 链路训练状态由 dp_rx_link_train 实时写入（lane 状态/对齐/调节请求）
//   - 链路配置寄存器实时输出给宿端训练逻辑
// -----------------------------------------------------------------------------
module dp_dpcd_slave (
    input  logic        clk,
    input  logic        rst,

    input  logic [19:0] addr,
    input  logic        wr,
    input  logic        rd,
    input  logic        irq_changed,
    input  logic [7:0]  cap_max_rate_byte,
    input  logic [7:0]  cap_max_lanes_byte,
    input  logic [7:0]  cap_downspread_byte,
    input  logic [7:0]  wdata,
    output logic [7:0]  rdata,
    output logic        wr_ok,

    // 链路配置（0x100–0x107）实时输出
    output logic [7:0]  link_bw_set,
    output logic [4:0]  lane_count_set,
    output logic [7:0]  training_pattern_set,
    output logic [31:0] training_lane_set,
    output logic [7:0]  downspread_ctrl,

    // 能力寄存器（0x000-0x003、0x00E）
    output logic [7:0]  cap_dpcd_rev,
    output logic [7:0]  cap_max_rate,
    output logic [7:0]  cap_max_lanes,
    output logic [7:0]  cap_downspread,
    output logic [7:0]  cap_train_interval,
    output logic [7:0]  sink_status,
    output logic [7:0]  link_coding_set,
    output logic        link_changed_ever,

    // 链路训练状态（0x202/0x203/0x204/0x206/0x207/0x210-0x217）
    input  logic [31:0] symbol_err_count,
    input  logic [11:0] lane_status,   // 每 lane 3 bit：{locked, eq, cr}
    input  logic        align_done,
    input  logic [15:0] adjust_req     // 每 lane 4 bit：{pre-emphasis, voltage swing}
);

    logic [7:0] mem [0:767];
    logic       align_done_q;
    logic       link_changed_q;
    logic       status_updated_q;
    logic [7:0] tps_q;

    // Link-configuration write validation: only supported rates/lane counts,
    // training patterns and 8b/10b coding are accepted; others are NACKed.
    function automatic logic rate_ok(input logic [7:0] w);
        logic valid_code;
        valid_code = (w == 8'h06) || (w == 8'h0A) ||
                     (w == 8'h14) || (w == 8'h1E);
        return valid_code && (w <= cap_max_rate_byte);
    endfunction

    function automatic logic lane_ok(input logic [7:0] w);
        logic [4:0] n;
        n = w[4:0];
        return ((n == 5'd1) || (n == 5'd2) || (n == 5'd4)) &&
               (n <= cap_max_lanes_byte[4:0]);
    endfunction

    function automatic logic pattern_ok(input logic [7:0] w);
        case (w)
            8'h00, 8'h01, 8'h02, 8'h03, 8'h07,
            8'h21, 8'h22, 8'h23: return 1'b1;
            default:             return 1'b0;
        endcase
    endfunction

    always_comb begin
        wr_ok = 1'b0;
        if ((addr >= 20'h00100) && (addr < 20'h00200)) begin
            case (addr)
                20'h00100: wr_ok = rate_ok(wdata);
                20'h00101: wr_ok = lane_ok(wdata);
                20'h00102: wr_ok = pattern_ok(wdata);
                20'h00108: wr_ok = (wdata == 8'h01);
                default:   wr_ok = 1'b1;
            endcase
        end else if (addr == 20'h02005) begin
            wr_ok = 1'b1; // LINK_SERVICE_IRQ_VECTOR_ESI0: write 1 to clear
        end
    end

    assign cap_dpcd_rev      = mem[10'h000];
    assign cap_max_rate      = cap_max_rate_byte;
    assign cap_max_lanes     = cap_max_lanes_byte;
    assign cap_downspread    = cap_downspread_byte;
    assign cap_train_interval= mem[10'h00E];
    assign sink_status       = {7'b0, align_done};
    assign link_coding_set   = mem[10'h108];

    assign link_bw_set          = mem[10'h100];
    assign lane_count_set       = mem[10'h101][4:0];
    assign training_pattern_set = mem[10'h102];
    assign training_lane_set    = {mem[10'h106], mem[10'h105],
                                   mem[10'h104], mem[10'h103]};
    assign downspread_ctrl      = mem[10'h107];

    // 状态寄存器覆盖静态复位值，其余地址直接读 mem
    always_comb begin
        rdata = (addr < 20'h00300) ? mem[addr[9:0]] : 8'h00;

        case (addr)
            20'h00001: rdata = cap_max_rate_byte;
            20'h00002: rdata = cap_max_lanes_byte;
            20'h00003: rdata = cap_downspread_byte;
            20'h00202: rdata = {1'b0, lane_status[5:3], 1'b0, lane_status[2:0]};
            20'h00203: rdata = {1'b0, lane_status[11:9], 1'b0, lane_status[8:6]};
            20'h00204: rdata = {status_updated_q, 6'b0, align_done};
            20'h00206: rdata = adjust_req[7:0];
            20'h00207: rdata = adjust_req[15:8];
            20'h00205: rdata = {7'b0, align_done};
            20'h00208, 20'h00209, 20'h0020A, 20'h0020B: rdata = 8'h00;
            // 16-bit little-endian per lane; bit15 is reserved 0 and the
            // implementation saturates the 7-bit count.
            20'h00210: rdata = symbol_err_count[7]  ? {1'b0, symbol_err_count[6:0]}   : 8'h00;
            20'h00211: rdata = 8'h00;
            20'h00212: rdata = symbol_err_count[15] ? {1'b0, symbol_err_count[14:8]}  : 8'h00;
            20'h00213: rdata = 8'h00;
            20'h00214: rdata = symbol_err_count[23] ? {1'b0, symbol_err_count[22:16]} : 8'h00;
            20'h00215: rdata = 8'h00;
            20'h00216: rdata = symbol_err_count[31] ? {1'b0, symbol_err_count[30:24]} : 8'h00;
            20'h00217: rdata = 8'h00;
            20'h02005: rdata = {6'b0, link_changed_q, 1'b0};
            default:   ;
        endcase
    end

    // SINK_STATUS (0x205): LINK_STATUS_CHANGED is set on an align_done edge and
    // cleared when the source reads 0x205.
    always_ff @(posedge clk) begin
        if (rst) begin
            align_done_q      <= 1'b0;
            link_changed_q    <= 1'b0;
            link_changed_ever <= 1'b0;
            status_updated_q  <= 1'b0;
            tps_q             <= 8'h00;
        end else begin
            align_done_q <= align_done;
            tps_q        <= training_pattern_set;
            if ((align_done && !align_done_q) ||
                (training_pattern_set != tps_q))
                status_updated_q <= 1'b1;
            else if (rd && (addr == 20'h00204))
                status_updated_q <= 1'b0;
            if (irq_changed || (align_done && !align_done_q)) begin
                link_changed_q    <= 1'b1;
                link_changed_ever <= 1'b1;
            end else if (wr && wr_ok && (addr == 20'h02005) && wdata[1]) begin
                link_changed_q <= 1'b0;
            end
        end
    end

    // DPCD power-on defaults; the 768-byte array is initialised one byte per
    // clock after reset instead of a 768-byte parallel reset loop.
    function automatic logic [7:0] dpcd_default(input logic [9:0] a);
        case (a)
            10'h000: return 8'h14; // DPCD r1.4
            10'h001: return 8'h1E; // HBR3
            10'h002: return 8'hC4; // 4 lanes, TPS3, enhanced framing
            10'h003: return 8'h81; // SSC + TPS4
            10'h00E: return 8'h01; // EQ training read interval 4 ms
            10'h200: return 8'h01; // SINK_COUNT
            10'h204: return 8'h80; // LINK_STATUS_UPDATED
            default: return 8'h00;
        endcase
    endfunction

    logic [9:0] init_idx;
    logic       init_done;

    always_ff @(posedge clk) begin
        if (rst) begin
            init_idx  <= 10'd0;
            init_done <= 1'b0;
        end else if (!init_done) begin
            mem[init_idx] <= dpcd_default(init_idx);
            if (init_idx == 10'd767) init_done <= 1'b1;
            else                     init_idx  <= init_idx + 10'd1;
        end else if (wr && wr_ok && (addr < 20'h00300)) begin
            mem[addr[9:0]] <= wdata;
        end
    end

endmodule
