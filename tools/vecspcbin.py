#!/usr/bin/env python3
# mach65 -- pack one file of the SPC700 single-step tests (JSON) into
# the binary form sim/vecspc.c and sim/spc700_vec.cpp read:
#
#   per test:  u16 ncycles, u16 nram_initial, u16 nram_final
#              initial: u16 pc, u8 a, x, y, sp, psw;  final: the same
#              nram_initial x (u16 addr, u8 value), then the final ones
#              ncycles x (u8 kind, u16 addr, u8 value)
#   kind: bits 0-1 0 read, 1 write, 2 internal; bit 2 the value is
#   not given (a read whose byte does not matter)
#
# Sources: SST-SPC (the tests' format).
import json, struct, sys
src, dst = sys.argv[1], sys.argv[2]
out = bytearray()
for t in json.load(open(src)):
    i, f = t['initial'], t['final']
    out += struct.pack('<HHH', len(t['cycles']), len(i['ram']), len(f['ram']))
    for r in (i, f):
        out += struct.pack('<HBBBBB', r['pc'], r['a'], r['x'], r['y'], r['sp'], r['psw'])
    for a, v in i['ram'] + f['ram']:
        out += struct.pack('<HB', a, v)
    for a, v, k in t['cycles']:
        kind = {'read': 0, 'write': 1, 'wait': 2}[k] | (4 if v is None else 0)
        out += struct.pack('<BHB', kind, a or 0, v or 0)
open(dst, 'wb').write(out)
