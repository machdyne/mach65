#!/usr/bin/env python3
# mach65 -- the 2600's colours (NTSC) as a monitor's red, green and blue.
#
#   mka26pal.py out.hex     512 lines of rrggbb for the display's 9-bit pixel (rtl/a2600/a2600.v):
#                           0 to 255 the colour register's value (bit 0 not wired: odd = even),
#                           256 to 511 the blank, black; and out_hi.hex, out_lo.hex: the same in
#                           two halves of 12 bits (shell/rtl/sh_video.v says why two);
#                           and out.txt: the 128 colours as "rr gg bb", for the test benches
#
# The TIA puts out luminance on three pins and the colour as a phase
# of the colour carrier, hue 1 at the burst's phase and each further
# hue one delay stage later. The conversion is Eric Ball's, from the
# console's schematics and the NTSC standard, as the fact sheet gives
# it: Y = L / 7, a carrier of the burst's amplitude, the hue's angle
# 180 degrees less (H - 1) steps, the YUV matrix, clipped. The step is
# 360/14 degrees, so that hue 15 meets hue 1 again, which is how a
# console's delay is set in service; 24 degrees is the design figure.
# No table is copied from an emulator.
#
# Sources: A26-FACTS tia.md 19.1 to 19.4 (from SPG, BALL-2003,
# the field service manual).
import math, sys

STEP = 360.0 / 14
S = (20 / 92.5) / 0.63

def rgb(c):
    h, l = c >> 4, (c >> 1) & 7
    y = l / 7
    if h == 0:
        u = v = 0.0
    else:
        th = math.radians(180 - (h - 1) * STEP)
        u, v = S * math.cos(th), S * math.sin(th)
    r = y + 1.140 * v
    g = y - 0.3947 * u - 0.5808 * v
    b = y + 2.033 * u
    return tuple(max(0, min(255, round(255 * max(0.0, min(1.0, x))))) for x in (r, g, b))

out = sys.argv[1]
base = out[:-4] if out.endswith(".hex") else out
with open(out, "w") as f, open(base + "_hi.hex", "w") as fh, open(base + "_lo.hex", "w") as fl, open(base + ".txt", "w") as ft:
    for i in range(512):
        r, g, b = rgb(i & 0xfe) if i < 256 else (0, 0, 0)
        v = "%02x%02x%02x" % (r, g, b)
        f.write(v + "\n"); fh.write(v[:3] + "\n"); fl.write(v[3:] + "\n")
    for i in range(128):
        ft.write("%02x %02x %02x\n" % rgb(2 * i))
