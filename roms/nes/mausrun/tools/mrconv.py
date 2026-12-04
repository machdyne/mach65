#!/usr/bin/env python3
# Maus Run for the NES -- the data converter.
#
# Mausrun's art and levels are kept the way Zeitlos keeps them: two
# sprite sheets drawn as text (data/tiles.zsp, data/sprites.zsp) and
# one text file per level (data/levels/01.txt ...). This script turns
# them into what the NES wants:
#
#   chr.bin       the 8 KB of patterns (tiles) the game copies into the
#                 cartridge's pattern RAM at start-up: the left half
#                 ($0000) for the background, the right half ($1000)
#                 for sprites. An NES pattern is 8 x 8 pixels, two bits
#                 a pixel, stored as two "planes" of 8 bytes: plane 0
#                 holds bit 0 of each pixel, plane 1 bit 1, the leftmost
#                 pixel in bit 7.
#   gen_data.s    tables for the game, in 6502 assembly (ca65): how
#                 each of Mausrun's 16 x 16 tiles is made of four 8 x 8
#                 patterns, the levels, the colours.
#   gen_data.h    the same tables declared for C.
#
#   mrconv.py data_dir font.mem nes_palette.hex out_dir
#
# Nothing here runs on the NES; it is the "build the assets" step that
# every NES game has somewhere. Change the art or a level, run make.
#
# Sources: MAUSRUN (gen_sprites.py, level.c, mausrun.c's colour bands
# and theme colours: what the art and levels mean); NESDEV-PPU (pattern
# tables, palettes). docs/cleanroom.md has the short names.

import os, sys

# -- the four colours of a theme, as Mausrun names them --------------
# The NES draws a background pattern pixel with a number 0-3 that picks
# one of the four colours of a palette. Mausrun's art has exactly four
# colours a theme, so one background palette holds a whole level:
SKY, DARK, GREEN, CREAM = 0, 1, 2, 3

# Mausrun's tile ids, in the order of tiles.zsp (sprites.h's enum):
TILES = ["EMPTY", "GROUND", "GRASS", "BOX", "CHEESE", "SPRING", "ONEWAY",
         "CRUMBLE", "CRACKED", "THORNS", "WATER", "QBOX", "USEDBOX", "HOLE",
         "HOLE_LIT", "GOAL", "FEATHER", "BUBBLE", "MAGNET", "BELL", "SNEAKER",
         "HEART", "STAR", "TRACK", "PLATFORM", "FLOOR", "TRAP", "ROOF", "CHIMNEY"]
T = {n: i for i, n in enumerate(TILES)}

# How each tile is coloured: bands of rows, each "fg where the bitmap is
# set, bg where it is clear" -- mausrun.c's c_tile_n(), band by band.
BAND_GROUND = [(0, 16, DARK, CREAM)]
BAND_GRASS = [(0, 5, GREEN, SKY), (5, 16, DARK, CREAM)]
BAND_BOX = [(0, 16, DARK, CREAM)]
BAND_CHEESE = [(0, 16, CREAM, SKY)]
BAND_SPRING = [(0, 5, CREAM, SKY), (5, 16, DARK, SKY)]
BAND_SHELF = [(0, 3, DARK, CREAM), (3, 6, DARK, SKY)]
BAND_QBOX = [(0, 16, GREEN, CREAM)]
BAND_THORNS = [(0, 16, GREEN, SKY)]
BAND_WATER = [(0, 16, CREAM, GREEN)]
BAND_DARK = [(0, 16, DARK, SKY)]
BAND_PLANK = [(0, 3, DARK, CREAM), (3, 5, DARK, SKY)]
BANDS = {
    "GROUND": BAND_GROUND, "GRASS": BAND_GRASS, "BOX": BAND_BOX,
    "CRUMBLE": BAND_BOX, "CRACKED": BAND_BOX, "USEDBOX": BAND_BOX, "CHIMNEY": BAND_BOX,
    "FLOOR": BAND_GROUND, "ROOF": BAND_GROUND, "PLATFORM": BAND_PLANK,
    "TRAP": BAND_DARK, "STAR": BAND_CHEESE, "SPRING": BAND_SPRING,
    "ONEWAY": BAND_SHELF, "QBOX": BAND_QBOX, "THORNS": BAND_THORNS,
    "WATER": BAND_WATER, "MAGNET": BAND_DARK, "SNEAKER": BAND_DARK,
    "HEART": BAND_DARK, "CHEESE": BAND_CHEESE, "GOAL": BAND_CHEESE,
    "FEATHER": BAND_CHEESE, "BUBBLE": BAND_CHEESE, "BELL": BAND_CHEESE,
}

