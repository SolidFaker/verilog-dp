`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_scrambler_pkg
//   - DP 8b/10b 主链路加扰器公共函数
//   - 多项式 G(x) = x^16 + x^5 + x^4 + x^3 + 1
//   - 每 lane 独立 LFSR；SR 复位种子 FFFFh
//   - 依据 VESA DP 2.0 §3.1.6 / Appendix E
// -----------------------------------------------------------------------------
package dp_scrambler_pkg;

    localparam logic [15:0] DP_SCRAMBLER_SEED = 16'hFFFF;

    // LFSR 推进 8 个串行时钟（对应一个字节/符号）
    function automatic logic [15:0] dp_lfsr_advance8(input logic [15:0] lfsr);
        logic [15:0] n;
        n[0]  = lfsr[8];
        n[1]  = lfsr[9];
        n[2]  = lfsr[10];
        n[3]  = lfsr[11] ^ lfsr[8];
        n[4]  = lfsr[12] ^ lfsr[9]  ^ lfsr[8];
        n[5]  = lfsr[13] ^ lfsr[10] ^ lfsr[9]  ^ lfsr[8];
        n[6]  = lfsr[14] ^ lfsr[11] ^ lfsr[10] ^ lfsr[9];
        n[7]  = lfsr[15] ^ lfsr[12] ^ lfsr[11] ^ lfsr[10];
        n[8]  = lfsr[0]  ^ lfsr[13] ^ lfsr[12] ^ lfsr[11];
        n[9]  = lfsr[1]  ^ lfsr[14] ^ lfsr[13] ^ lfsr[12];
        n[10] = lfsr[2]  ^ lfsr[15] ^ lfsr[14] ^ lfsr[13];
        n[11] = lfsr[3]  ^ lfsr[15] ^ lfsr[14];
        n[12] = lfsr[4]  ^ lfsr[15];
        n[13] = lfsr[5];
        n[14] = lfsr[6];
        n[15] = lfsr[7];
        return n;
    endfunction

    // 数据字节加扰/解扰（同一个 XOR）
    function automatic logic [7:0] dp_scramble_byte(
        input logic [7:0] data,
        input logic [7:0] lfsr_hi   // lfsr[15:8]，bit0 = lfsr[8]
    );
        return data ^ {lfsr_hi[0], lfsr_hi[1], lfsr_hi[2], lfsr_hi[3],
                       lfsr_hi[4], lfsr_hi[5], lfsr_hi[6], lfsr_hi[7]};
    endfunction

endpackage
