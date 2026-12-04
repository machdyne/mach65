#!/usr/bin/env python3
# mach65 -- is this card image a sound FAT16 or FAT32 volume? Written
# apart from the firmware's code (shell/fw) and from mkfatimg.py's
# layout code, to check what the firmware writes:
#   fatcheck.py card.img [-l] [-i]
# Checks: the boot sector; every FAT a copy of the first; from the
# root, every directory and file: chains inside the volume, ending,
# never crossing another, long enough for the size and no longer; "."
# and ".." where they belong; nothing after a directory's end mark;
# FAT32's count of free clusters, if it gives one. Clusters marked used
# that nothing refers to are counted and reported, not an error (an
# interrupted write may leave some).
# -l: lists every file with its size and a checksum of its contents.
# -x PATH OUT: also writes the file at PATH ("\SYS\MACH65\PADS.CFG") to OUT.
# -i: the volume may be one whose last write was interrupted: then a
#     second FAT that is behind the first, and a count of free clusters
#     that is stale, are reported but pass (readers go by the first FAT;
#     the count is advice).
# Exit status 0: sound.
# Sources: FAT-SPEC.
import sys, struct, zlib
img = open(sys.argv[1], "rb").read()
listing = "-l" in sys.argv
interrupted = "-i" in sys.argv
extract = sys.argv[sys.argv.index("-x") + 1: sys.argv.index("-x") + 3] if "-x" in sys.argv else None
notes = []
errs = []
def err(m): errs.append(m)
def u16(o): return struct.unpack_from("<H", img, o)[0]
def u32(o): return struct.unpack_from("<I", img, o)[0]
base = 0
if not (img[0] in (0xeb, 0xe9) and u16(11) == 512):
    base = u32(446 + 8) * 512
b = base
if u16(b + 510) != 0xaa55 or u16(b + 11) != 512: sys.exit("fatcheck: no volume")
spc = img[b + 13]; rsvd = u16(b + 14); nfats = img[b + 16]; rootent = u16(b + 17)
tot = u16(b + 19) or u32(b + 32); fatsz = u16(b + 22) or u32(b + 36)
rootsec = (rootent * 32 + 511) // 512
data = rsvd + nfats * fatsz + rootsec
nclus = (tot - data) // spc
ftype = 12 if nclus < 4085 else 16 if nclus < 65525 else 32
if ftype == 12: sys.exit("fatcheck: FAT12 is not checked")
if base + tot * 512 > len(img): err("the volume is longer than the image")
fat0 = img[b + rsvd * 512: b + (rsvd + fatsz) * 512]
for k in range(1, nfats):
    if img[b + (rsvd + k * fatsz) * 512: b + (rsvd + (k + 1) * fatsz) * 512] != fat0: (notes.append if interrupted else err)("FAT %d is not a copy of the first" % k)
def fat(c): return struct.unpack_from("<I", fat0, 4 * c)[0] & 0x0fffffff if ftype == 32 else struct.unpack_from("<H", fat0, 2 * c)[0]
END = 0x0ffffff8 if ftype == 32 else 0xfff8
BAD = 0x0ffffff7 if ftype == 32 else 0xfff7
owner = {}
def chain(c, who):
    out = []
    while True:
        if not (2 <= c < nclus + 2): err("%s: cluster %d is outside the volume" % (who, c)); return out
        if c in owner: err("%s: cluster %d also belongs to %s" % (who, c, owner[c])); return out
        owner[c] = who; out.append(c)
        n = fat(c)
        if n >= END: return out
        if n == 0 or n == BAD: err("%s: its chain runs into a free or bad cluster after %d" % (who, c)); return out
        c = n
def cdata(cl): return b"".join(img[b + (data + (c - 2) * spc) * 512: b + (data + (c - 2) * spc + spc) * 512] for c in cl)
files = []
def walk(raw, path, me, parent, isroot):
    ended = False; lfn = []
    for o in range(0, len(raw), 32):
        e = raw[o:o + 32]
        if ended:
            if e != b"\0" * 32: err("%s: something after the end mark" % path); return
            continue
        if e[0] == 0: ended = True; continue
        if e[0] == 0xe5: lfn = []; continue
        if e[11] & 0x0f == 0x0f: lfn.append(e); continue
        if e[11] & 0x08: lfn = []; continue
        name = e[0:8].decode("latin1").rstrip() + ("." + e[8:11].decode("latin1").rstrip() if e[8:11].strip() else "")
        c = struct.unpack_from("<H", e, 26)[0] | (struct.unpack_from("<H", e, 20)[0] << 16 if ftype == 32 else 0)
        size = struct.unpack_from("<I", e, 28)[0]
        if lfn:
            ck = 0
            for x in e[0:11]: ck = (((ck & 1) << 7) + (ck >> 1) + x) & 0xff
            if any(p[13] != ck for p in lfn): err("%s\\%s: a long name's checksum is wrong" % (path, name))
        lfn = []
        full = path + "\\" + name
        if name == ".":
            if isroot or c != me: err("%s: '.' points to %d, not %d" % (path, c, me))
            continue
        if name == "..":
            if isroot or c != parent: err("%s: '..' points to %d, not %d" % (path, c, parent))
            continue
        if e[11] & 0x10:
            cl = chain(c, full)
            if size: err("%s: a directory with a size" % full)
            sub = cdata(cl)
            if not sub.startswith(b".          "): err("%s: no '.' first" % full)
            walk(sub, full, c, 0 if isroot else me, False)     # a directory in the root: its '..' is 0, on FAT32 too
        else:
            cl = chain(c, full) if (c or size) else []
            need = (size + spc * 512 - 1) // (spc * 512)
            if len(cl) != need: err("%s: %d bytes in %d cluster(s), should be %d" % (full, size, len(cl), need))
            files.append((full, size, zlib.crc32(cdata(cl)[:size])))
            if extract and full.upper() == extract[0].upper():
                open(extract[1], "wb").write(cdata(cl)[:size])
if ftype == 32:
    rc = u32(b + 44)
    walk(cdata(chain(rc, "the root")), "", rc, 0, True)
else:
    walk(img[b + (rsvd + nfats * fatsz) * 512: b + data * 512], "", 0, 0, True)
used = sum(1 for c in range(2, nclus + 2) if fat(c) != 0)
lost = sum(1 for c in range(2, nclus + 2) if fat(c) != 0 and fat(c) != BAD and c not in owner)
if ftype == 32:
    fi = b + u16(b + 48) * 512
    if u32(fi) == 0x41615252 and u32(fi + 484) == 0x61417272:
        n = u32(fi + 488)
        if n != 0xffffffff and n != nclus - used: (notes.append if interrupted else err)("the information sector says %d clusters free; %d are" % (n, nclus - used))
        nx = u32(fi + 492)
        if nx != 0xffffffff and not (2 <= nx < nclus + 2): err("the information sector's next-free cluster %d is outside the volume" % nx)
if listing:
    for f, s, c in sorted(files): print("%08x %8d %s" % (c, s, f))
for e in errs: print("fatcheck: " + e)
for e in notes: print("fatcheck: (interrupted) " + e)
print("fatcheck: FAT%d, %d clusters, %d used, %d file(s), %d used by nothing: %s" % (ftype, nclus, used, len(files), lost, "NOT SOUND" if errs else "sound"))
sys.exit(1 if errs else 0)