# A level's theme swaps some tiles' looks (mausrun.c's theme_tile()):
# the physics still sees grass and boxes; only the picture changes.
THEMES = ["meadow", "garden", "kitchen", "roofs"]
THEME_SWAP = {
    "kitchen": {"GRASS": "FLOOR", "THORNS": "TRAP"},
    "roofs": {"GRASS": "ROOF", "BOX": "CHIMNEY"},
}

# Each theme's colours by day (mausrun.c's mr_lights[], 12-bit RGB:
# sky, dark, green, cream). The NES has no RGB: it has a fixed set of
# 64 colours, so each is replaced by the nearest of those.
LIGHTS_DAY = {
    "meadow": (0x6be, 0x320, 0x4a3, 0xfe8),
    "garden": (0x7cf, 0x420, 0x3b4, 0xfe8),
    "kitchen": (0x9bc, 0x431, 0x4a8, 0xffe),
    "roofs": (0x8ad, 0x521, 0x5a5, 0xffe),
}
LIGHTS_NIGHT = {
    "meadow": (0x114, 0x001, 0x132, 0x9ac),
    "garden": (0x125, 0x001, 0x3a5, 0xbcd),
    "kitchen": (0x335, 0x100, 0x386, 0xdcb),
    "roofs": (0x113, 0x420, 0x4a6, 0xeed),
}

# The level files' map characters (level.c's parser).
MAPCH = {".": "EMPTY", " ": "EMPTY", "=": "GRASS", "#": "GROUND", "B": "BOX",
         "c": "CHEESE", "S": "SPRING", "-": "ONEWAY", "K": "CRUMBLE",
         "^": "THORNS", "~": "WATER", "?": "QBOX", "H": "HOLE", "G": "GOAL",
         "w": "FEATHER", "b": "BUBBLE", "m": "MAGNET", "l": "BELL",
         "k": "SNEAKER", "h": "HEART", "*": "STAR", "P": "TRACK"}
FOES = {"C": 0, "Z": 1, "F": 2, "O": 3}      # cat, sleeping cat, frog, owl


def read_zsp(path, sprite):
    """The sheet's pictures, in file order: [(name, 16 rows of chars)]."""
    out, cur, rows, wide = [], None, [], 1
    for line in open(path):
        line = line.rstrip("\r\n")
        if cur is not None:
            r = line.lstrip("\t")
            cells = [r[i:i + wide] for i in range(0, len(r), wide)]
            if sprite:
                rows.append("".join("." if c.strip(".") == "" else
                                    "o" if int(c, 16) == 2 else "#" for c in cells))
            else:
                rows.append("".join("." if c.strip(".") == "" or int(c, 16) == 0
                                    else "#" for c in cells))
            if len(rows) == cur[2]:
                out.append((cur[0], rows))
                cur, rows = None, []
            continue
        w = line.split()
        if not w:
            continue
        if w[0] == "colours":
            wide = 2 if int(w[1]) > 16 else 1
        elif w[0] == "sprite":
            cur = (w[1].upper(), int(w[2]), int(w[3]))
    return out


def pattern(px):
    """An 8 x 8 NES pattern (16 bytes) from 8 rows of 8 colour numbers."""
    p0 = bytes(sum(((c & 1) << (7 - i)) for i, c in enumerate(r)) for r in px)
    p1 = bytes(sum(((c >> 1) << (7 - i)) for i, c in enumerate(r)) for r in px)
    return p0 + p1


def quarters(img):
    """A 16 x 16 picture (rows of colour numbers) as its four 8 x 8 quarters:
    top left, top right, bottom left, bottom right."""
    return [[row[x:x + 8] for row in img[y:y + 8]] for y in (0, 8) for x in (0, 8)]


