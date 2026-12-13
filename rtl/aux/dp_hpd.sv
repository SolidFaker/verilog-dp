`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_hpd
//   - HPD / IRQ_HPD 处理
//   - role_sink=1：宿端驱动 HPD 高；irq_req 产生低脉冲 IRQ_HPD
//   - role_sink=0：源端监测 HPD；去抖后输出 present；短低脉冲输出 irq
//   - 逻辑级 HPD，电气电平转换在板级/外部芯片
// -----------------------------------------------------------------------------
module dp_hpd #(
    parameter int unsigned DEBOUNCE_CLKS   = 1000,
    parameter int unsigned IRQ_MIN_CLKS    = 100,
    parameter int unsigned IRQ_MAX_CLKS    = 100000,
    parameter int unsigned IRQ_WIDTH_CLKS  = 100000,
    // Minimum spacing between consecutive IRQ_HPD pulses (DP spec: >=2 ms).
    parameter int unsigned IRQ_COOLDOWN_CLKS = 200000
) (
    input  logic clk,
    input  logic rst,

    input  logic role_sink,
    input  logic irq_req,       // sink
    output logic hpd_out,       // sink drive
    input  logic hpd_in,        // source input

    output logic hpd_present,   // source
    output logic hpd_irq        // source one-cycle pulse
);

    // 源端 2FF 同步
    logic hpd_meta;
    logic hpd_sync;

    always_ff @(posedge clk) begin
        if (rst) begin
            hpd_meta <= 1'b0;
            hpd_sync <= 1'b0;
        end else begin
            hpd_meta <= hpd_in;
            hpd_sync <= hpd_meta;
        end
    end

    // 源端去抖 + IRQ/拔出检测
    logic        stable;
    logic [31:0] debounce_cnt;
    logic [31:0] low_cnt;
    logic        low_seen;
    logic        irq_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            stable       <= 1'b0;
            debounce_cnt <= 32'd0;
            low_cnt      <= 32'd0;
            low_seen     <= 1'b0;
            irq_r        <= 1'b0;
            hpd_present  <= 1'b0;
            hpd_irq      <= 1'b0;
        end else begin
            hpd_irq <= 1'b0;
            irq_r   <= 1'b0;

            // 去抖
            if (hpd_sync != stable) begin
                if (debounce_cnt >= DEBOUNCE_CLKS) begin
                    stable       <= hpd_sync;
                    debounce_cnt <= 32'd0;
                end else begin
                    debounce_cnt <= debounce_cnt + 32'd1;
                end
            end else begin
                debounce_cnt <= 32'd0;
            end

            // 低脉冲/拔出检测（基于同步后的 HPD）
            if (!hpd_sync) begin
                low_seen <= 1'b1;
                if (low_cnt != 32'hFFFF_FFFF) begin
                    low_cnt <= low_cnt + 32'd1;
                end
                if (low_cnt >= IRQ_MAX_CLKS) begin
                    stable <= 1'b0; // 长低：视为拔出
                end
            end else begin
                if (low_seen) begin
                    if ((low_cnt >= IRQ_MIN_CLKS) &&
                        (low_cnt <  IRQ_MAX_CLKS)) begin
                        irq_r <= 1'b1;
                    end
                end
                low_cnt  <= 32'd0;
                low_seen <= 1'b0;
            end

            // present 跟随去抖后的 stable（源端）
            hpd_present <= stable;
            hpd_irq     <= irq_r;
        end
    end

    // 宿端 IRQ 低脉冲
    logic [31:0] irq_width_cnt;
    logic [31:0] cooldown_cnt;
    logic        irq_active;
    logic        irq_req_q;
    logic        irq_pending;

    always_ff @(posedge clk) begin
        if (rst) begin
            irq_active    <= 1'b0;
            irq_width_cnt <= 32'd0;
            cooldown_cnt  <= 32'd0;
            irq_req_q     <= 1'b0;
            irq_pending   <= 1'b0;
            hpd_out       <= 1'b1; // 宿端上电 HPD 高
        end else begin
            irq_req_q <= irq_req;

            if (cooldown_cnt != 32'd0) begin
                cooldown_cnt <= cooldown_cnt - 32'd1;
            end

            if (role_sink) begin
                // Latch an IRQ request even during the cooldown; it is sent
                // as soon as the minimum spacing allows.
                if (irq_req && !irq_req_q && !irq_active) begin
                    irq_pending <= 1'b1;
                end
                if (!irq_active && irq_pending && (cooldown_cnt == 32'd0)) begin
                    irq_pending   <= 1'b0;
                    irq_active    <= 1'b1;
                    irq_width_cnt <= 32'd0;
                    hpd_out       <= 1'b0;
                end else if (irq_active) begin
                    if (irq_width_cnt >= IRQ_WIDTH_CLKS) begin
                        irq_active   <= 1'b0;
                        hpd_out      <= 1'b1;
                        cooldown_cnt <= IRQ_COOLDOWN_CLKS;
                    end else begin
                        irq_width_cnt <= irq_width_cnt + 32'd1;
                    end
                end
            end else begin
                hpd_out <= 1'b0;
            end
        end
    end

endmodule
