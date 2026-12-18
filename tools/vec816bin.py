#!/usr/bin/env python3
# mach65 -- pack one opcode's 65816 single-step tests (JSON) into the
# small binary file the C and gateware harnesses read.
#
#   vec816bin.py in.json out.bin
#
# The file: u32 count, then each test:
#   initial and final registers: pc(2) s(2) p a(2) x(2) y(2) dbr d(2) pbr e
#   initial memory, final memory: u16 count, then addr(3) value each
#   bus cycles: u16 count, then addr(3) value flags(2) each; flags bit 0
#   VDA, 1 VPA, 2 VPB, 3 read, 4 E, 5 M, 6 X, 7 MLB, 8 no value, 9 no
#   address (the processor stopped, after WAI or STP)
# Little-endian throughout.
# Sources: SST-816 (the format, its README).
import json, struct, sys

def regs(r):
    return struct.pack("<HHBHHHBHBB", r["pc"], r["s"], r["p"], r["a"], r["x"], r["y"],
                       r["dbr"], r["d"], r["pbr"], r["e"])

def a24(a):
    a = a or 0
    return struct.pack("<HB", a & 0xffff, (a >> 16) & 0xff)

def flags(s, v, a=0):
    f = 0 if a is not None else 1 << 9
    for i, ch in enumerate("dpvremxl"):
        if i == 3:
            f |= (s[i] == "r") << 3
        elif s[i] != "-":
            f |= 1 << i
    if v is None:
        f |= 1 << 8
    return f

def main(src, dst):
    out = bytearray()
    tests = json.load(open(src))
    out += struct.pack("<I", len(tests))
    for t in tests:
        out += regs(t["initial"]) + regs(t["final"])
        for lst in (t["initial"]["ram"], t["final"]["ram"]):
            out += struct.pack("<H", len(lst))
            for a, v in lst:
                out += a24(a) + struct.pack("<B", v)
        out += struct.pack("<H", len(t["cycles"]))
        for a, v, s in t["cycles"]:
            out += a24(a) + struct.pack("<BH", 0 if v is None else v, flags(s, v, a))
    open(dst, "wb").write(out)

if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
