#!/usr/bin/env python3
# mach65 -- Maus Run, played on the NES model by script.
#
#   mausrun_check.py nesrun mausrun.nes mausrun.lbl
#
# Plays the game with the pad, pokes and peeks its memory (the
# addresses come from the linker's label file), takes pictures, and
# checks that:
#   - the title starts level 1, and the mouse runs, jumps and takes cheese
#   - the status line stays put while the level scrolls (the sprite-0 split)
#   - the game keeps up: few frames late (see roms/nes/mausrun/README.md)
#   - clearing a level saves the progress in the cartridge RAM, and
#     CONTINUE finds it at the next power-on
#   - losing the last heart is game over, and A tries the level again
#   - every level starts
#
# Pad bits (nesrun): 01 A, 02 B, 04 Select, 08 Start, 10 Up, 20 Down,
# 40 Left, 80 Right.

import os, subprocess, sys, tempfile

NESRUN, ROM, LBL = sys.argv[1:4]
TMP = tempfile.mkdtemp(prefix="mausrun_")
SYM = {}
for line in open(LBL):
    w = line.split()
    if len(w) == 3 and w[2].startswith("._"):
        SYM[w[2][2:]] = int(w[1], 16)
failed = []


def check(ok, what):
    print(("ok    " if ok else "FAIL  ") + what)
    if not ok:
        failed.append(what)


def run(frames, lines, wram=None):
    """Run with a script; returns {(frame, name): [bytes]} for the peeks."""
    script = os.path.join(TMP, "s.txt")
    names = {}
    out = []
    for l in lines:
        w = l.split()
        if w[1] in ("peek", "poke"):
            name = w[2]
            addr = SYM[name] if name in SYM else int(name, 16)
            if w[1] == "peek":
                names[(int(w[0]), addr)] = name
            w[2] = "%x" % addr
        out.append(" ".join(w))
    out.sort(key=lambda l: int(l.split()[0]))
    open(script, "w").write("\n".join(out) + "\n")
    cmd = [NESRUN, ROM, str(frames), "-q", "-s", script]
    if wram:
        cmd += ["-w", wram]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode:
        sys.exit("nesrun: " + r.stderr)
    got = {}
    for line in r.stdout.splitlines():
        if ": peek " in line:
            f = int(line.split()[1].rstrip(":"))
            a = int(line.split()[3].rstrip(":"), 16)
            got[(f, names[(f, a)])] = [int(b, 16) for b in line.split(":")[2].split()]
    return got


def ppm(path):
    data = open(path, "rb").read()
    # P6\n256 240\n255\n
    head = data.split(b"\n", 3)
    return head[3]


def pixels(img, x0, y0, x1, y1):
    return b"".join(img[(y * 256 + x0) * 3:(y * 256 + x1) * 3] for y in range(y0, y1))


def save_for(level, skill=0):
    """A cartridge RAM with the progress saved: levels 1..level open."""
    w = bytearray(0x2000)
    b = bytearray(b"MAUS") + bytes([skill, level]) + bytes(8)
    w[0x1F00:0x1F00 + 14] = b
    w[0x1F00 + 14] = (0x55 + sum(b)) & 255
    p = os.path.join(TMP, "save%d.bin" % level)
    open(p, "wb").write(w)
    return p


# ---- level 1: run right, jumping now and then ----
L = ["60 pad 01", "62 pad 00", "200 pad 80"]
for f in range(220, 1200, 36):
    L += ["%d pad 81" % f, "%d pad 80" % (f + 14)]
for f in (199, 280, 400, 1199):
    L += ["%d peek level_no" % f, "%d peek lives" % f, "%d peek cheese" % f,
          "%d peek m_x 2" % f, "%d peek cam_x 2" % f, "%d peek lag_frames" % f]
L += ["230 shot %s/a.ppm" % TMP, "280 shot %s/b.ppm" % TMP]
g = run(1200, L)
check(g[(199, "level_no")] == [0] and g[(199, "lives")] == [5], "PLAY starts level 1 with five hearts")
x0 = g[(199, "m_x")][0] + 256 * g[(199, "m_x")][1]
x1 = g[(280, "m_x")][0] + 256 * g[(280, "m_x")][1]
check(x1 > x0 + 16 * 80, "the mouse runs right (%d to %d pixels)" % (x0 >> 4, x1 >> 4))
check(g[(400, "cheese")][0] >= 1, "it takes cheese (%d by frame 400)" % g[(400, "cheese")][0])
cam = g[(280, "cam_x")][0] + 256 * g[(280, "cam_x")][1]
a, b = ppm(TMP + "/a.ppm"), ppm(TMP + "/b.ppm")
check(cam > 0 and pixels(a, 8, 8, 16, 16) == pixels(b, 8, 8, 16, 16) and
      pixels(a, 0, 200, 256, 240) != pixels(b, 0, 200, 256, 240),
      "the level scrolls (camera at %d) under a status line that does not" % cam)
lag = (g[(1199, "lag_frames")][0] - g[(199, "lag_frames")][0]) & 255
check(lag < 30, "it keeps up: %d frames late in 1000 (each death costs one)" % lag)

# ---- clearing a level: saved, and found again at the next power-on ----
L = ["60 pad 01", "62 pad 00", "260 poke won 1", "400 pad 01", "402 pad 00",
     "399 peek save_unlocked", "399 peek save_stars", "520 peek level_no",
     "399 save %s/cleared.bin" % TMP]
g = run(521, L)
check(g[(399, "save_unlocked")] == [2] and g[(399, "save_stars")][0] & 1,
      "a cleared level opens the next, and wins its first star")
check(g[(520, "level_no")] == [1], "A goes on to level 2")
w = open(TMP + "/cleared.bin", "rb").read()
check(w[0x1F00:0x1F04] == b"MAUS" and w[0x1F05] == 2, "the progress is in the cartridge RAM")
L = ["60 pad 20", "62 pad 00", "70 pad 01", "72 pad 00", "250 peek level_no", "250 peek lives"]
g = run(251, L, wram=TMP + "/cleared.bin")
check(g[(250, "level_no")] == [1] and g[(250, "lives")] == [5],
      "after a power-off, CONTINUE starts level 2")

# ---- the last heart ----
L = ["60 pad 01", "62 pad 00", "260 poke lives 1", "262 poke %x 10" % (SYM["m_y"] + 1),
     "400 peek lives", "400 shot %s/over.ppm" % TMP, "410 pad 01", "412 pad 00",
     "600 peek lives", "600 peek level_no", "600 peek m_alive"]
g = run(601, L)
check(g[(400, "lives")] == [0], "falling with one heart left is the end")
check(g[(600, "lives")] == [5] and g[(600, "level_no")] == [0] and g[(600, "m_alive")] == [1],
      "A tries the level again, every heart back")

# ---- every level starts, and keeps up standing still ----
ok = []
for n in range(2, 9):
    L = ["60 pad 20", "62 pad 00", "70 pad 01", "72 pad 00",
         "300 peek level_no", "300 peek m_alive", "300 peek lag_frames",
         "600 peek lag_frames", "600 peek m_alive"]
    g = run(601, L, wram=save_for(n))
    lag = (g[(600, "lag_frames")][0] - g[(300, "lag_frames")][0]) & 255
    ok.append(g[(300, "level_no")] == [n - 1] and g[(300, "m_alive")] == [1] and lag == 0)
check(all(ok), "levels 2 to 8 start, and keep up (%s)" % "".join("+" if o else "-" for o in ok))

print("mausrun: %s" % ("FAILED: " + "; ".join(failed) if failed else "all passed"))
sys.exit(1 if failed else 0)
