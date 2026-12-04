#!/usr/bin/env python3
# mach65 -- a PPM (P6) as a PNG, optionally enlarged: ppm2png.py in.ppm out.png [scale]
import zlib, struct, sys
d = open(sys.argv[1], "rb").read()
parts = d.split(b"\n", 3)
w, h = map(int, parts[1].split()); px = parts[3]
s = int(sys.argv[3]) if len(sys.argv) > 3 else 1
rows = []
for y in range(h):
    row = px[y * w * 3:(y + 1) * w * 3]
    big = b"".join(row[x * 3:x * 3 + 3] * s for x in range(w))
    rows += [b"\x00" + big] * s
def ch(t, b): return struct.pack(">I", len(b)) + t + b + struct.pack(">I", zlib.crc32(t + b) & 0xffffffff)
open(sys.argv[2], "wb").write(b"\x89PNG\r\n\x1a\n" + ch(b"IHDR", struct.pack(">IIBBBBB", w * s, h * s, 8, 2, 0, 0, 0)) + ch(b"IDAT", zlib.compress(b"".join(rows))) + ch(b"IEND", b""))
