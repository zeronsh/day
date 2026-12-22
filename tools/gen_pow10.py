#!/usr/bin/env python3
import os
LO, HI = -342, 324
rows = []
for q in range(LO, HI + 1):
    if q >= 0:
        n = 10 ** q
        s = n.bit_length() - 128
        g = n >> s if s > 0 else n << -s
    else:
        d = 10 ** -q
        s = 127 + d.bit_length()
        g = (1 << s) // d
        if g >= 1 << 128:
            g = (1 << (s - 1)) // d
    assert 1 << 127 <= g < 1 << 128
    rows.append("\t{0x%016x, 0x%016x}," % (g >> 64, g & (1 << 64) - 1))
out = os.path.join(os.path.dirname(__file__), "..", "src", "number_table.odin")
with open(out, "w") as f:
    f.write("package day\n\nPOW10_MIN :: %d\nPOW10_MAX :: %d\n\n" % (LO, HI))
    f.write("@(rodata, private) POW10 := [POW10_MAX - POW10_MIN + 1][2]u64{\n" + "\n".join(rows) + "\n}\n")
