`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_color_pkg
//   - DP 像素编码格式与 MSA MISC0 颜色字段辅助定义
//   - 像素打包分组参数：每个 lane 需要多少个像素才能凑成整字节
//   - 依据 DP 2.0 §2.2.4.3 / Table 2-96（MISC0[7:1] + MISC1[7:6]）
//
//   MISC0 位域（DP 1.2 Table 2-45 / DP 2.0 Table 2-96）：
//     [7:5] 颜色深度：000=6bpc, 001=8bpc, 010=10bpc, 011=12bpc, 100=16bpc
//     [4]   色度：0=BT.601, 1=BT.709（YCbCr 时有效）
//     [3]   0=legacy RGB/xvYCC, 1=CEA RGB/YCbCr/AdobeRGB/DCI-P3
//     [2:1] 00=RGB, 01=YCbCr 4:2:2, 10=YCbCr 4:4:4, 11=wide-gamut RGB
//     [0]   主视频时钟与链路时钟同步标志
// -----------------------------------------------------------------------------
package dp_color_pkg;

    typedef enum logic [1:0] {
        DP_COLOR_RGB      = 2'b00,
        DP_COLOR_YCBCR422 = 2'b01,
        DP_COLOR_YCBCR444 = 2'b10
    } dp_color_format_t;

    // 颜色深度编码（MISC0[7:5]）
    function automatic logic [2:0] color_depth_code(input int unsigned bpc);
        case (bpc)
            6:       return 3'b000;
            8:       return 3'b001;
            10:      return 3'b010;
            12:      return 3'b011;
            16:      return 3'b100;
            default: return 3'b001;
        endcase
    endfunction

    // 每个 lane 需要累积的像素数：使 pix_per_lane * 3 * bpc 为 8 的整数倍
    //   8bpc: 1, 10bpc: 4, 12bpc: 2, 16bpc: 1
    function automatic int unsigned pix_per_lane(input int unsigned bpc);
        case (bpc)
            8:       return 1;
            10:      return 4;
            12:      return 2;
            16:      return 1;
            default: return 1;
        endcase
    endfunction

    // 每个 lane 在一个打包分组中输出的字节数
    function automatic int unsigned bytes_per_lane(input int unsigned bpc);
        return pix_per_lane(bpc) * 3 * bpc / 8;
    endfunction

    // VSC SDP DB16：像素编码[7:4] + 色度[3:0]
    function automatic logic [7:0] vsc_db16(
        input dp_color_format_t format,
        input logic [3:0]       colorimetry
    );
        logic [3:0] enc;
        case (format)
            DP_COLOR_YCBCR444: enc = 4'h1;
            DP_COLOR_YCBCR422: enc = 4'h2;
            default:           enc = 4'h0;
        endcase
        return {enc, colorimetry};
    endfunction

    // VSC SDP DB17：动态范围[7] + 分量位深[3:1]（bit0 保留）
    function automatic logic [7:0] vsc_db17(
        input logic       cta_range,
        input logic [2:0] depth_code
    );
        return {cta_range, 3'b000, depth_code, 1'b0};
    endfunction

    // VSC SDP DB18：内容类型[2:0]
    function automatic logic [7:0] vsc_db18(input logic [2:0] content_type);
        return {5'b00000, content_type};
    endfunction

    // VSC SDP 32 字节负载：仅填 DB16..DB18，其余为 0
    function automatic logic [255:0] vsc_color_payload(
        input dp_color_format_t format,
        input logic [3:0]       colorimetry,
        input logic             cta_range,
        input logic [2:0]       depth_code,
        input logic [2:0]       content_type
    );
        logic [255:0] v;
        v            = 256'h0;
        v[16*8 +: 8] = vsc_db16(format, colorimetry);
        v[17*8 +: 8] = vsc_db17(cta_range, depth_code);
        v[18*8 +: 8] = vsc_db18(content_type);
        return v;
    endfunction

    // MISC0 组装（sync_clk 对应 bit0；RGB 时忽略 bt709）
    function automatic logic [7:0] misc0(
        input int unsigned        bpc,
        input dp_color_format_t   format,
        input logic               bt709,
        input logic               sync_clk
    );
        logic [7:0] v;
        v      = 8'h00;
        v[7:5] = color_depth_code(bpc);
        v[0]   = sync_clk;
        case (format)
            DP_COLOR_YCBCR444: begin
                v[4:1] = {bt709, 1'b1, 2'b10};
            end
            DP_COLOR_YCBCR422: begin
                v[4:1] = {bt709, 1'b1, 2'b01};
            end
            default: begin
                v[4:1] = 4'b0000; // legacy RGB
            end
        endcase
        return v;
    endfunction

endpackage
