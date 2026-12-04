#!/usr/bin/env python3
# mach65 -- the 2600 stress program's images, one a board: from its 4 KB
# build, banked images whose banks are the same code, each with its own
# byte at $1E00 (which the program shows), its own bytes on the hotspots
# (so that FA's D0 gate sees both values), and the first 256 bytes of
# each bank as the board wants them: one repeated byte where it is to
# be read as a Superchip, a pattern where not.
#
#   a26stress.py stress-4k.bin outdir [stress-4khi.bin]
#       makes f8 f6 f4 f8sc f6sc f4sc fa f0 (.a26); with the build whose code is at
#       $FC00, also e0, e7, 3f and 3f32: their switched parts hold a pattern of
#       their own (each slice its own), the part they never switch the code.
#
# Sources: A26-FACTS cartridge.md (2 the boards, 9 the Superchip's
# filler rule).
import sys, os

src = open(sys.argv[1], "rb").read()
assert len(src) == 4096
out = sys.argv[2]
os.makedirs(out, exist_ok=True)

def bank(n, sc):
    b = bytearray(src)
    for i in range(256):
        b[i] = 0x00 if sc else (i * 7 + n * 13 + 1) & 0xff
    b[0xE00] = (0x10 * (n + 1) + 6) & 0xff
    for i, a in enumerate(range(0xFF4, 0xFFA)):
        b[a] = (n * 5 + i * 3) & 0xff
    return bytes(b)

for name, banks, sc in [("f8", 2, 0), ("f6", 4, 0), ("f4", 8, 0), ("f8sc", 2, 1), ("f6sc", 4, 1), ("f4sc", 8, 1), ("fa", 3, 0), ("f0", 16, 0)]:
    img = b"".join(bank(n, sc) for n in range(banks))
    open(os.path.join(out, "stress-%s.a26" % name), "wb").write(img)

if len(sys.argv) > 3:
    hi = open(sys.argv[3], "rb").read()
    assert len(hi) == 4096
    def pattern(n, size):
        return bytes(((i * 11 + n * 37 + (i >> 8) * 3 + 5) & 0xff) for i in range(size))
    def slices(size, total, n_fixed_tail):
        """the image: slices of `size` with patterns, the last `n_fixed_tail` bytes the hi build's end"""
        img = bytearray(b"".join(pattern(n, size) for n in range(total // size)))
        img[total - n_fixed_tail:] = hi[4096 - n_fixed_tail:]
        return bytes(img)
    open(os.path.join(out, "stress-e0.a26"), "wb").write(slices(1024, 8192, 1024))
    open(os.path.join(out, "stress-e7.a26"), "wb").write(slices(2048, 16384, 2048))
    open(os.path.join(out, "stress-3f.a26"), "wb").write(slices(2048, 8192, 2048))
    open(os.path.join(out, "stress-3f32.a26"), "wb").write(slices(2048, 32768, 2048))
