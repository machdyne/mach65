#!/usr/bin/env python3
# mach65 -- the tiles of our SNES test cartridge.
#
#   mksnesfont.py roms/common/font8x8.mem bg.bin obj.bin
#
# bg.bin: 128 background tiles of two bits a dot (16 bytes each): 20h-7Fh
# the font (ASCII, colour 1), and a few drawn here by rule below 20h.
# obj.bin: 16 sprite tiles of four bits a dot (32 bytes each): a ball,
# a ring, and four quarters of a 16x16 face. Nothing is taken from any
# game.
# Sources: SNESDEV (tile formats: a two-bit tile is eight rows of two
# bytes, plane 0 then plane 1; a four-bit tile is that, then the same
# for planes 2 and 3; the leftmost dot in bit 7).
import sys

def tile(rows, bpp):
    out = bytearray()
    for pl in range(0, bpp, 2):
        for r in rows:
            for p in (pl, pl + 1):
                out.append(sum((((int(c, 16) >> p) & 1) << (7 - i)) for i, c in enumerate(r)))
    return bytes(out)

def main(font, bgout, objout):
    bits = [l.split() for l in open(font) if l.strip()]
    tiles = [tile(["0" * 8] * 8, 2)] * 128
    for g in range(96):
        tiles[0x20 + g] = tile(["".join(bits[g * 8 + y]) for y in range(8)], 2)
    tiles[0x01] = tile(["1" * 8] * 8, 2)
    tiles[0x02] = tile(["2" * 8] * 8, 2)
    tiles[0x03] = tile(["3" * 8] * 8, 2)
    tiles[0x04] = tile([("11112222" if y < 4 else "22221111") for y in range(8)], 2)
    tiles[0x05] = tile(["".join("123"[((x + y) // 2) % 3] for x in range(8)) for y in range(8)], 2)
    tiles[0x06] = tile(["01230123"] * 8, 2)
    tiles[0x07] = tile([("3" * 8 if y in (3, 4) else "0" * 8) for y in range(8)], 2)
    open(bgout, "wb").write(b"".join(tiles))

    ball = ["00122100", "01233210", "12344321", "23455432", "23455432", "12344321", "01233210", "00122100"]
    ring = ["00777700", "07000070", "70000007", "70000007", "70000007", "70000007", "07000070", "00777700"]
    face = ["0000088888800000", "0008899999988000", "0089999999999800", "089999999999998",
            "089aa9999aa99980", "89aaaa99aaaa9998", "89aaaa99aaaa9998", "899aa9999aa99998",
            "8999999999999998", "8999999999999998", "89b999999999b998", "089b99999999b980",
            "0899bbbbbbbb9980", "0089999999999800", "0008899999988000", "0000088888800000"]
    face = [r.ljust(16, "0") for r in face]
    obj = [tile(["0" * 8] * 8, 4)] * 32
    obj[0] = tile(ball, 4)
    obj[1] = tile(ring, 4)
    # a 16x16 sprite: tiles n, n+1 on its top row, n+16, n+17 below
    obj[2] = tile([r[:8] for r in face[:8]], 4)
    obj[3] = tile([r[8:] for r in face[:8]], 4)
    obj[18] = tile([r[:8] for r in face[8:]], 4)
    obj[19] = tile([r[8:] for r in face[8:]], 4)
    open(objout, "wb").write(b"".join(obj))

if __name__ == "__main__":
    main(*sys.argv[1:4])
