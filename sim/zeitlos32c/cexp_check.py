#!/usr/bin/env python3
# mach65 -- zeitlos32_cexp against LLVM's RISC-V disassembler, on every
# compressed parcel (the 49,152 16-bit values whose low bits are not 11).
#
#   cexp_check.py ours.txt [testdir]   (ours.txt: cexp_all.v's output; testdir:
#                                       also check gen_random.py's table there)
#
# LLVM decodes each parcel with its own tables and prints the 32-bit
# instruction it stands for; that text is assembled again for RV32IM
# without C, and the encoding must equal ours. A parcel LLVM refuses,
# and the defined illegal instruction (c.unimp, all zeros), must come
# out of ours as 0 (illegal). A few HINTs LLVM prints in their
# compressed spelling, as it has no 32-bit form for them to print;
# those are rebuilt here from the printed operands and the RISC-V
# manual's expansion, and compared the same way.
#
# Sources: The RISC-V Instruction Set Manual, Volume I, the "C"
# extension (the HINTs' expansions).
import subprocess, sys, re, tempfile, os

ours = {}
for line in (l for l in open(sys.argv[1]) if re.match(r"[0-9a-f]{4} [0-9a-f]{8}$", l.strip())):
    a, b = line.split()
    ours[int(a, 16)] = int(b, 16)

parcels = [p for p in range(65536) if p & 3 != 3]
with tempfile.TemporaryDirectory() as d:
    src = os.path.join(d, "in.txt")
    with open(src, "w") as f:
        for p in parcels:
            f.write("0x%02x 0x%02x\n" % (p & 0xff, p >> 8))
    r = subprocess.run(["llvm-mc", "--disassemble", "-triple=riscv32", "-mattr=+c,+m",
                        "--show-encoding", src], capture_output=True, text=True)
    llvm = {}
    for line in r.stdout.splitlines():
        m = re.match(r"\s*(.*?)\s*# encoding: \[0x([0-9a-f]{2}),0x([0-9a-f]{2})\]", line)
        if m:
            llvm[int(m.group(2), 16) | int(m.group(3), 16) << 8] = m.group(1).replace("\t", " ").strip()

    # the HINTs LLVM keeps compressed: their 32-bit spelling
    def hint32(txt):
        m = re.match(r"c\.(\w+)\s+(.*)", txt)
        op, args = m.group(1), [a.strip() for a in m.group(2).split(",")] if m.group(2) else []
        if op == "addi":  return "addi %s, %s, %s" % (args[0], args[0], args[1])
        if op == "li":    return "addi %s, zero, %s" % (args[0], args[1])
        if op == "lui":   return "lui %s, %d" % (args[0], int(args[1], 0) & 0xfffff)   # (printed signed, as c.lui's field is)
        if op == "mv":    return "add %s, zero, %s" % (args[0], args[1])
        if op == "add":   return "add %s, %s, %s" % (args[0], args[0], args[1])
        # (LLVM 18 decodes c.slli to x0 with shamt[5] set as a HINT on RV32 too;
        # the manual reserves those code points on RV32 for custom extensions)
        if op in ("slli", "srli", "srai") and int(args[1], 0) >= 32: return "ILLEGAL"
        if op == "slli":  return "slli %s, %s, %s" % (args[0], args[0], args[1])
        if op == "srli":  return "srli %s, %s, %s" % (args[0], args[0], args[1])
        if op == "srai":  return "srai %s, %s, %s" % (args[0], args[0], args[1])
        if op == "nop":   return "addi zero, zero, %s" % args[0]
        if op == "slli64": return "slli %s, %s, 0" % (args[0], args[0])
        if op == "srli64": return "srli %s, %s, 0" % (args[0], args[0])
        if op == "srai64": return "srai %s, %s, 0" % (args[0], args[0])
        return None

    order, texts, bad, lenient = [], [], [], set()
    def ours_c(p):      # which compressed instruction the parcel is, by its quadrant and funct (the manual's map)
        if (p & 3) == 2 and (p >> 13) == 4 and not (p >> 12) & 1 and (p >> 2) & 31: return "mv"
        return ""
    for p in parcels:
        if p not in llvm or llvm[p] in ("unimp", "c.unimp"):
            continue
        t = llvm[p]
        # c.mv: LLVM prints the result as "mv", which would assemble as addi; the
        # manual's expansion is add rd, x0, rs2
        m = re.match(r"mv (\w+), (\w+)$", t)
        if m and (ours_c(p) == "mv"): t = "add %s, zero, %s" % (m.group(1), m.group(2))
        # c.lui with nzimm 0: reserved in the manual; LLVM 18 decodes it as lui rd, 0
        if re.match(r"(c\.)?lui \w+, 0$", t) and (p & 0xe003) == 0x6001:
            lenient.add(p); continue
        if t.startswith("c."):
            t2 = hint32(t)
            if t2 is None:
                bad.append("%04x: LLVM prints %r, which this check cannot spell as 32 bits" % (p, t)); continue
            if t2 == "ILLEGAL":
                lenient.add(p); continue
            t = t2
        order.append(p); texts.append(t)
    asm = os.path.join(d, "re.s")
    with open(asm, "w") as f:
        for t in texts: f.write(t + "\n")
    r = subprocess.run(["llvm-mc", "-triple=riscv32", "-mattr=+m,-c", "-riscv-no-aliases",
                        "--show-encoding", asm], capture_output=True, text=True)
    if r.returncode:
        print(r.stderr[:2000]); sys.exit(1)
    encs = [int("".join(reversed(m.group(1).replace("0x", "").split(","))), 16)
            for m in re.finditer(r"# encoding: \[([0-9a-fx,]+)\]", r.stdout)]
    assert len(encs) == len(order), (len(encs), len(order))

valid = dict(zip(order, encs))
nok = nill = 0
for p in parcels:
    if p in valid:
        if ours[p] != valid[p]:
            bad.append("%04x: ours %08x, LLVM %08x (%s)" % (p, ours[p], valid[p], llvm[p]))
        else: nok += 1
    else:
        if ours[p] != 0:
            bad.append("%04x: ours %08x, LLVM: %s" % (p, ours[p], llvm.get(p, "invalid")))
        else: nill += 1
# and the random generator's own table (shell/ext/zeitlos/tests/gen_random.py,
# used backwards to compress), where it defines a parcel
if len(sys.argv) > 2:
    sys.path.insert(0, sys.argv[2])
    import gen_random
    ng = 0
    for p in parcels:
        w = gen_random.cexpand(p)
        if w is None: continue
        ng += 1
        if w != ours[p]: bad.append("%04x: gen_random.py %08x, ours %08x" % (p, w, ours[p]))
    print("cexp: gen_random.py's table: %d parcels, as ours" % ng if not bad else "cexp: gen_random.py's table differs")
for b in bad[:40]: print(b)
print("cexp: %d parcels: %d as LLVM expands them, %d illegal as LLVM has them (%d of them reserved encodings LLVM 18 decodes anyway: RV32's shifts by 32 and more to x0, c.lui with 0), %d differ"
      % (len(parcels), nok, nill, len(lenient), len(bad)))
sys.exit(1 if bad else 0)
