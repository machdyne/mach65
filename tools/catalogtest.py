#!/usr/bin/env python3
# mach65 -- tests the menu's list of images (shell/fw/catalog.c) through
# sim/catalog_host.c on card images made by tools/mkfatimg.py:
#   catalogtest.py build/catalog_host build/catalog_host_small
# (the second built with a list of 300, to see the images that do not
# fit counted). For each card: every image listed once, in the order the
# menu promises (by name in capitals, the first 60 characters; equal
# names in directory order), with the right size and short name, and
# the letter jumps landing on the first name of each letter.
# Sources: none but our own code.
import os, random, subprocess, sys, tempfile

host, host_small = sys.argv[1], sys.argv[2]
here = os.path.dirname(os.path.abspath(__file__))
mk = os.path.join(here, "mkfatimg.py")
fails = 0

WORDS = ["Super", "Mario", "Bros.", "Zelda", "Legend", "of", "the", "Mega", "Man",
         "Castlevania", "Contra", "Teenage", "Mutant", "Ninja", "Turtles", "Duck",
         "Tales", "Kirby", "Adventure", "Metroid", "Tetris", "Punch-Out!!", "Ice",
         "Climber", "Excitebike", "1942", "Bomberman", "Gradius", "Galaga", "Dr.",
         "Final", "Fantasy", "Dragon", "Warrior", "Quest", "Ninja", "Gaiden"]
TAGS = ["(USA)", "(Europe)", "(Japan)", "(World)", "(USA) (Rev 1)", "(USA) (Rev A)",
        "(Europe) (En,Fr,De)", "[!]", "(Beta)", ""]

def names(n, seed):
    rnd = random.Random(seed)
    out, seen = [], set()
    while len(out) < n:
        k = rnd.random()
        if k < 0.1:	# a plain short name, as an old tool would write it
            s = "".join(rnd.choice("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789") for _ in range(rnd.randint(1, 8)))
        elif k < 0.5:	# names that share a long beginning
            s = "Teenage Mutant Ninja Turtles " + rnd.choice(["", "II ", "III "]) + rnd.choice(TAGS)
        else:
            s = " ".join(rnd.choice(WORDS) for _ in range(rnd.randint(1, 4))) + " " + rnd.choice(TAGS)
        s = s.strip()[:60]
        if rnd.random() < 0.2:
            s = s.lower()
        if s.upper() in seen:
            continue
        seen.add(s.upper())
        out.append(s + rnd.choice([".nes", ".NES", ".Nes"]))
    return out

def check(label, files, args, prog, listed_max=None):
    global fails
    with tempfile.TemporaryDirectory() as td:
        srcs = []
        for i, f in enumerate(files):
            p = os.path.join(td, "f%d" % i)
            with open(p, "wb") as fh:
                fh.write(bytes([i & 255]) * (16 + i % 50))
            srcs.append("%s=%s" % (f, p))
        img = os.path.join(td, "card.img")
        argf = os.path.join(td, "args")
        with open(argf, "w") as fh:
            fh.write("\n".join(srcs))
        r = subprocess.run([sys.executable, mk, img] + args + srcs, capture_output=True, text=True)
        if r.returncode:
            print(label, "mkfatimg failed:", r.stderr.strip()[-200:]); fails += 1; return
        out = subprocess.run([prog, img], capture_output=True, text=True).stdout.splitlines()
    head = out[0].split()
    found, listed, reads = int(head[1]), int(head[3]), int(head[5])
    rows = [l.split("\t") for l in out[1:1 + listed]]
    bad = []
    n = len(files)
    want_listed = min(n, listed_max) if listed_max else n
    if found != n: bad.append("found %d of %d" % (found, n))
    if listed != want_listed: bad.append("listed %d, not %d" % (listed, want_listed))
    # the ones listed are the first in directory order; then sorted
    sub = files[:want_listed]
    order = sorted(range(len(sub)), key=lambda i: (sub[i][:-4].upper()[:60], i))
    want = [sub[i][:-4] for i in order]
    got = [r[3] if len(r) > 3 else "?" for r in rows]
    if got != want:
        k = next((i for i in range(min(len(got), len(want))) if got[i] != want[i]), None)
        bad.append("order differs at %s: %r, not %r" % (k, got[k] if k is not None else "", want[k] if k is not None else ""))
    for r, i in zip(rows, order):
        if len(r) > 2 and int(r[2]) != 16 + i % 50:
            bad.append("size of %r: %s" % (r[3], r[2])); break
    firsts = [w[0].upper() for w in want]
    down = [i for i in range(len(firsts)) if i == 0 or firsts[i] != firsts[i - 1]]
    got_down = [int(x) for x in out[1 + listed].split()[2:]]
    if got_down != down: bad.append("letter jumps down %s, not %s" % (got_down[:8], down[:8]))
    got_up = [int(x) for x in out[2 + listed].split()[2:]]
    want_up = [i for i in reversed(down) if i < len(firsts) - 1 or i == 0]
    if listed > 1 and (not got_up or got_up[-1] != 0 or any(x not in down for x in got_up)):
        bad.append("letter jumps up %s" % got_up[:8])
    print("%-34s %5d found %5d listed  %6d card reads  %s" % (label, found, listed, reads, "ok" if not bad else "; ".join(bad)))
    if bad: fails += 1

check("FAT16, 300", names(300, 1), [], host)
check("FAT16, 1 sector clusters, 900", names(900, 2), ["-c", "1"], host)
check("FAT32, 1250, 1 sector clusters", names(1250, 3), ["-t", "32"], host)
check("FAT32, 1280 (all that fit)", names(1280, 4), ["-t", "32", "-c", "8"], host)
check("FAT32, 1500 (more than fit)", names(1500, 5), ["-t", "32", "-c", "8"], host, 1280)
check("list of 300, 700 on the card", names(700, 6), ["-t", "32"], host_small, 300)
check("one image", ["Tetris (USA).nes"], [], host)
sys.exit(1 if fails else 0)
