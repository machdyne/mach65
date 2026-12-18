#!/usr/bin/env python3
# mach65 -- cartridge images for the mapper lockstep test: one for each
# mapper there is (model/nes_cart.h), all running the same program
# (roms/nes/mapstress/mapstress.s).
#
#   nesmaps.py program.bin outdir      writes outdir/mNNN[x].nes, and
#                                      prints their names
#
# Every 8 KB bank of the program ROM is the program, with the bank's
# number in its first sixteen bytes. Every 1 KB of the patterns is
# different from every other: the picture shows which bank is where.
#
# Sources: NESDEV-INES (the header, NES 2.0's submapper).

import os, sys

# name, mapper, submapper, program KB, pattern KB (0: 8 KB of RAM), header bits 6
# (1 vertical, 2 battery, 8 the "four screens" bit mapper 78 uses for its variant)
IMAGES = [
    ("m005", 5, 0, 512, 256, 0), ("m005a", 5, 0, 256, 128, 2), ("m013", 13, 0, 32, 0, 0),
    ("m068", 68, 0, 256, 256, 0), ("m119", 119, 0, 128, 64, 0),
    ("m009", 9, 0, 128, 128, 0), ("m010", 10, 0, 256, 128, 0),
    ("m011", 11, 0, 128, 128, 0), ("m016", 16, 0, 256, 256, 0), ("m016a", 16, 4, 256, 256, 0),
    ("m016b", 16, 5, 256, 256, 1), ("m018", 18, 0, 512, 256, 0), ("m019", 19, 0, 512, 256, 0),
    ("m021", 21, 0, 256, 256, 0), ("m022", 22, 0, 256, 256, 0), ("m023", 23, 0, 256, 256, 0),
    ("m024", 24, 0, 256, 256, 0), ("m025", 25, 0, 256, 256, 0), ("m026", 26, 0, 256, 256, 0),
    ("m032", 32, 0, 256, 256, 0), ("m032a", 32, 1, 256, 256, 0), ("m033", 33, 0, 512, 256, 0),
    ("m034", 34, 0, 128, 64, 0), ("m034b", 34, 0, 512, 0, 1), ("m048", 48, 0, 512, 256, 0),
    ("m064", 64, 0, 256, 256, 0), ("m065", 65, 0, 256, 256, 0), ("m066", 66, 0, 128, 32, 1),
    ("m067", 67, 0, 256, 128, 0), ("m069", 69, 0, 256, 256, 0), ("m070", 70, 0, 256, 128, 1),
    ("m071", 71, 0, 256, 0, 0), ("m073", 73, 0, 128, 0, 0), ("m075", 75, 0, 128, 128, 0),
    ("m076", 76, 0, 128, 128, 0), ("m078", 78, 0, 128, 128, 0), ("m078a", 78, 0, 128, 128, 8),
    ("m079", 79, 0, 64, 64, 1), ("m080", 80, 0, 256, 256, 0), ("m082", 82, 0, 256, 256, 0),
    ("m085", 85, 0, 512, 256, 0), ("m087", 87, 0, 32, 32, 1), ("m088", 88, 0, 128, 128, 0),
    ("m089", 89, 0, 128, 128, 0), ("m093", 93, 0, 128, 0, 1), ("m094", 94, 0, 128, 0, 1),
    ("m095", 95, 0, 128, 32, 0), ("m097", 97, 0, 256, 0, 0), ("m113", 113, 0, 256, 128, 0),
    ("m118", 118, 0, 512, 128, 0), ("m140", 140, 0, 128, 128, 1), ("m146", 146, 0, 64, 64, 0),
    ("m152", 152, 0, 128, 128, 0), ("m153", 153, 0, 512, 0, 2), ("m154", 154, 0, 128, 128, 0),
    ("m158", 158, 0, 256, 128, 0), ("m159", 159, 0, 256, 256, 0), ("m180", 180, 0, 128, 0, 0),
    ("m184", 184, 0, 32, 32, 0), ("m185", 185, 0, 32, 16, 1), ("m185a", 185, 5, 32, 16, 1),
    ("m206", 206, 0, 128, 64, 1), ("m207", 207, 0, 256, 128, 0), ("m210", 210, 0, 512, 256, 0),
    ("m210a", 210, 0, 512, 256, 3), ("m232", 232, 0, 256, 0, 1),
]


def image(prog, mapper, sub, prg_kb, chr_kb, flags):
    nes2 = sub != 0
    h = bytearray(16)
    h[0:4] = b"NES\x1a"
    h[4] = prg_kb // 16
    h[5] = chr_kb // 8
    h[6] = ((mapper & 15) << 4) | flags
    h[7] = (mapper & 0xf0) | (0x08 if nes2 else 0)
    if nes2:
        h[8] = sub << 4
    prg = bytearray()
    for b in range(prg_kb // 8):
        bank = bytearray(prog)
        bank[0:16] = bytes([b] * 16)
        prg += bank
    chr_ = bytearray()
    for b in range(chr_kb):
        chr_ += bytes(((b * 37) ^ (i * 11) ^ ((i >> 4) * 5) ^ (b >> 3)) & 0xff for i in range(1024))
    return bytes(h) + bytes(prg) + bytes(chr_)


def main(progfile, out):
    prog = open(progfile, "rb").read()
    assert len(prog) == 8192
    os.makedirs(out, exist_ok=True)
    for name, m, sub, p, c, f in IMAGES:
        path = os.path.join(out, name + ".nes")
        open(path, "wb").write(image(prog, m, sub, p, c, f))
        print(path)


if __name__ == "__main__":
    main(*sys.argv[1:3])
