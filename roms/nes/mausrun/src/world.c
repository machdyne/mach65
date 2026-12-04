/*
 * Maus Run for the NES -- the level: its map, and drawing it.
 *
 * The map lives in the cartridge's 8 KB of RAM at $6000 (the NES itself
 * has only 2 KB, and a level is up to 160 x 15 cells). It is unpacked
 * there from the ROM when the level starts, and the game changes it as
 * it is played: a cheese taken is a cell set to empty, and so on.
 *
 * The screen is two nametables side by side, 64 cells of 8 pixels:
 * 512 pixels, or 32 of the map's 16-pixel columns. The view is 256
 * pixels wide, so there are always some columns to spare on either
 * side, and as the camera moves the game draws the next map column
 * into the spare ones, out of sight, one column a frame at most. The
 * PPU wraps around: map column c always goes to the same place,
 * column c % 32 of the 512 pixels, overwriting the column 32 before.
 *
 * Every map cell is drawn as four 8 x 8 background patterns, picked by
 * mt_tl/mt_tr/mt_bl/mt_br (tools/mrconv.py made them). The whole level
 * is in one palette, so the attribute tables are left at zero.
 *
 * The top two rows of the screen are the status line (status.c); map
 * row 0 is under it. Map row r is on nametable rows 2r and 2r + 1.
 *
 * Sources: NESDEV-PPU (nametables, attribute tables, scrolling,
 * palettes), NESDEV-MAP (MMC1: mirroring, banks); MAUSRUN (level.c,
 * mausrun.c's colour bands).
 */
#include "game.h"

const level_t *lv;
u8 level_no;
u16 world_w;
u16 cam_x;
u8 night;
u16 probe_x, probe_y;

static const u8 *look;          /* the theme's tile for each tile id */

/* column.s */
extern const u8 *col_src, *col_look;
extern u8 col_l, col_r;
#pragma zpsym ("col_src")
#pragma zpsym ("col_look")
#pragma zpsym ("col_l")
#pragma zpsym ("col_r")
void column_bytes(void);
static u8 col_lo, col_hi;       /* the map columns now in the nametables */

/* Which tiles stop you, and which you take by running into them. */
const u8 solid[T_COUNT] = {
    0, 1, 1, 1, 0, 1, 0, 1, 1, 0, 0, 1, 1, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
};
const u8 takeable[T_COUNT] = {
    0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0
};

u8 probe(void)
{
    if (probe_y >= ROWS * TILE || probe_x >= world_w) return T_EMPTY;
    return MAP[(probe_x & 0xFFF0) | ((u8)probe_y >> 4)];
}

/* The levels are in bank 1 of the ROM (mausrun.cfg), which is in view
 * only while this code -- in bank 3, which is always there -- has it
 * switched in. So what the game needs while it plays is copied out:
 * the level's numbers, its foes, its name. */
static level_t cur;
static u8 cur_foes[MAX_FOES * 3];
static char cur_name[32];

void level_select(void)
{
    u8 i;
    prg_bank(1);
    cur = levels[level_no];
    for (i = 0; i < sizeof cur_foes; ++i) cur_foes[i] = cur.foes[i];
    for (i = 0; i < sizeof cur_name - 1 && cur.name[i]; ++i) cur_name[i] = cur.name[i];
    cur_name[i] = 0;
    prg_bank(0);
    cur.foes = cur_foes;
    cur.name = cur_name;
    lv = &cur;
    world_w = (u16)lv->width << 4;
    night = lv->flags & LF_NIGHT;
    look = theme_tiles + lv->theme * T_COUNT;
}

/* Unpack the level into the cartridge RAM. tools/mrconv.py's pack()
 * says how it is packed: a byte $00-$7F is one cell, $80-$FF a run of
 * (byte - $7F) empty cells. */
void level_load(void)
{
    const u8 *src;
    u8 *dst = MAP;
    u8 c, r, run = 0, b;

    level_select();
    prg_bank(1);
    src = levels[level_no].map;
    for (c = 0; c < lv->width; ++c) {
        for (r = 0; r < ROWS; ++r) {
            if (run) {
                --run;
                b = T_EMPTY;
            } else {
                b = *src++;
                if (b & 0x80) {
                    run = b - 0x80;     /* this cell and run more */
                    b = T_EMPTY;
                }
            }
            *dst++ = b;
        }
        *dst++ = T_EMPTY;               /* the spare 16th */
    }
    prg_bank(0);
}

/* The level's colours: four background palettes and four for sprites.
 *   background 0   the level: sky, dark, green, cream
 *   background 1   text: the same, but the text colour (1) is dark by
 *                  day and cream by night, so it can be read
 *   sprites (colour 0 of a sprite palette is see-through):
 *   0  the mouse, owls, sparkles: cream, outlined dark
 *   1  cats: dark, outlined dark
 *   2  frogs: green, outlined dark
 *   3  presents, planks: cream and dark */
void palette_load(void)
{
    const u8 *t = (night ? theme_night : theme_day) + (lv->theme << 2);
    u8 sky = t[0], dark = t[1], green = t[2], cream = t[3];
    u8 *p = vbuf + vbuf_len;
    /* Through the NMI's list, not straight to the PPU: with rendering
     * off, the PPU shows whatever colour its address points at, so
     * writing the palette while the picture is being drawn paints
     * stripes across it. In vertical blank nobody sees. */
    p[0] = 0x3F; p[1] = 0x00; p[2] = 32;
    p[3] = sky; p[4] = dark; p[5] = green; p[6] = cream;
    p[7] = sky; p[8] = night ? cream : dark; p[9] = green; p[10] = cream;
    p[11] = sky; p[12] = dark; p[13] = green; p[14] = cream;
    p[15] = sky; p[16] = dark; p[17] = green; p[18] = cream;
    p[19] = sky; p[20] = cream; p[21] = dark; p[22] = green;
    p[23] = sky; p[24] = dark; p[25] = dark; p[26] = cream;
    p[27] = sky; p[28] = green; p[29] = dark; p[30] = cream;
    p[31] = sky; p[32] = cream; p[33] = dark; p[34] = green;
    p[35] = 0;
    vbuf_len += 35;
}

