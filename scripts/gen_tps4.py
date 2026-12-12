#!/usr/bin/env python3
"""Generate rtl/link/dp_tps_pkg.sv from the DP 2.0 TPS4 table text.

Input: text extracted from DP 2.0 section 3.5.1.2.1 (one 10-bit symbol per line).
The spec prints the symbols MSB-left with the LSB transmitted first; the RTL
convention is bit 0 = first transmitted bit, so each value is bit-reversed.
"""
import sys

def main() -> int:
    if len(sys.argv) != 3:
        print("usage: gen_tps4.py <tps4_text> <output.sv>", file=sys.stderr)
        return 2
    src, dst = sys.argv[1], sys.argv[2]
    syms = []
    with open(src, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            s = line.strip()
            if len(s) == 10 and set(s) <= {"0", "1"}:
                v = int(s, 2)
                r = int(f"{v:010b}"[::-1], 2)
                syms.append(r)
    if len(syms) != 252:
        print(f"expected 252 symbols, got {len(syms)}", file=sys.stderr)
        return 1
    with open(dst, "w", encoding="utf-8") as f:
        f.write("`timescale 1ns/1ps\n\n")
        f.write("// -----------------------------------------------------------------------------\n")
        f.write("// dp_tps_pkg\n")
        f.write("//   - DP 8b/10b 链路训练 TPS4（CP2520 Pattern 3）252 符号常量表\n")
        f.write("//   - 数值来自 DP 2.0 §3.5.1.2.1；已按 RTL 约定反转位序（bit0 先发送）\n")
        f.write("//   - 由 scripts/gen_tps4.py 从规范文本生成，仅作为协议测试图样\n")
        f.write("// -----------------------------------------------------------------------------\n")
        f.write("package dp_tps_pkg;\n\n")
        f.write("    localparam int unsigned DP_TPS4_LEN = 252;\n\n")
        f.write("    localparam logic [9:0] DP_TPS4_SYM [0:DP_TPS4_LEN-1] = '{\n")
        for i in range(0, len(syms), 6):
            chunk = syms[i:i+6]
            body = ", ".join(f"10'h{v:03X}" for v in chunk)
            f.write(f"        {body}" + ("," if i + 6 < len(syms) else "") + "\n")
        f.write("    };\n\n")
        f.write("endpackage\n")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
