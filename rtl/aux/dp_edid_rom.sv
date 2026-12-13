`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_edid_rom
//   - 256 字节 EDID ROM 子集（前 128 字节为 EDID 1.3 基块，扩展数 0）
//   - 内容为工程自用的 1920x1080@60 EDID 模板，校验和有效
//   - 单字节组合读接口；I2C-over-AUX 目标由 dp_aux_slave 实现
// -----------------------------------------------------------------------------
module dp_edid_rom (
    input  logic [7:0] addr,
    input  logic [1:0] seg,
    output logic [7:0] data
);

    // I2C segment register (address 0x30) selects a 256-byte bank:
    //   seg 0: base block (0x00) + CEA-861 extension #1 (0x80)
    //   seg 1: DisplayID extension #2 (0x00)
    assign data = (seg == 2'd0) ? dp_edid_byte(addr)
                                : dp_edid_seg1_byte(addr);

    function automatic logic [7:0] dp_edid_seg1_byte(input logic [7:0] a);
        unique case (a)
            8'h00: dp_edid_seg1_byte = 8'h70; // DisplayID extension tag
            8'h01: dp_edid_seg1_byte = 8'h13; // DisplayID 1.3
            8'h02: dp_edid_seg1_byte = 8'h00;
            8'h7F: dp_edid_seg1_byte = 8'h7D; // segment-1 block checksum
            default: dp_edid_seg1_byte = 8'h00;
        endcase
    endfunction

    function automatic logic [7:0] dp_edid_byte(input logic [7:0] a);
        unique case (a)
            8'h00: dp_edid_byte = 8'h00;
            8'h01: dp_edid_byte = 8'hFF;
            8'h02: dp_edid_byte = 8'hFF;
            8'h03: dp_edid_byte = 8'hFF;
            8'h04: dp_edid_byte = 8'hFF;
            8'h05: dp_edid_byte = 8'hFF;
            8'h06: dp_edid_byte = 8'hFF;
            8'h07: dp_edid_byte = 8'h00;
            8'h08: dp_edid_byte = 8'h58;
            8'h09: dp_edid_byte = 8'hB3;
            8'h0A: dp_edid_byte = 8'h01;
            8'h0B: dp_edid_byte = 8'h00;
            8'h0C: dp_edid_byte = 8'h01;
            8'h0D: dp_edid_byte = 8'h00;
            8'h0E: dp_edid_byte = 8'h00;
            8'h0F: dp_edid_byte = 8'h00;
            8'h10: dp_edid_byte = 8'h01;
            8'h11: dp_edid_byte = 8'h22;
            8'h12: dp_edid_byte = 8'h01;
            8'h13: dp_edid_byte = 8'h03;
            8'h14: dp_edid_byte = 8'h80;
            8'h15: dp_edid_byte = 8'h34;
            8'h16: dp_edid_byte = 8'h20;
            8'h17: dp_edid_byte = 8'h78;
            8'h18: dp_edid_byte = 8'h0A;
            8'h19: dp_edid_byte = 8'h00;
            8'h1A: dp_edid_byte = 8'h00;
            8'h1B: dp_edid_byte = 8'h00;
            8'h1C: dp_edid_byte = 8'h00;
            8'h1D: dp_edid_byte = 8'h00;
            8'h1E: dp_edid_byte = 8'h00;
            8'h1F: dp_edid_byte = 8'h00;
            8'h20: dp_edid_byte = 8'h00;
            8'h21: dp_edid_byte = 8'h00;
            8'h22: dp_edid_byte = 8'h00;
            8'h23: dp_edid_byte = 8'h00;
            8'h24: dp_edid_byte = 8'h00;
            8'h25: dp_edid_byte = 8'h00;
            8'h26: dp_edid_byte = 8'h01;
            8'h27: dp_edid_byte = 8'h01;
            8'h28: dp_edid_byte = 8'h01;
            8'h29: dp_edid_byte = 8'h01;
            8'h2A: dp_edid_byte = 8'h01;
            8'h2B: dp_edid_byte = 8'h01;
            8'h2C: dp_edid_byte = 8'h01;
            8'h2D: dp_edid_byte = 8'h01;
            8'h2E: dp_edid_byte = 8'h01;
            8'h2F: dp_edid_byte = 8'h01;
            8'h30: dp_edid_byte = 8'h01;
            8'h31: dp_edid_byte = 8'h01;
            8'h32: dp_edid_byte = 8'h01;
            8'h33: dp_edid_byte = 8'h01;
            8'h34: dp_edid_byte = 8'h01;
            8'h35: dp_edid_byte = 8'h01;
            8'h36: dp_edid_byte = 8'h02;
            8'h37: dp_edid_byte = 8'h3A;
            8'h38: dp_edid_byte = 8'h80;
            8'h39: dp_edid_byte = 8'h18;
            8'h3A: dp_edid_byte = 8'h71;
            8'h3B: dp_edid_byte = 8'h38;
            8'h3C: dp_edid_byte = 8'h2D;
            8'h3D: dp_edid_byte = 8'h40;
            8'h3E: dp_edid_byte = 8'h58;
            8'h3F: dp_edid_byte = 8'h2C;
            8'h40: dp_edid_byte = 8'h45;
            8'h41: dp_edid_byte = 8'h00;
            8'h42: dp_edid_byte = 8'h00;
            8'h43: dp_edid_byte = 8'h00;
            8'h44: dp_edid_byte = 8'h00;
            8'h45: dp_edid_byte = 8'h00;
            8'h46: dp_edid_byte = 8'h00;
            8'h47: dp_edid_byte = 8'h1E;
            8'h48: dp_edid_byte = 8'h00;
            8'h49: dp_edid_byte = 8'h00;
            8'h4A: dp_edid_byte = 8'h00;
            8'h4B: dp_edid_byte = 8'hFC;
            8'h4C: dp_edid_byte = 8'h00;
            8'h4D: dp_edid_byte = 8'h44;
            8'h4E: dp_edid_byte = 8'h50;
            8'h4F: dp_edid_byte = 8'h20;
            8'h50: dp_edid_byte = 8'h46;
            8'h51: dp_edid_byte = 8'h50;
            8'h52: dp_edid_byte = 8'h47;
            8'h53: dp_edid_byte = 8'h41;
            8'h54: dp_edid_byte = 8'h20;
            8'h55: dp_edid_byte = 8'h4D;
            8'h56: dp_edid_byte = 8'h4F;
            8'h57: dp_edid_byte = 8'h4E;
            8'h58: dp_edid_byte = 8'h0A;
            8'h59: dp_edid_byte = 8'h00;
            8'h5A: dp_edid_byte = 8'h00;
            8'h5B: dp_edid_byte = 8'h00;
            8'h5C: dp_edid_byte = 8'h00;
            8'h5D: dp_edid_byte = 8'h00;
            8'h5E: dp_edid_byte = 8'h00;
            8'h5F: dp_edid_byte = 8'h00;
            8'h60: dp_edid_byte = 8'h00;
            8'h61: dp_edid_byte = 8'h00;
            8'h62: dp_edid_byte = 8'h00;
            8'h63: dp_edid_byte = 8'h00;
            8'h64: dp_edid_byte = 8'h00;
            8'h65: dp_edid_byte = 8'h00;
            8'h66: dp_edid_byte = 8'h00;
            8'h67: dp_edid_byte = 8'h00;
            8'h68: dp_edid_byte = 8'h00;
            8'h69: dp_edid_byte = 8'h00;
            8'h6A: dp_edid_byte = 8'h00;
            8'h6B: dp_edid_byte = 8'h00;
            8'h6C: dp_edid_byte = 8'h00;
            8'h6D: dp_edid_byte = 8'h00;
            8'h6E: dp_edid_byte = 8'h00;
            8'h6F: dp_edid_byte = 8'h00;
            8'h70: dp_edid_byte = 8'h00;
            8'h71: dp_edid_byte = 8'h00;
            8'h72: dp_edid_byte = 8'h00;
            8'h73: dp_edid_byte = 8'h00;
            8'h74: dp_edid_byte = 8'h00;
            8'h75: dp_edid_byte = 8'h00;
            8'h76: dp_edid_byte = 8'h00;
            8'h77: dp_edid_byte = 8'h00;
            8'h78: dp_edid_byte = 8'h00;
            8'h79: dp_edid_byte = 8'h00;
            8'h7A: dp_edid_byte = 8'h00;
            8'h7B: dp_edid_byte = 8'h00;
            8'h7C: dp_edid_byte = 8'h00;
            8'h7D: dp_edid_byte = 8'h00;
            8'h7E: dp_edid_byte = 8'h02; // two extension blocks
            8'h7F: dp_edid_byte = 8'hB7; // base-block checksum
            // ------------------------------------------------------------------
            // CEA-861 extension block (tag 0x02): revision 3, one video data
            // block advertising VIC 1/2/3, DTD offset 8, checksum 0xAA.
            // ------------------------------------------------------------------
            8'h80: dp_edid_byte = 8'h02;
            8'h81: dp_edid_byte = 8'h03;
            8'h82: dp_edid_byte = 8'h08;
            8'h83: dp_edid_byte = 8'h00;
            8'h84: dp_edid_byte = 8'h43; // video data block, 3 entries
            8'h85: dp_edid_byte = 8'h01;
            8'h86: dp_edid_byte = 8'h02;
            8'h87: dp_edid_byte = 8'h03;
            8'hFF: dp_edid_byte = 8'hAA; // extension-block checksum
            default: dp_edid_byte = 8'h00;
        endcase
    endfunction

endmodule
