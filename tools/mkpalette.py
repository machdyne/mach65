#!/usr/bin/env python3
# mach65 -- the NES's colours as a monitor's red, green and blue.
#
#   mkpalette.py out.hex        512 lines of rrggbb: colour (6 bits) + emphasis (3 bits) * 64
#                               and out_hi.hex, out_lo.hex: the same in two halves of 12 bits,
#                               for the display's two ROMs (shell/rtl/sh_video.v says why two)
#
# A NES makes no red, green and blue: each colour is a square wave on
# the composite signal, one of twelve phases and four pairs of levels,
# and a television decodes it. This does the same sum: the signal's
# twelve samples of a colour period, the luminance as their mean, the
# two colour differences by multiplying with the subcarrier, then the
# NTSC matrix. No table is copied from an emulator.
#
# Sources: NESDEV-NTSC (the levels in volts, which phases a hue and an
# emphasis bit cover, the attenuation), NTSC-YIQ (the decoding matrix).
import math, sys

LO = [0.350, 0.518, 0.962, 1.550]
HI = [1.094, 1.506, 1.962, 1.962]
BLACK, WHITE = 0.518, 1.962
ATT = 0.746
HUE_OFFSET = 4.0        # samples; puts the burst (hue 8) where a decoder expects it

def colour(c, e):
    lvl, hue = c >> 4, c & 15
    y = i = q = 0.0
    for p in range(12):
        def inphase(h): return (h + p) % 12 < 6
        if hue == 0: v = HI[lvl]
        elif hue == 13: v = LO[lvl]
        elif hue > 13: v = BLACK
        else: v = HI[lvl] if inphase(hue) else LO[lvl]
        if hue < 14 and ((e & 1 and inphase(0)) or (e & 2 and inphase(4)) or (e & 4 and inphase(8))):
            v = BLACK + (v - BLACK) * ATT if v > BLACK else v * ATT + BLACK * (1 - ATT)
        v = (v - BLACK) / (WHITE - BLACK)
        y += v / 12
        i += v * math.cos(math.pi * (p + HUE_OFFSET) / 6) / 6
        q += v * math.sin(math.pi * (p + HUE_OFFSET) / 6) / 6
    r = y + 0.956 * i + 0.621 * q
    g = y - 0.272 * i - 0.647 * q
    b = y - 1.106 * i + 1.703 * q
    return tuple(max(0, min(255, round(255 * t))) for t in (r, g, b))

if __name__ == "__main__":
    base = sys.argv[1][:-4] if sys.argv[1].endswith(".hex") else sys.argv[1]
    with open(sys.argv[1], "w") as f, open(base + "_hi.hex", "w") as fh, open(base + "_lo.hex", "w") as fl:
        for n in range(512):
            v = "%02x%02x%02x" % colour(n & 63, n >> 6)
            f.write(v + "\n"); fh.write(v[:3] + "\n"); fl.write(v[3:] + "\n")
    if len(sys.argv) > 2:
        for c in (0x00, 0x0f, 0x30, 0x12, 0x16, 0x1a, 0x27, 0x28, 0x2c, 0x14):
            print("%02x" % c, colour(c, 0))
