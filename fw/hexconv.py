#!/usr/bin/env python3
"""Convert objcopy -O verilog output into a $readmemh file for rom_wb.

Input:  @wordaddr blocks (word addr = byte_addr/4, absolute), 32-bit words.
Output: word addresses relative to ROM base (0x60000000 -> 0), no CRs.
"""
import sys

ROM_BASE = 0x60000000

src = sys.argv[1] if len(sys.argv) > 1 else "test.hex"
dst = sys.argv[2] if len(sys.argv) > 2 else "rom.hex"

out = []
for line in open(src).read().replace("\r", "").splitlines():
    line = line.strip()
    if not line:
        continue
    if line.startswith("@"):
        out.append("@%x" % (int(line[1:], 16) - (ROM_BASE >> 2)))
    else:
        out.append(line.upper())

with open(dst, "w") as f:
    f.write("\n".join(out) + "\n")
