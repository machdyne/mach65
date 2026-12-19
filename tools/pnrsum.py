#!/usr/bin/env python3
# mach65 -- what a nextpnr log says, in a few lines: the clocks against
# their constraints after routing, and how full the device is; and, for
# the SNES's SDRAM clock (clk2, twice the pixel clock, its edges on the
# pixel clock's), the paths between it and the pixel clock, which
# nextpnr reports but does not check: half a pixel clock each way
# (19.8 ns). A request set at a pixel clock edge is taken at clk2's
# edge half way through that clock; an answer taken at clk2's edge
# half way through a pixel clock is read at that clock's end.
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
bad = any(r[1] == "FAIL" for r in last.values())
for src, dst, budget in (("pclk", "clk2", 1e9 / 25.2e6 / 2), ("clk2", "pclk", 1e9 / 25.2e6 / 2)):
    m = re.findall(r"Critical path report for cross-domain path 'posedge \$glbnet\$%s' -> 'posedge \$glbnet\$%s':\n(.*?)\n\n" % (src, dst), log, re.S)
    if not m: continue
    t = re.findall(r"Info:\s+[\d.]+\s+([\d.]+)\s+Setup", m[-1])
    if not t: continue
    ok = float(t[-1]) <= budget
    bad = bad or not ok
    print("  path %s -> %s          %8.1f ns, at most %6.1f: %s" % (src, dst, float(t[-1]), budget, "PASS" if ok else "FAIL"))
sys.exit(1 if bad else 0)
