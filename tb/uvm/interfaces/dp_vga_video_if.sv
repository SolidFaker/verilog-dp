`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_vga_video_if
//   Native VGA source in its own pixel clock domain.  PPC (pixels per clock)
//   is 1/2/4: each pix_clk carries up to PPC pixels, with pix_cnt giving the
//   number of valid pixels in this group (partial last group allowed).
//   The bus is fixed at 4 x 48 bits so the interface type is not parameterized.
// -----------------------------------------------------------------------------
interface dp_vga_video_if(input logic pix_clk);
    logic        rst;
    logic        hsync;
    logic        vsync;
    logic        de;
    logic [191:0] pixel;   // 4 pixels x 48 bit (low PPC*3*BPC bits used)
    logic [2:0]  pix_cnt;  // 1..PPC valid pixels in this group
endinterface
