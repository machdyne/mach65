#!/usr/bin/env python3
# mach65 -- a cartridge image as what a build with the cartridge in
# block RAM needs:  nes2cart.py image.nes outdir
# writes outdir/prg.hex, outdir/chr.hex and outdir/cart.vh (the
# cartridge's kind and sizes as `defines for boards/nes_test/top.v).
# Refuses what the machine has no logic for (docs/nes.md).
# Sources: NESDEV-INES.
import sys, os
d = open(sys.argv[1], "rb").read()
out = sys.argv[2]
def die(m): sys.exit("nes2cart: " + m)
if d[:4] != b"NES\x1a": die("not an iNES image")
mapper = (d[6] >> 4) | (d[7] & 0xf0)
# as model/nes.c reads it
if d[7] & 0x0c == 0x08:
    if d[8] or d[9]: die("an NES 2.0 header this does not read")
elif any(d[12:16]): mapper &= 0x0f
KNOWN = (0, 1, 2, 3, 4, 5, 7, 9, 10, 11, 13, 16, 18, 19, 21, 22, 23, 24, 25, 26, 32, 33, 34, 48, 64, 65, 66, 67,
         68, 69, 70, 71, 73, 75, 76, 78, 79, 80, 82, 85, 87, 88, 89, 93, 94, 95, 97, 113, 118, 119, 140, 146, 152,
         153, 154, 158, 159, 180, 184, 185, 206, 207, 210, 232)     # model/nes_cart.h's list
if mapper not in KNOWN: die("mapper %d: not there (model/nes_cart.h lists those that are)" % mapper)
if d[6] & 4: die("has a trainer")
if d[6] & 8: die("four name tables")
ps, cs = d[4] * 16384, d[5] * 8192
if ps == 0 or ps & (ps - 1) or cs & (cs - 1): die("sizes not powers of two")
if ps > 0x80000 or cs > 0x40000: die("too large")
if len(d) < 16 + ps + cs: die("file too short")
prg = d[16:16 + ps]; chr_ = d[16 + ps:16 + ps + cs]
os.makedirs(out, exist_ok=True)
open(out + "/prg.hex", "w").write("".join("%02x\n" % b for b in prg))
open(out + "/chr.hex", "w").write("".join("%02x\n" % b for b in (chr_ or b"\0")))
wram = 1 if (mapper in (1, 4) or d[6] & 2) else 0
open(out + "/cart.vh", "w").write(
    "// %s\n`define CART_MAPPER %d\n`define CART_MIRROR %d\n`define CART_PRG_AW %d\n`define CART_CHR_AW %d\n"
    "`define CART_WRAM %d\n`define CART_PRG_HEX \"%s/prg.hex\"\n`define CART_CHR_HEX \"%s/chr.hex\"\n"
    % (os.path.basename(sys.argv[1]), mapper, d[6] & 1, ps.bit_length() - 1, cs.bit_length() - 1 if cs else 0, wram, out, out))
print("nes2cart: mapper %d, %d KB program, %s, %s; block RAMs for the ROMs: %d"
      % (mapper, ps // 1024, "%d KB patterns" % (cs // 1024) if cs else "patterns in RAM",
         "memory at 6000h" if wram else "no memory at 6000h", (ps + cs + 2047) // 2048))
