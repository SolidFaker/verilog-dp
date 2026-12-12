`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_axis_video_if
//   AXI4-Stream video interface (tuser=SOF, tlast=EOL).
//   The data width is fixed at 48 bits to carry up to 16bpc RGB; the DUT
//   connects only the low 3*BPC bits.
// -----------------------------------------------------------------------------
interface dp_axis_video_if(input logic clk);
    logic        rst;
    logic        tvalid;
    logic        tready;
    logic [47:0] tdata;
    logic        tuser;
    logic        tlast;
endinterface
