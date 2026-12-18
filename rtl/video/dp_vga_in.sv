`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_vga_in
//   Native VGA timing (pixel-clock domain) -> core-clock pixel valid/ready
//   stream.
//   - HS/VS/DE/pixel are sampled in the pixel clock domain; active pixels are
//     written into a dual-clock async FIFO (one pixel per pixel clock).
//   - The core clock side drains the FIFO when the DP video path is enabled;
//     while disabled, the FIFO is drained so stale pixels are discarded.
//   - frame_start (first DE rising edge after a VSYNC edge) is detected in the
//     pixel domain and transferred to the core domain as a toggle-synchronized
//     one-cycle pulse.
//   - overflow is a sticky pixel-domain flag synchronized to the core domain.
// -----------------------------------------------------------------------------
module dp_vga_in #(
    parameter int unsigned WIDTH      = 24,
    parameter int unsigned PPC        = 1,
    parameter int unsigned FIFO_DEPTH = 4096
) (
    input  logic              core_clk,
    input  logic              pix_clk,
    input  logic              rst_core,  // core_clk domain
    input  logic              rst_pix,   // pix_clk domain
    input  logic              enable,     // core-domain video enable

    input  logic              hsync,
    input  logic              vsync,
    input  logic              de,
    input  logic [2:0]        pix_cnt,
    input  logic [WIDTH-1:0]  pixel,

    output logic              video_valid,
    input  logic              video_ready,
    output logic [WIDTH-1:0]  video_pixel,
    output logic [2:0]        video_count,

    output logic              frame_start,
    output logic              overflow,
    output logic [31:0]       level
);

    localparam int unsigned ADDR_W = (FIFO_DEPTH <= 1) ? 1 : $clog2(FIFO_DEPTH);

    // -------------------------------------------------------------------------
    // Async pixel FIFO
    // -------------------------------------------------------------------------
    logic                 fifo_full;
    logic                 fifo_empty;
    logic                 fifo_ovf;
    logic                 fifo_rd;
    logic [WIDTH+2:0]     fifo_data;
    logic [ADDR_W:0]      fifo_level;

    logic capture_en;
    logic capture_now;
    logic de_d;
    logic pending;
    assign fifo_rd = !fifo_empty && (!enable || video_ready);
    assign capture_now = capture_en || (pending && de && !de_d);

    dp_async_fifo #(
        .WIDTH  (WIDTH+3),
        .ADDR_W (ADDR_W)
    ) u_fifo (
        .wclk     (pix_clk),
        .wrst     (rst_pix),
        .wr_en    (de && capture_now && !fifo_full),
        .wr_data  ({pix_cnt, pixel}),
        .full     (fifo_full),
        .overflow (fifo_ovf),
        .rclk     (core_clk),
        .rrst     (rst_core),
        .rd_en    (fifo_rd),
        .rd_data  (fifo_data),
        .empty    (fifo_empty),
        .level    (fifo_level)
    );

    assign video_valid = !fifo_empty;
    assign video_pixel = fifo_data[WIDTH-1:0];
    assign video_count = fifo_data[WIDTH+2:WIDTH];
    assign level       = {{(32-(ADDR_W+1)){1'b0}}, fifo_level};

    // -------------------------------------------------------------------------
    // Pixel-domain frame detector
    // -------------------------------------------------------------------------
    logic vsync_d;
    logic frame_toggle;
    logic enable_pix_w1, enable_pix_w2;
    logic overflow_pix;

    always_ff @(posedge pix_clk or posedge rst_pix) begin
        if (rst_pix) begin
            enable_pix_w1 <= 1'b0;
            enable_pix_w2 <= 1'b0;
        end else begin
            enable_pix_w1 <= enable;
            enable_pix_w2 <= enable_pix_w1;
        end
    end

    always_ff @(posedge pix_clk or posedge rst_pix) begin
        if (rst_pix || !enable_pix_w2) begin
            vsync_d      <= 1'b1; // VGA VSYNC active-low; idle level is high
            de_d         <= 1'b0;
            pending      <= 1'b0;
            frame_toggle <= 1'b0;
            capture_en   <= 1'b0;
        end else begin
            vsync_d <= vsync;
            de_d    <= de;

            if (vsync != vsync_d)
                pending <= 1'b1;

            if (pending && de && !de_d) begin
                frame_toggle <= ~frame_toggle;
                pending      <= 1'b0;
                capture_en   <= 1'b1;
            end
        end
    end

    always_ff @(posedge pix_clk or posedge rst_pix) begin
        if (rst_pix)
            overflow_pix <= 1'b0;
        else if (!enable_pix_w2)
            overflow_pix <= 1'b0; // fresh status on the next video enable
        else if (de && capture_now && fifo_full)
            overflow_pix <= 1'b1;
    end

    // -------------------------------------------------------------------------
    // Cross-domain frame_start and overflow
    // -------------------------------------------------------------------------
    logic ft_w1, ft_w2, ft_w3;
    logic ovf_w1, ovf_w2;
    logic cap_c1, cap_c2;

    always_ff @(posedge core_clk or posedge rst_core) begin
        if (rst_core) begin
            ft_w1 <= 1'b0;
            ft_w2 <= 1'b0;
            ft_w3 <= 1'b0;
            ovf_w1 <= 1'b0;
            ovf_w2 <= 1'b0;
            cap_c1 <= 1'b0;
            cap_c2 <= 1'b0;
        end else begin
            ft_w1  <= frame_toggle;
            ft_w2  <= ft_w1;
            ft_w3  <= ft_w2;
            ovf_w1 <= overflow_pix;
            ovf_w2 <= ovf_w1;
            cap_c1 <= capture_en;
            cap_c2 <= cap_c1;
        end
    end

    assign frame_start = enable && cap_c2 && (ft_w2 ^ ft_w3);
    assign overflow    = ovf_w2;

    /* verilator lint_off UNUSEDSIGNAL */
    logic unused_hsync;
    assign unused_hsync = hsync;
    /* verilator lint_on UNUSEDSIGNAL */

endmodule
