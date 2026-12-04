#!/usr/bin/env python3
# mach65 -- what a nextpnr log says, in a few lines: the clocks against
# their constraints after routing, and how full the device is.
import re, sys
log = open(sys.argv[1]).read()
fm = re.findall(r"Max frequency for clock\s+'([^']+)':\s+([\d.]+) MHz \((PASS|FAIL) at ([\d.]+) MHz\)", log)
last = {}
for name, got, res, want in fm: last[name] = (got, res, want)
for name, (got, res, want) in last.items():
    print("  clock %-28s %8s MHz, wanted %8s: %s" % (name[-28:], got, want, res))
for cell in ("TRELLIS_COMB", "TRELLIS_FF", "DP16KD", "EHXPLLL", "TRELLIS_RAMW"):
    m = re.findall(r"%s:\s+(\d+)/\s*(\d+)\s+(\d+)%%" % cell, log)
    if m: print("  %-13s %6s of %6s (%s%%)" % (cell, *m[-1]))
if not fm: print("  no clocks reported"); sys.exit(1)
sys.exit(1 if any(r[1] == "FAIL" for r in last.values()) else 0)