def colour_tile(name, rows, tiles_by_name):
    """A background tile in theme colours, band by band."""
    bands = BANDS.get(name, BAND_DARK)
    img = [[SKY] * 16 for _ in range(16)]
    if name in ("HOLE", "HOLE_LIT"):
        # a green mound, dark inside; the lit one shows a cheese in it
        mound = tiles_by_name["HOLE"]
        for y in range(16):
            for x in range(16):
                if mound[y][x] == "#":
                    img[y][x] = GREEN
                elif 2 <= x < 14 and 7 <= y < 15:
                    img[y][x] = DARK
        if name == "HOLE_LIT":
            for y in range(9, 14):
                for x in range(3, 13):
                    if rows[y][x] == "#":
                        img[y][x] = CREAM
        return img
    for (y0, y1, fg, bg) in bands:
        for y in range(y0, y1):
            for x in range(16):
                img[y][x] = fg if rows[y][x] == "#" else bg
    return img


def nes_rgb(palfile):
    """The 64 NES colours as RGB, from mach65's palette (its first 64)."""
    out = []
    for line in open(palfile):
        line = line.strip()
        if line:
            out.append(tuple(int(line[i:i + 2], 16) for i in (0, 2, 4)))
        if len(out) == 64:
            break
    return out


def lab(rgb):
    """A colour in CIE L*a*b*, where distances look like differences to
    the eye (plain RGB distance happily turns a green into a grey)."""
    def lin(c):
        c /= 255.0
        return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4
    r, g, b = (lin(c) for c in rgb)
    x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.9505
    y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.089
    f = lambda t: t ** (1 / 3) if t > 0.008856 else 7.787 * t + 16 / 116
    return (116 * f(y) - 16, 500 * (f(x) - f(y)), 200 * (f(y) - f(z)))


def nearest(rgb444, pal):
    """The NES colour nearest to a 12-bit RGB one. Columns $xD-$xF are
    blacks (and $0D is "blacker than black", which upsets some TVs), so
    black is always $0F."""
    want = lab((((rgb444 >> 8) & 15) * 17, ((rgb444 >> 4) & 15) * 17, (rgb444 & 15) * 17))
    best, bd = 0x0F, None
    for i, rgb in enumerate(pal):
        if (i & 15) >= 0x0D and i != 0x0F:
            continue
        d = sum((a - b) ** 2 for a, b in zip(want, lab(rgb)))
        if bd is None or d < bd:
            best, bd = i, d
    return best


def read_level(path):
    info, rows, inmap = {}, [], False
    for line in open(path):
        line = line.rstrip("\r\n")
        if inmap:
            rows.append(line)
            continue
        if not line.strip() or line.startswith("#"):
            continue
        k, _, v = line.partition(" ")
        if k == "map":
            inmap = True
        else:
            info[k] = v.strip()
    rows = (rows + [""] * 15)[:15]
    width = max(len(r) for r in rows)
    grid = [[T["EMPTY"]] * width for _ in range(15)]
    foes, start, cheese, goal = [], (3, 10), 0, False
    for r, row in enumerate(rows):
        for c, ch in enumerate(row):
            if ch == "M":
                start = (c, r)
            elif ch in FOES:
                foes.append((FOES[ch], c, r))
            else:
                name = MAPCH.get(ch)
                if name is None:
                    sys.exit("%s: row %d column %d: what is %r?" % (path, r, c, ch))
                grid[r][c] = T[name]
                cheese += name == "CHEESE"
                goal |= name == "GOAL"
    return info, width, grid, foes, start, cheese, goal


def pack(grid, width):
    """A level map, packed for the ROM. The game unpacks it into the
    cartridge RAM column by column, top to bottom (15 cells a column),
    so we pack it in that order. Most cells are empty sky, so:

        $00-$7F   one cell of this tile id
        $80-$FF   (byte - $7F) empty cells, 1 to 128

    Runs carry on from one column into the next."""
    cells = [grid[r][c] for c in range(width) for r in range(15)]
    out, i = [], 0
    while i < len(cells):
        if cells[i] == 0:
            n = 0
            while i < len(cells) and cells[i] == 0 and n < 128:
                n += 1
                i += 1
            out.append(0x7F + n)
        else:
            out.append(cells[i])
            i += 1
    return out


