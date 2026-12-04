#!/usr/bin/env python3
# mach65 -- a cartridge image without a mapper as two hex files for
# block RAM: nes2hex.py image.nes prg.hex chr.hex
# Sources: NESDEV-INES.
import sys
d = open(sys.argv[1], "rb").read()
assert d[:4] == b"NES\x1a" and d[6] >> 4 == 0, "not a cartridge without a mapper"
prg = d[16:16 + d[4] * 16384]; chr_ = d[16 + len(prg):16 + len(prg) + d[5] * 8192]
open(sys.argv[2], "w").write("".join("%02x\n" % b for b in prg))
open(sys.argv[3], "w").write("".join("%02x\n" % b for b in chr_))
