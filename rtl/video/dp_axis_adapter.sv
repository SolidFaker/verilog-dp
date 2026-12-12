`timescale 1ns/1ps



// -----------------------------------------------------------------------------
// dp_axis_video_out
//   - Native pixel-group stream -> AXI4-Stream video master
//   - Each input group contains 1..LANES pixels; they are serialised with
//     tvalid/tready backpressure
//   - tuser = SOF (x=0, y=0, first pixel), tlast = EOL (x == H_ACTIVE-1)
// -----------------------------------------------------------------------------
module dp_axis_video_out #(
    parameter int unsigned WIDTH = 24,
    parameter int unsigned LANES = 4
) (
    input  logic                     clk,
    input  logic                     rst,

    input  logic [LANES*WIDTH-1:0]   vid_data,
    input  logic [2:0]               vid_count,
    input  logic                     vid_valid,
    output logic                     vid_ready,
    input  logic [15:0]              h_width,
    input  logic [15:0]              v_height,

    output logic                     m_axis_tvalid,
    input  logic                     m_axis_tready,
    output logic [WIDTH-1:0]         m_axis_tdata,
    output logic                     m_axis_tuser,
    output logic                     m_axis_tlast
);

    logic [LANES*WIDTH-1:0] grp_data;
    logic [2:0]             grp_count;
    logic [15:0]            out_x;
    logic [15:0]            out_y;
    logic [1:0]             idx;
    logic                   busy;
    logic                   last_pixel;

    assign last_pixel   = (idx == (grp_count - 3'd1));
    assign vid_ready    = !busy || (busy && m_axis_tready && last_pixel);
    assign m_axis_tvalid = busy;
    assign m_axis_tdata  = grp_data[idx*WIDTH +: WIDTH];
    assign m_axis_tuser  = busy && (out_x == 16'd0) && (out_y == 16'd0);
    assign m_axis_tlast  = busy && (out_x == (h_width - 16'd1));

    always_ff @(posedge clk) begin
        if (rst) begin
            grp_data  <= '0;
            grp_count <= 3'd0;
            out_x     <= 16'd0;
            out_y     <= 16'd0;
            idx       <= 2'd0;
            busy      <= 1'b0;
        end else begin
            // Every accepted output beat advances the raster; this must happen
            // even when the next group is accepted in the same cycle.
            if (busy && m_axis_tready) begin
                if (out_x == (h_width - 16'd1)) begin
                    out_x <= 16'd0;
                    if (out_y == (v_height - 16'd1)) out_y <= 16'd0;
                    else                            out_y <= out_y + 16'd1;
                end else begin
                    out_x <= out_x + 16'd1;
                end
            end

            if (vid_valid && vid_ready && (vid_count != 3'd0)) begin
                grp_data  <= vid_data;
                grp_count <= vid_count;
                idx       <= 2'd0;
                busy      <= 1'b1;
            end else if (busy && m_axis_tready) begin
                if (last_pixel) begin
                    busy <= 1'b0;
                    idx  <= 2'd0;
                end else begin
                    idx <= idx + 2'd1;
                end
            end
        end
    end

endmodule