def main(data, fontfile, palfile, out):
    os.makedirs(out, exist_ok=True)
    tiles = read_zsp(os.path.join(data, "tiles.zsp"), False)
    sprites = read_zsp(os.path.join(data, "sprites.zsp"), True)
    assert [n for n, _ in tiles] == TILES, "tiles.zsp is not in the order the game expects"
    tiles_by_name = dict(tiles)

    # ---- the background half of the patterns ($0000) ----
    # 0: all sky. $20-$5F: the font (ASCII), for text. From $60: the
    # quarters of Mausrun's tiles, each pattern once (sky is pattern 0).
    bg = [pattern([[0] * 8] * 8)] * 256
    font = [l.split() for l in open(fontfile) if l.strip()]
    for g in range(64):                        # space to underscore
        bg[0x20 + g] = pattern([[int(b) for b in font[g * 8 + y]] for y in range(8)])
    # the status line's cheese: an icon with a flat bottom row, which is
    # where the sprite-0 hit happens (see src/main.c, "the status line")
    icon = ["........", "......33", "....3333", "..333333", "33333333",
            "33333333", "33333333", "33333333"]
    bg[0x01] = pattern([[int(c) if c != "." else 0 for c in r] for r in icon])
    # a heart for the status line, colour 3
    heart = ["........", ".33..33.", "33333333", "33333333", ".333333.",
             "..3333..", "...33...", "........"]
    bg[0x02] = pattern([[int(c) if c != "." else 0 for c in r] for r in heart])
    # a star for the status line
    star = ["...3....", "...3....", "3333333.", ".33333..", "..333...",
            ".33.33..", "3.....3.", "........"]
    bg[0x03] = pattern([[int(c) if c != "." else 0 for c in r] for r in star])

    seen = {bg[0]: 0}
    nextp = 0x60
    mt = []                                    # per tile: its four patterns
    for name, rows in tiles:
        idx = []
        for q in quarters(colour_tile(name, rows, tiles_by_name)):
            p = pattern(q)
            if p not in seen:
                assert nextp < 256, "too many background patterns"
                seen[p] = nextp
                bg[nextp] = p
                nextp += 1
            idx.append(seen[p])
        mt.append(idx)
    bg_used = nextp

    # ---- the sprite half ($1000) ----
    # Each 16 x 16 sprite is four 8 x 8 patterns, at 4n .. 4n+3 (top left,
    # top right, bottom left, bottom right). A sprite pixel is 0 (see-
    # through), 1 (the body) or 2 (the outline): the sprite's palette
    # says which colours those are, so a cat and the mouse can share art
    # and differ in colour.
    sp = [pattern([[0] * 8] * 8)] * 256
    sprite_names = []
    for n, (name, rows) in enumerate(sprites[:25]):
        img = [[{".": 0, "#": 1, "o": 2}[ch] for ch in r] for r in rows]
        for k, q in enumerate(quarters(img)):
            sp[4 * n + k] = pattern(q)
        sprite_names.append(name)
    # the things that pop out of ? boxes, as sprites: a tile's set pixels
    # (body), its clear ones see-through
    item_tiles = ["CHEESE", "FEATHER", "BUBBLE", "MAGNET", "BELL", "SNEAKER", "HEART", "STAR"]
    for k, name in enumerate(item_tiles):
        n = 25 + k
        img = [[1 if ch == "#" else 0 for ch in r] for r in tiles_by_name[name]]
        for j, q in enumerate(quarters(img)):
            sp[4 * n + j] = pattern(q)
        sprite_names.append("ITEM_" + name)
    # the moving plank: the PLATFORM tile's top eight rows as a sprite,
    # set pixels the outline colour (2), clear ones in its top three
    # rows the body colour (1), the rest see-through. Two of them side
    # by side make the 32-pixel plank.
    n = len(sprite_names)
    rows = tiles_by_name["PLATFORM"]
    img = [[2 if rows[y][x] == "#" else 1 if y < 3 else 0 for x in range(16)] for y in range(16)]
    for j, q in enumerate(quarters(img)):
        sp[4 * n + j] = pattern(q)
    sprite_names.append("PLANK")
    # sprite 0's pattern: one row of pixels, its bottom row (the hit)
    sp[0xFF] = pattern([[0] * 8] * 7 + [[1] * 8])
    # little things: a sparkle (FE), a "z" (FD)
    sp[0xFE] = pattern([[1 if (x, y) in ((3, 1), (3, 5), (1, 3), (5, 3), (3, 3)) else 0
                         for x in range(8)] for y in range(8)])
    zz = ["........", ".1111...", "...1....", "..1.....", ".1111...", "........", "........", "........"]
    sp[0xFD] = pattern([[int(c) if c != "." else 0 for c in r] for r in zz])

    open(os.path.join(out, "chr.bin"), "wb").write(b"".join(bg) + b"".join(sp))

    # ---- colours ----
    pal = nes_rgb(palfile)
    def theme_pal(lights):
        cols = [nearest(c, pal) for c in lights]
        # at night the sky and the dark can both land on black, and the
        # dark outlines would vanish: then the sky takes the darkest blue
        if cols[SKY] == cols[DARK]:
            cols[SKY] = 0x01 if cols[DARK] == 0x0F else 0x0F
        return cols

    # ---- the levels ----
    levels = sorted(f for f in os.listdir(os.path.join(data, "levels")) if f.endswith(".txt"))
    L = [read_level(os.path.join(data, "levels", f)) for f in levels]

    s, h = [], []
    s.append("; Maus Run for the NES -- data made by tools/mrconv.py from data/.")
    s.append("; Do not edit: change the art or the levels and run make.")
    s.append("")
    s.append(".export _mt_tl, _mt_tr, _mt_bl, _mt_br, _theme_tiles, _theme_day, _theme_night")
    s.append(".export _levels, _level_count, _spr_base")
    s.append("")
    s.append("; Tables the game uses all the time: in the bank that is always there.")
    s.append(".segment \"RODATA\"")
    s.append("")
    s.append("; Each of Mausrun's 16 x 16 tiles is four 8 x 8 background patterns:")
    s.append("; its top left, top right, bottom left and bottom right.")
    for k, lbl in enumerate(("_mt_tl", "_mt_tr", "_mt_bl", "_mt_br")):
        s.append("%s: .byte %s" % (lbl, ", ".join("$%02X" % m[k] for m in mt)))
    s.append("")
    s.append("; For each theme, the tile drawn for each tile id (the physics uses the id).")
    s.append("_theme_tiles:")
    for th in THEMES:
        sw = THEME_SWAP.get(th, {})
        s.append("    .byte %s   ; %s" % (", ".join(str(T[sw.get(n, n)]) for n in TILES), th))
    s.append("")
    s.append("; Each theme's four colours, as NES colour numbers: sky, dark, green, cream.")
    s.append("_theme_day:   .byte %s" % ", ".join("$%02X" % c for th in THEMES for c in theme_pal(LIGHTS_DAY[th])))
    s.append("_theme_night: .byte %s" % ", ".join("$%02X" % c for th in THEMES for c in theme_pal(LIGHTS_NIGHT[th])))
    s.append("")
    s.append("; The first pattern of each sprite (16 x 16: four patterns from there).")
    s.append("_spr_base: .byte %s" % ", ".join("$%02X" % (4 * i) for i in range(len(sprite_names))))
    s.append("")
    s.append("_level_count: .byte %d" % len(L))
    s.append("")
    s.append("; The levels: in bank 1, looked at only while one is unpacked (world.c).")
    s.append(".segment \"LEVELS\"")
    total = 0
    for i, (info, width, grid, foes, start, cheese, goal) in enumerate(L):
        n = i + 1
        rle = pack(grid, width)
        total += len(rle)
        s.append("; ---- level %d: %s (%s, %d columns, %d bytes packed) ----" % (n, info.get("name", "?"), info.get("theme", "meadow"), width, len(rle)))
        s.append("lv%d_name: .byte \"%s\", 0" % (n, info.get("name", "?").upper()))
        s.append("lv%d_foes: .byte %s" % (n, ", ".join("%d,%d,%d" % f for f in foes) or "0"))
        s.append("lv%d_map:" % n)
        for k in range(0, len(rle), 24):
            s.append("    .byte %s" % ",".join("$%02X" % b for b in rle[k:k + 24]))
    s.append("")
    s.append("; The levels, as C's level_t (gen_data.h).")
    s.append("_levels:")
    for i, (info, width, grid, foes, start, cheese, goal) in enumerate(L):
        n = i + 1
        night = 1 if info.get("time", "day") == "night" else 0
        s.append("    .word lv%d_map" % n)
        s.append("    .byte %d, %d, %d, %d" % (width, start[0], start[1], len(foes)))
        s.append("    .word lv%d_foes" % n)
        s.append("    .byte %d, %d, %d" % (cheese, THEMES.index(info.get("theme", "meadow")), (1 if goal else 0) | (night << 1)))
        s.append("    .word lv%d_name" % n)
    s.append("; %d bytes of packed maps in all" % total)
    open(os.path.join(out, "gen_data.s"), "w").write("\n".join(s) + "\n")

    h.append("/* Maus Run for the NES -- made by tools/mrconv.py from data/. Do not edit. */")
    h.append("#ifndef GEN_DATA_H")
    h.append("#define GEN_DATA_H")
    h.append("")
    h.append("/* Mausrun's tile ids, as its levels store them */")
    for i, n in enumerate(TILES):
        h.append("#define T_%s %d" % (n, i))
    h.append("#define T_COUNT %d" % len(TILES))
    h.append("")
    h.append("/* the sprites: the first of each one's four patterns is spr_base[S_...] */")
    for i, n in enumerate(sprite_names):
        h.append("#define S_%s %d" % (n, i))
    h.append("#define P_SPRITE0 0xFF   /* the status line's split: one row of pixels */")
    h.append("#define P_SPARKLE 0xFE")
    h.append("#define P_ZZZ 0xFD")
    h.append("")
    h.append("/* the status line's patterns (background) */")
    h.append("#define P_ICON_CHEESE 0x01")
    h.append("#define P_ICON_HEART 0x02")
    h.append("#define P_ICON_STAR 0x03")
    h.append("")
    h.append("enum { FOE_CAT, FOE_SLEEPER, FOE_FROG, FOE_OWL };")
    h.append("enum { THEME_MEADOW, THEME_GARDEN, THEME_KITCHEN, THEME_ROOFS };")
    h.append("")
    h.append("/* A level, as gen_data.s lays it out (cc65 packs structs: no gaps). */")
    h.append("typedef struct {")
    h.append("    const unsigned char *map;          /* packed: see world.c, level_unpack() */")
    h.append("    unsigned char width;               /* columns, 16 pixels each */")
    h.append("    unsigned char start_c, start_r;    /* where the mouse starts */")
    h.append("    unsigned char nfoes;")
    h.append("    const unsigned char *foes;         /* nfoes x (kind, column, row) */")
    h.append("    unsigned char cheese;              /* how many there are */")
    h.append("    unsigned char theme;               /* THEME_ */")
    h.append("    unsigned char flags;               /* LF_ */")
    h.append("    const char *name;")
    h.append("} level_t;")
    h.append("#define LF_GOAL 1    /* it has a cheese wheel (else: run to its end) */")
    h.append("#define LF_NIGHT 2   /* it is played at night */")
    h.append("")
    h.append("extern const level_t levels[];   /* in bank 1 */")
    h.append("extern const unsigned char level_count;")
    h.append("extern const unsigned char mt_tl[], mt_tr[], mt_bl[], mt_br[];")
    h.append("extern const unsigned char theme_tiles[];   /* [theme * T_COUNT + id] */")
    h.append("extern const unsigned char theme_day[], theme_night[];   /* [theme * 4 + colour] */")
    h.append("extern const unsigned char spr_base[];")
    h.append("")
    h.append("#endif")
    open(os.path.join(out, "gen_data.h"), "w").write("\n".join(h) + "\n")
    print("mrconv: %d tiles in %d background patterns, %d sprites, %d levels" % (len(tiles), bg_used - 0x60, len(sprite_names), len(L)))


if __name__ == "__main__":
    main(*sys.argv[1:5])
