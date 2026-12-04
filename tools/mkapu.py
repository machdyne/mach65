#!/usr/bin/env python3
# mach65 -- the NES sound unit's mixer as two tables, for the model
# (model/nes_apu_tab.h) and the gateware (rtl/nes/nes_apu_p.hex,
# rtl/nes/nes_apu_t.hex).
#
# The unit's two outputs are resistor ladders that load each other, so
# the sum is not linear. The two tables are the published
# approximation: one indexed by the two pulse channels' sum, one by
# 3 * triangle + 2 * noise + DMC. Scaled so that everything at its
# loudest is 65,535.
# Sources: NESDEV-APU (the mixer's formulas).
import sys
p = [0.0] + [95.52 / (8128.0 / n + 100) for n in range(1, 31)]
t = [0.0] + [163.67 / (24329.0 / n + 100) for n in range(1, 203)]
top = p[30] + t[202]
P = [round(v / top * 65535) for v in p]
T = [round(v / top * 65535) for v in t]
with open(sys.argv[1], "w") as f:
    f.write("/* made by tools/mkapu.py -- do not edit */\n")
    f.write("static const unsigned short apu_ptab[31] = {%s};\n" % ",".join(map(str, P)))
    f.write("static const unsigned short apu_ttab[203] = {%s};\n" % ",".join(map(str, T)))
open(sys.argv[2], "w").write("".join("%04x\n" % v for v in P + [0]))          # 32 words
open(sys.argv[3], "w").write("".join("%04x\n" % v for v in T + [0] * 53))     # 256 words
