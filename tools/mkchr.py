#!/usr/bin/env python3
# mach65 -- the pattern table of our NES test cartridge: 256 tiles of
# 8 x 8 dots, two bits a dot.
#
#   mkchr.py roms/common/font8x8.mem out.chr
#
# Tiles 20h-7Fh are the font (ASCII, colour 1). The others are drawn
# here by rule. Nothing is taken from any game.
# Sources: NESDEV-PPU (the pattern table's layout: eight bytes of
# plane 0, then eight of plane 1, the leftmost dot in bit 7).
import sys

def tile(rows):
    """rows: 8 strings or lists of 8 colour numbers 0-3"""
    p0 = bytes(sum(((int(c) & 1) << (7 - i)) for i, c in enumerate(r)) for r in rows)
    p1 = bytes(sum(((int(c) >> 1) << (7 - i)) for i, c in enumerate(r)) for r in rows)
    return p0 + p1

def main(font, out):
    bits = [l.split() for l in open(font) if l.strip()]
    assert len(bits) >= 96 * 8       # 20h upwards; we use 20h-7Fh
    tiles = [tile(["0" * 8] * 8)] * 256
    for g in range(96):
        tiles[0x20 + g] = tile(["".join(bits[g * 8 + y]) for y in range(8)])
    tiles[0x01] = tile(["1" * 8] * 8)
    tiles[0x02] = tile(["2" * 8] * 8)
    tiles[0x03] = tile(["3" * 8] * 8)
    tiles[0x04] = tile([("11112222" if y < 4 else "22221111") for y in range(8)])          # checks
    tiles[0x05] = tile(["".join("123"[((x + y) // 2) % 3] for x in range(8)) for y in range(8)])  # stripes
    tiles[0x06] = tile(["10203010"] * 8)                                                    # thin bars
    tiles[0x07] = tile([("3" * 8 if y in (3, 4) else "1" * 8) for y in range(8)])           # the dividing line
    ball = ["00122100", "01233210", "12333321", "23333332", "23333332", "12333321", "01233210", "00122100"]
    tiles[0x08] = tile(ball)
    tiles[0x09] = tile(["11111111", "10000001", "10222201", "10233201", "10233201", "10222201", "10000001", "11111111"])
    # a ramp: 1 px columns, used to see scrolling a dot at a time
    tiles[0x0a] = tile(["01230123"] * 8)
    tiles[0x0b] = tile(["".join("1" if (x + y) % 2 == 0 else "0" for x in range(8)) for y in range(8)])  # 1 px checks
    open(out, "wb").write(b"".join(tiles))

if __name__ == "__main__": main(sys.argv[1], sys.argv[2])
