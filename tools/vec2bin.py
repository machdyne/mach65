#!/usr/bin/env python3
# mach65 -- pack one opcode's single-step tests (JSON) into the small
# binary file the C and gateware harnesses read.
#
#   vec2bin.py in.json out.bin
#
# A test is: initial pc(2) s a x y p, final pc(2) s a x y p, then three
# counted lists: initial memory (addr(2) value), final memory, and the
# bus cycles (addr(2) value, 1 = write).
# Sources: SST-65 (the format, its README).
import json, struct, sys
def regs(r): return struct.pack("<HBBBBB", r["pc"], r["s"], r["a"], r["x"], r["y"], r["p"])
def main(src, dst):
    out = bytearray()
    tests = json.load(open(src))
    out += struct.pack("<I", len(tests))
    for t in tests:
        out += regs(t["initial"]) + regs(t["final"])
        for lst in (t["initial"]["ram"], t["final"]["ram"]):
            out += struct.pack("<B", len(lst))
            for a, v in lst: out += struct.pack("<HB", a, v)
        out += struct.pack("<B", len(t["cycles"]))
        for a, v, k in t["cycles"]: out += struct.pack("<HBB", a, v, 1 if k == "write" else 0)
    open(dst, "wb").write(out)
if __name__ == "__main__": main(sys.argv[1], sys.argv[2])