/* A map column's 56 patterns: its left 8 pixels top to bottom (map
 * rows 1-14, two patterns each), then its right 8 pixels. */
static u8 colbuf[56];
static void column_make(u8 c)
{
    const u8 *m = MAP + ((u16)c << 4) + 1;
    u8 r, t, *o = colbuf;
    for (r = 1; r < ROWS; ++r) {
        t = look[*m++];
        o[0] = mt_tl[t];
        o[1] = mt_bl[t];
        o[28] = mt_tr[t];
        o[29] = mt_br[t];
        o += 2;
    }
}

/* Where map column c, row 1, is in the PPU's memory. */
static u16 column_adr(u8 c)
{
    return ((c & 16) ? 0x2400 : 0x2000) + 64 + ((c & 15) << 1);
}

static void column_direct(u8 c)
{
    u16 a = column_adr(c);
    u8 i;
    column_make(c);
    vram_adr(a);
    for (i = 0; i < 28; ++i) vram_put(colbuf[i]);
    ++a;
    vram_adr(a);
    for (i = 28; i < 56; ++i) vram_put(colbuf[i]);
}

/* One entry in the NMI's list: address, count -- the bytes follow. */
static void vb_entry(u16 a, u8 n)
{
    u8 i = vbuf_len;
    vbuf[i] = a >> 8;
    vbuf[i + 1] = (u8)a;
    vbuf[i + 2] = n;
    vbuf_len = i + 3;
}

/* A column for the NMI to write: two entries, each going down the
 * screen, the patterns put straight into its list by column_bytes()
 * (column.s, in assembly: this runs often enough to matter). */
static void column_queue(u8 c)
{
    u16 a = column_adr(c);
    col_src = MAP + ((u16)c << 4) + 1;
    col_look = look;
    vb_entry(a | 0x8000, 28);           /* bit 15: down the column */
    col_l = vbuf_len;                   /* the left 8 pixels' bytes */
    col_r = col_l + 31;                 /* the right's, after their header */
    vbuf_len = col_r - 3;
    vb_entry((a + 1) | 0x8000, 28);
    column_bytes();
    vbuf_len = col_r;
    vbuf[col_r] = 0;
}

/* The camera: the mouse in the middle, but never past either end. */
void camera_follow(void)
{
    s16 t = (s16)(m_x >> 4) + MOUSE_W / 2 - VIEW_W / 2;
    if (t < 0) t = 0;
    if (t > (s16)(world_w - VIEW_W)) t = world_w - VIEW_W;
    cam_x = t;
    scroll_x = cam_x;           /* the NMI uses bit 8 for the nametable */
}

/* The columns there should be: from 6 left of the view to 6 right. */
#define AHEAD 22

/* The whole view, with the PPU off: the status line's two rows are
 * left alone. */
void world_draw(void)
{
    u8 c0 = cam_x >> 4, c;
    col_lo = c0 > 6 ? c0 - 6 : 0;
    col_hi = c0 + AHEAD;
    if (col_hi >= lv->width) col_hi = lv->width - 1;
    PPU_CTRL = CTRL_SPR1000 | CTRL_INC32;
    for (c = col_lo; ; ++c) {
        column_direct(c);
        if (c == col_hi) break;
    }
    PPU_CTRL = CTRL_SPR1000;
}

/* Changed cells waiting to be redrawn. */
#define REDRAW_MAX 8
static u8 redraw_c[REDRAW_MAX], redraw_r[REDRAW_MAX], redraw_n;

void set_tile(u8 c, u8 r, u8 t)
{
    MAP[((u16)c << 4) | r] = t;
    if (r && c >= col_lo && c <= col_hi && redraw_n < REDRAW_MAX) {
        redraw_c[redraw_n] = c;
        redraw_r[redraw_n] = r;
        ++redraw_n;
    }
}

/* Each frame: a new column if the camera needs one, and the changed
 * cells, as far as this frame's budget goes. */
void world_update(void)
{
    u8 c0 = cam_x >> 4, j, t, c, r;
    u16 a;

    if (col_hi + 1 < lv->width && col_hi < c0 + AHEAD) {
        ++col_hi;
        column_queue(col_hi);
        if (col_hi - col_lo > 31) col_lo = col_hi - 31;
    } else if (col_lo > 0 && col_lo + 6 > c0) {
        --col_lo;
        column_queue(col_lo);
        if (col_hi - col_lo > 31) col_hi = col_lo + 31;
    }

    while (redraw_n && vbuf_len + 10 <= VBUF_BUDGET) {
        --redraw_n;
        c = redraw_c[redraw_n];
        r = redraw_r[redraw_n];
        if (c < col_lo || c > col_hi) continue;     /* scrolled away */
        t = look[MAP[((u16)c << 4) | r]];
        a = column_adr(c) + ((u16)(r - 1) << 6);
        vb_entry(a, 2);
        j = vbuf_len;
        vbuf[j] = mt_tl[t];
        vbuf[j + 1] = mt_tr[t];
        vbuf_len = j + 2;
        vb_entry(a + 32, 2);
        j = vbuf_len;
        vbuf[j] = mt_bl[t];
        vbuf[j + 1] = mt_br[t];
        vbuf_len = j + 2;
        vbuf[j + 2] = 0;
    }
}
