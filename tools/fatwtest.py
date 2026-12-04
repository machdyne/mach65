#!/usr/bin/env python3
# mach65 -- the firmware's FAT write code against card images of every
# kind the tests make:  fatwtest.py build/fatw_host build/roms/mach65-test.nes
# For each kind of image:
#   - saves are made, written over, and made in numbers (so that their
#     directory grows); after each step the volume must be sound
#     (tools/fatcheck.py), every file that was there before unchanged,
#     and every save hold exactly its bytes;
#   - the same first save with the card failing after 1, 2, 3 ... sector
#     writes, as if the power went: the volume must be sound at every
#     one of them, the old files unchanged, and the save either not
#     there or whole;
#   - the volume filled with saves until there is no room: "full" is
#     the answer, and the volume is sound.
import sys, subprocess, shutil, zlib, os
host, rom = sys.argv[1], sys.argv[2]
here = os.path.dirname(os.path.abspath(__file__))
def sh(*a):
    return subprocess.run(a, capture_output=True, text=True)
def check(img, cut=False):
    r = sh(sys.executable, here + "/fatcheck.py", img, "-l", *(["-i"] if cut else []))
    files = {}
    for l in r.stdout.splitlines():
        if l.startswith("fatcheck"): continue
        c, s, n = l.split(None, 2); files[n] = (int(s), int(c, 16))
    return r.returncode == 0, files, r.stdout.strip().splitlines()[-1]
def expect(seed):
    out = b""
    for n in range(16):
        x = (seed * 2654435761 + n * 40503 + 1) & 0xffffffff
        b = bytearray()
        for i in range(512):
            x = (x * 1103515245 + 12345) & 0xffffffff; b.append((x >> 16) & 0xff)
        out += bytes(b)
    return zlib.crc32(out)
bad = 0
def fail(m):
    global bad; bad += 1; print("  FAILED: " + m)
kinds = [("FAT16", []), ("FAT16, no partition table, 8 KB clusters", ["-n", "-c", "16"]), ("FAT16, free space in pieces", ["-j", "40"]),
         ("FAT32", ["-t", "32"]), ("FAT32, 4 KB clusters, no partition table", ["-t", "32", "-c", "8", "-n"]),
         ("FAT32, free space in pieces, a full directory", ["-t", "32", "-j", "30", "-u", "60"])]
SAVE = "\\SYS\\MACH65\\SAVES\\NES\\"
for title, opts in kinds:
    img = "build/fatw.img"
    r = sh(sys.executable, here + "/mkfatimg.py", img, *opts, "TEST.NES=" + rom, "Another one with a long name.nes=" + rom)
    if r.returncode: sys.exit(r.stderr)
    ok, before, _ = check(img)
    if not ok: sys.exit("the image is not sound to begin with")
    shutil.copy(img, "build/fatw0.img")
    # power cuts during the first save (which makes two directories and the file)
    total = int(sh(host, img, "save", "GAME.SAV", "1").stdout.split()[-1])
    cuts = 0
    for k in range(total + 1):
        shutil.copy("build/fatw0.img", img)
        sh(host, img, "-k", str(k), "save", "GAME.SAV", "1")
        ok, now, line = check(img, True)
        if not ok: fail("%s: not sound after %d of %d writes: %s" % (title, k, total, line)); break
        if any(now.get(f) != before[f] for f in before): fail("%s: an old file changed after %d writes" % (title, k)); break
        s = now.get(SAVE + "GAME.SAV")
        if s is not None and s != (8192, expect(1)): fail("%s: a save that is there but not whole after %d writes" % (title, k)); break
        if k == total and s is None: fail("%s: no save after all the writes" % title)
        cuts += 1
    # ... and during the save that makes its directory grow by a cluster
    # (14 saves fill the first of 512 bytes), and one written over in place
    shutil.copy("build/fatw0.img", img)
    for i in range(14): sh(host, img, "save", "P%d.SAV" % i, str(i))
    _, mid, _ = check(img)
    shutil.copy(img, "build/fatw1.img")
    for name, seed in (("GROW.SAV", 77), ("P3.SAV", 78)):
        total = int(sh(host, img, "save", name, str(seed)).stdout.split()[-1])
        for k in range(total + 1):
            shutil.copy("build/fatw1.img", img)
            sh(host, img, "-k", str(k), "save", name, str(seed))
            ok, now, line = check(img, True)
            if not ok: fail("%s: %s: not sound after %d of %d writes: %s" % (title, name, k, total, line)); break
            if any(now.get(f) != mid[f] for f in mid if f != SAVE + name): fail("%s: %s: another file changed after %d writes" % (title, name, k)); break
            s = now.get(SAVE + name)
            if name == "GROW.SAV" and s is not None and s != (8192, expect(seed)): fail("%s: a new save there but not whole after %d writes" % (title, k)); break
            if name != "GROW.SAV" and (s is None or s[0] != 8192): fail("%s: the save written over is gone after %d writes" % (title, k)); break
            if k == total and s != (8192, expect(seed)): fail("%s: %s does not hold its bytes after all the writes" % (title, name))
            cuts += 1
    # written over, others beside it, the directory growing
    shutil.copy("build/fatw0.img", img)
    want = {}
    steps = [("GAME.SAV", 1), ("GAME.SAV", 2), ("OTHER.SAV", 3), ("GAME.SAV", 4)] + [("S%d.SAV" % i, 100 + i) for i in range(70)] + [("S3.SAV", 999)]
    for name, seed in steps:
        out = sh(host, img, "save", name, str(seed)).stdout
        if ": 0" not in out: fail("%s: save %s said %s" % (title, name, out.strip())); break
        want[SAVE + name] = (8192, expect(seed))
    ok, now, line = check(img)
    if not ok: fail("%s: not sound after %d saves: %s" % (title, len(steps), line))
    if any(now.get(f) != before[f] for f in before): fail("%s: an old file changed" % title)
    if any(now.get(f) != want[f] for f in want): fail("%s: a save does not hold its bytes" % title)
    if len(now) != len(before) + len(want): fail("%s: %d files, expected %d" % (title, len(now), len(before) + len(want)))
    # until there is no room
    full = ""
    if "FAT16" in title:
        out = sh(host, img, "fill").stdout
        ok, now2, line2 = check(img)
        full = "; filled: " + out.splitlines()[0]
        if "then 3" not in out: fail("%s: filling did not end in 'full': %s" % (title, out.strip()))
        if not ok: fail("%s: not sound when full: %s" % (title, line2))
        if any(now2.get(f) != now[f] for f in now): fail("%s: a file changed while filling" % title)
    print("%s: %d power cuts, %d saves%s; %s" % (title, cuts, len(steps), full, line))
print("fatw: FAILED" if bad else "fatw: passed")
sys.exit(1 if bad else 0)
