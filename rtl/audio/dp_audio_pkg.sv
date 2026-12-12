`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_audio_pkg
//   - DP 音频 SDP 基础：RS(15,13)/GF(16) ECC 与 IEC60958-like 子帧
//   - ECC 生成多项式：G(x) = x^2 + a^4*x + a，GF(16) 本原多项式 x^4+x+1
//   - 子帧位域：{SP, R, PR[1:0], P, C, U, V, sample[23:0]}
//     与 DP 2.0 Table 2-52 / DP 1.2 Table 2-52 一致
// -----------------------------------------------------------------------------
package dp_audio_pkg;

    // GF(16) 乘 alpha（a^1）
    function automatic logic [3:0] gf_alpha(input logic [3:0] a);
        return {a[2], a[1], a[0] ^ a[3], a[3]};
    endfunction

    // GF(16) 乘 alpha^4
    function automatic logic [3:0] gf_alpha4(input logic [3:0] a);
        return {a[2] ^ a[3], a[1] ^ a[2], a[0] ^ a[1] ^ a[3], a[0] ^ a[3]};
    endfunction

    // 1 字节（2 个数据 nibble）的 ECC：低 nibble 先处理
    function automatic logic [7:0] ecc_byte(input logic [7:0] data);
        logic [3:0] r0, r1, fb;
        r0 = 4'h0;
        r1 = 4'h0;
        for (int unsigned i = 0; i < 2; i++) begin
            fb = data[i*4 +: 4] ^ r1;
            r1 = r0 ^ gf_alpha4(fb);
            r0 = gf_alpha(fb);
        end
        return {r1, r0};
    endfunction

    // 4 字节（8 个数据 nibble）的 ECC：byte0 低 nibble 起逐 nibble 处理
    function automatic logic [7:0] ecc_word(input logic [31:0] data);
        logic [3:0] r0, r1, fb;
        r0 = 4'h0;
        r1 = 4'h0;
        for (int unsigned i = 0; i < 8; i++) begin
            fb = data[i*4 +: 4] ^ r1;
            r1 = r0 ^ gf_alpha4(fb);
            r0 = gf_alpha(fb);
        end
        return {r1, r0};
    endfunction

    // CTA Audio InfoFrame 32 字节负载（DB0..DB27 为 CTA payload，DB28..31 零填充）
    //   DB0: CT[7:4], SS[3:2], SF[1:0]
    //   DB1: CC[7:5]，其余保留
    //   DB2: CA[7:0]
    //   DB3: LSV[7:4], DM_INH[3]，其余保留
    // 说明：字段布局按 CTA-861 Audio InfoFrame 常用定义；正式合规前用 CTA-861-G 复核。
    function automatic logic [255:0] audio_infoframe_payload(
        input logic [3:0] ct,
        input logic [1:0] ss,
        input logic [1:0] sf,
        input logic [2:0] cc,
        input logic [7:0] ca,
        input logic [3:0] lsv,
        input logic       dm_inh
    );
        logic [255:0] v;
        v          = 256'h0;
        v[7:0]     = {ct, ss, sf};
        v[15:8]    = {cc, 5'b00000};
        v[23:16]   = ca;
        v[31:24]   = {lsv, dm_inh, 3'b000};
        return v;
    endfunction

    // IEC60958-like 32-bit 子帧；P 为偶校验位（含 P 在内 32 bit 异或为 0）
    function automatic logic [31:0] iec60958_word(
        input logic [23:0] sample,
        input logic [1:0]  preamble,
        input logic        validity,
        input logic        user,
        input logic        channel_status,
        input logic        sample_present
    );
        logic [30:0] body;
        logic        parity;
        body   = {sample_present, 1'b0, preamble,
                  channel_status, user, validity, sample};
        parity = ^body;
        return {sample_present, 1'b0, preamble, parity,
                channel_status, user, validity, sample};
    endfunction

endpackage
