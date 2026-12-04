#!/usr/bin/env python3
# mach65 -- \SYS\MACH65\PADS.CFG as text (shell/fw/settings.h gives the
# layout): one line a record,
#   vvvv:pppp machine m: A=xxxxxxxx B=... Select=... Start=... Up=... Down=... Left=... Right=...
# the inputs as hidpad.h's HIDIN_ bits. Exit status 1 if it is not such a file.
# Written apart from settings.c, to read what the firmware wrote.
# Sources: none but our own code.
import sys, struct
f = open(sys.argv[1], "rb").read()
if len(f) != 512 or f[:8] != b"M65PADS1" or f[8] > 12 or any(f[9:12]):
    print("padscfg: not a PADS.CFG"); sys.exit(1)
names = ["A", "B", "Select", "Start", "Up", "Down", "Left", "Right"]
for i in range(f[8]):
    r = f[12 + 40 * i: 52 + 40 * i]
    vid, pid, mach = struct.unpack_from("<HHB", r)
    ins = struct.unpack_from("<8I", r, 8)
    print("%04x:%04x machine %d: %s" % (vid, pid, mach, " ".join("%s=%08x" % (n, v) for n, v in zip(names, ins))))
if any(f[12 + 40 * f[8]:]):
    print("padscfg: bytes after the records"); sys.exit(1)
