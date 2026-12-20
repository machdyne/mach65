/*
 * mach65 -- the SNES model's picture unit: its registers, VRAM, CGRAM
 * and OAM, and a line of picture at a time.
 *
 * So far: backgrounds in modes 0 to 4 (2, 4 and 8 bits a pixel, 8x8
 * and 16x16 tiles, every map size, scrolling, flips, both priorities,
 * mode 1's BG3 in front), sprites (all sizes, 32 on a line and 34
 * slivers of 8, flips, priorities), the main and sub screens, the
 * two windows and the colour window, colour maths (adding or
 * subtracting the sub screen or the fixed colour, halving, the
 * clip to black), mode 7 (the matrix, the flips, what lies outside the
 * plane), brightness and forced blank. Not yet: mosaic,
 * offset-per-tile (modes 2, 4, 6), modes 5 and 6, mode 7's EXTBG,
 * high resolution, interlace, direct colour.
 *
 * Colour maths as made here: the main screen's dot is clipped to black
 * where CGWSEL's bits 7-6 say (by the colour window); where bits 5-4
 * allow it and CGADSUB has the main dot's layer (sprites: palettes 4-7
 * only), the sub screen's dot (or, with CGWSEL bit 1 clear, or where
 * the sub screen shows only its backdrop, the fixed colour) is added
 * or subtracted, a component at a time; halved if CGADSUB bit 6 says,
 * but not against the fixed colour in place of a backdrop, nor on a
 * dot clipped to black; then held to 0-31.
 *
 * A line is made all at once, at h = 88 of its own line, from the
 * registers as they are then (snes.c); until h = 1096 the memories
 * then take no writes, and VRAM's read latch is not filled (the
 * gateware's drawing has both of VRAM's ports). Line V of the frame (1 to 224,
 * or 239) shows background row V + the vertical scroll, and sprites
 * whose Y is V - 1 or less, so a sprite sits one line lower than the
 * background row of the same number.
 *
 * Sources: SNESDEV (the PPU register page; backgrounds, tiles, sprites
 * and their priorities as the wiki describes them).
 */
#include <string.h>
#include "snes.h"

/* ---- VRAM's address, as VMAIN turns it ---- */
static uint16_t vremap(snes_ppu_t *p, uint16_t a)
{
    switch ((p->vmain >> 2) & 3) {
    case 1: return (a & 0xff00) | ((a & 0x001f) << 3) | ((a >> 5) & 7);
    case 2: return (a & 0xfe00) | ((a & 0x003f) << 3) | ((a >> 6) & 7);
    case 3: return (a & 0xfc00) | ((a & 0x007f) << 3) | ((a >> 7) & 7);
    }
    return a;
}
static void vinc(snes_ppu_t *p)
{
    static const uint16_t step[4] = { 1, 32, 128, 128 };
    p->vaddr = (p->vaddr + step[p->vmain & 3]) & 0x7fff;
}

void snes_ppu_reset(snes_t *s)
{
    snes_ppu_t *p = &s->ppu;
    memset(p, 0, sizeof *p);
    p->inidisp = 0x80;      /* forced blank until the program says */
}

void snes_ppu_latch(snes_t *s)
{
    snes_ppu_t *p = &s->ppu;
    p->oph = (uint16_t)(s->h >> 2);
    p->opv = (uint16_t)s->v;
    p->latched = 1;
}

/* the line being drawn (snes.c: from h = 88 to 1096) takes the memories */
static int drawing(snes_t *s) { return s->ppu.drawing && s->h >= 88 && s->h < 1096; }
static int blanking(snes_t *s) { return (s->vblank || (s->ppu.inidisp & 0x80)) && !drawing(s); }

void snes_ppu_wr(snes_t *s, uint8_t r, uint8_t d)
{
    snes_ppu_t *p = &s->ppu;
    switch (r) {
    case 0x00: p->inidisp = d; break;
    case 0x01: p->obsel = d; break;
    case 0x02: p->oamreload = (p->oamreload & 0x100) | d; p->oamaddr = p->oamreload << 1; break;
    case 0x03: p->oamreload = (p->oamreload & 0xff) | ((d & 1) << 8); p->oam_prio = d >> 7; p->oamaddr = p->oamreload << 1; break;
    case 0x04: {
        uint16_t a = p->oamaddr & 0x3ff;
        if (a >= 512) { if (blanking(s)) p->oam[512 + (a & 31)] = d; }
        else if (!(a & 1)) p->oam_lsb = d;
        else if (blanking(s)) { p->oam[a - 1] = p->oam_lsb; p->oam[a] = d; }
        p->oamaddr = (p->oamaddr + 1) & 0x3ff;
        break; }
    case 0x05: p->bgmode = d; break;
    case 0x06: p->mosaic = d; break;
    case 0x07: case 0x08: case 0x09: case 0x0a: p->bgsc[r - 7] = d; break;
    case 0x0b: p->bgnba[0] = d; break;
    case 0x0c: p->bgnba[1] = d; break;
    case 0x0d: case 0x0f: case 0x11: case 0x13: {
        int n = (r - 0x0d) >> 1;
        p->hofs[n] = ((d << 8) | (p->ofs_latch & ~7) | (p->hofs_latch & 7)) & 0x3ff;
        p->ofs_latch = d; p->hofs_latch = d;
        if (r == 0x0d) { p->m7hofs = (int16_t)((((d << 8) | p->m7_latch) & 0x1fff) << 3) >> 3; p->m7_latch = d; }
        break; }
    case 0x0e: case 0x10: case 0x12: case 0x14: {
        int n = (r - 0x0e) >> 1;
        p->vofs[n] = ((d << 8) | p->ofs_latch) & 0x3ff;
        p->ofs_latch = d;
        if (r == 0x0e) { p->m7vofs = (int16_t)((((d << 8) | p->m7_latch) & 0x1fff) << 3) >> 3; p->m7_latch = d; }
        break; }
    case 0x15: p->vmain = d; break;
    case 0x16: p->vaddr = (p->vaddr & 0x7f00) | d; if (!drawing(s)) p->vlatch = p->vram[vremap(p, p->vaddr)]; break;
    case 0x17: p->vaddr = (p->vaddr & 0x00ff) | ((d & 0x7f) << 8); if (!drawing(s)) p->vlatch = p->vram[vremap(p, p->vaddr)]; break;
    case 0x18: case 0x19: {
        uint16_t a = vremap(p, p->vaddr);
        if (blanking(s)) {
            if (r == 0x18) p->vram[a] = (p->vram[a] & 0xff00) | d;
            else p->vram[a] = (p->vram[a] & 0x00ff) | (d << 8);
        }
        if ((r == 0x19) == !!(p->vmain & 0x80)) vinc(p);
        break; }
    case 0x1a: p->m7sel = d; break;
    case 0x1b: case 0x1c: case 0x1d: case 0x1e:
        p->m7[r - 0x1b] = (int16_t)((d << 8) | p->m7_latch);
        if (r == 0x1c) p->m7b_last = d;
        p->m7_latch = d;
        break;
    case 0x1f: p->m7x = (int16_t)(((d << 8) | p->m7_latch) << 3) >> 3; p->m7_latch = d; break;
    case 0x20: p->m7y = (int16_t)(((d << 8) | p->m7_latch) << 3) >> 3; p->m7_latch = d; break;
    case 0x21: p->cgaddr = d; p->cg_hi = 0; break;
    case 0x22:
        if (!p->cg_hi) { p->cg_lsb = d; p->cg_hi = 1; }
        else { if (!drawing(s)) p->cgram[p->cgaddr] = ((d & 0x7f) << 8) | p->cg_lsb; p->cgaddr++; p->cg_hi = 0; }
        break;
    case 0x23: case 0x24: case 0x25: p->wsel[r - 0x23] = d; break;
    case 0x26: case 0x27: case 0x28: case 0x29: p->wh[r - 0x26] = d; break;
    case 0x2a: p->wbglog = d; break;
    case 0x2b: p->wobjlog = d; break;
    case 0x2c: p->tm = d; break;
    case 0x2d: p->ts = d; break;
    case 0x2e: p->tmw = d; break;
    case 0x2f: p->tsw = d; break;
    case 0x30: p->cgwsel = d; break;
    case 0x31: p->cgadsub = d; break;
    case 0x32:
        if (d & 0x20) p->coldata = (p->coldata & ~0x001f) | (d & 0x1f);
        if (d & 0x40) p->coldata = (p->coldata & ~0x03e0) | ((d & 0x1f) << 5);
        if (d & 0x80) p->coldata = (p->coldata & ~0x7c00) | ((d & 0x1f) << 10);
        break;
    case 0x33: p->setini = d; break;
    }
}

uint8_t snes_ppu_rd(snes_t *s, uint8_t r)
{
    snes_ppu_t *p = &s->ppu;
    uint8_t v;
    switch (r) {
    case 0x34: case 0x35: case 0x36: {
        int32_t m = (int32_t)p->m7[0] * (int8_t)p->m7b_last;
        return (uint8_t)(m >> (8 * (r - 0x34))); }
    case 0x37: snes_ppu_latch(s); return s->mdr;
    case 0x38: {
        uint16_t a = p->oamaddr & 0x3ff;
        v = a >= 512 ? p->oam[512 + (a & 31)] : p->oam[a];
        p->oamaddr = (p->oamaddr + 1) & 0x3ff;
        return v; }
    case 0x39: case 0x3a:
        v = r == 0x39 ? p->vlatch & 0xff : p->vlatch >> 8;
        if ((r == 0x3a) == !!(p->vmain & 0x80)) { if (!drawing(s)) p->vlatch = p->vram[vremap(p, p->vaddr)]; vinc(p); }
        return v;
    case 0x3b:
        if (!p->cg_hi) { p->cg_hi = 1; return p->cgram[p->cgaddr] & 0xff; }
        v = (p->cgram[p->cgaddr] >> 8) | (s->mdr & 0x80);
        p->cgaddr++; p->cg_hi = 0;
        return v;
    case 0x3c: v = p->oph_hi ? ((p->oph >> 8) & 1) | (s->mdr & 0xfe) : p->oph & 0xff; p->oph_hi ^= 1; return v;
    case 0x3d: v = p->opv_hi ? ((p->opv >> 8) & 1) | (s->mdr & 0xfe) : p->opv & 0xff; p->opv_hi ^= 1; return v;
    case 0x3e: return p->stat_over | (s->mdr & 0x10) | 1;
    case 0x3f:
        v = (s->field << 7) | (p->latched << 6) | (s->mdr & 0x20) | 3;
        p->latched = 0; p->oph_hi = p->opv_hi = 0;
        return v;
    }
    return s->mdr;
}

/* ---- a line of picture ---- */

/* each mode's backgrounds: bits a pixel (0: none) */
static const uint8_t bpp_of[8][4] = {
    { 2, 2, 2, 2 }, { 4, 4, 2, 0 }, { 4, 4, 0, 0 }, { 8, 4, 0, 0 },
    { 8, 2, 0, 0 }, { 0, 0, 0, 0 }, { 0, 0, 0, 0 }, { 0, 0, 0, 0 } };

/* the order layers are in front of each other, front first: 0-3 BG1-4,
 * 4-7 sprites of priority 0-3, each with the priority bit it needs
 * (layer | prio << 3), 0xff ends */
static const uint8_t order0[] = { 4+3, 0|8, 1|8, 4+2, 0, 1, 4+1, 2|8, 3|8, 4+0, 2, 3, 0xff };
static const uint8_t order1[] = { 4+3, 0|8, 1|8, 4+2, 0, 1, 4+1, 2|8, 4+0, 2, 0xff };
static const uint8_t order1h[] = { 2|8, 4+3, 0|8, 1|8, 4+2, 0, 1, 4+1, 4+0, 2, 0xff };
static const uint8_t order2[] = { 4+3, 0|8, 4+2, 1|8, 4+1, 0, 4+0, 1, 0xff };
static const uint8_t order7[] = { 4+3, 4+2, 4+1, 0, 4+0, 0xff };

/* mode 7's background on line V: 128 x 128 tiles of 8 x 8 dots, 8 bits
 * a dot; the map in VRAM's low bytes (words 0-3FFFh), the tiles' dots in
 * the high bytes (word tile * 64 + row * 8 + column). Each dot's place
 * in the 1024 x 1024 plane is the matrix (A B / C D, 8.8) times the
 * screen dot's place less the centre (M7X, M7Y), plus the centre; the
 * scroll moved by the centre is held to 10 bits signed, and the line's
 * starting products lose their low six bits (as the register
 * descriptions say of the real one). Outside the plane: M7SEL bits 7-6:
 * 0-1 the plane repeats, 2 nothing, 3 tile 0's dots. */
static int m7clip(int v) { return (v & 0x2000) ? (v | ~0x3ff) : (v & 0x3ff); }
static void m7_line(snes_t *s, int V, uint8_t *pix, uint8_t *pri)
{
    snes_ppu_t *p = &s->ppu;
    int a = p->m7[0], b = p->m7[1], c = p->m7[2], d = p->m7[3];
    int cx = p->m7x, cy = p->m7y, y = V - 1, x, over = p->m7sel >> 6;
    int ox = m7clip(p->m7hofs - cx), oy = m7clip(p->m7vofs - cy);
    int32_t xs, ys;
    if (p->m7sel & 2) y = 255 - y;
    xs = ((a * ox) & ~63) + ((b * oy) & ~63) + ((b * y) & ~63) + (cx << 8);
    ys = ((c * ox) & ~63) + ((d * oy) & ~63) + ((d * y) & ~63) + (cy << 8);
    for (x = 0; x < 256; x++) {
        int sx = (p->m7sel & 1) ? 255 - x : x;
        int32_t X = xs + a * sx, Y = ys + c * sx;
        int px = X >> 8, py = Y >> 8, tile, col;
        int out = (px & ~0x3ff) || (py & ~0x3ff);
        if (out && over == 2) { pix[x] = 0; pri[x] = 0; continue; }
        if (out && over == 3) tile = 0;
        else tile = p->vram[(((py & 0x3ff) >> 3) << 7) | ((px & 0x3ff) >> 3)] & 0xff;
        col = p->vram[(tile << 6) | ((py & 7) << 3) | (px & 7)] >> 8;
        pix[x] = (uint8_t)col; pri[x] = 0;
    }
}

/* a window's answer at dot x for layer n (0-3 BG1-4, 4 sprites, 5 the colour window) */
static int window(const snes_ppu_t *p, int n, int x)
{
    int sel = (p->wsel[n >> 1] >> ((n & 1) * 4)) & 15;
    int lg = n < 4 ? (p->wbglog >> (n * 2)) & 3 : (p->wobjlog >> ((n - 4) * 2)) & 3;
    int w1 = ((x >= p->wh[0] && x <= p->wh[1]) ^ (sel & 1)) & 1;
    int w2 = ((x >= p->wh[2] && x <= p->wh[3]) ^ ((sel >> 2) & 1)) & 1;
    int e1 = (sel >> 1) & 1, e2 = (sel >> 3) & 1;
    if (!e1 && !e2) return 0;
    if (!e2) return w1;
    if (!e1) return w2;
    switch (lg) {
    case 0: return w1 | w2;
    case 1: return w1 & w2;
    case 2: return w1 ^ w2;
    }
    return !(w1 ^ w2);
}

/* one background's line: colour index (0 transparent) and priority */
static void bg_line(snes_t *s, int n, int bpp, int V, uint8_t *pix, uint8_t *pri)
{
    snes_ppu_t *p = &s->ppu;
    int big = (p->bgmode >> (4 + n)) & 1, tsz = big ? 16 : 8;
    uint16_t mapbase = (p->bgsc[n] & 0xfc) << 8;
    uint16_t chrbase = ((p->bgnba[n >> 1] >> ((n & 1) * 4)) & 15) << 12;
    int wide = p->bgsc[n] & 1, tall = (p->bgsc[n] >> 1) & 1;
    int y = (V + p->vofs[n]) & 0x3ff;
    int x;
    for (x = 0; x < 256; x++) {
        int bx = (x + p->hofs[n]) & 0x3ff;
        int tx = bx / tsz, ty = y / tsz;
        int scx = (tx >> 5) & wide, scy = (ty >> 5) & tall;
        uint16_t ma = mapbase + ((tx & 31) | ((ty & 31) << 5)) + (scx ? 0x400 : 0) + (scy ? (wide ? 0x800 : 0x400) : 0);
        uint16_t e = p->vram[ma & 0x7fff];
        int ch = e & 0x3ff, pal = (e >> 10) & 7, pr = (e >> 13) & 1, hf = (e >> 14) & 1, vf = e >> 15;
        int px = bx % tsz, py = y % tsz, row, col, c = 0, k;
        if (hf) px = tsz - 1 - px;
        if (vf) py = tsz - 1 - py;
        if (big) { ch += (px >> 3) + ((py >> 3) << 4); }
        row = py & 7; col = px & 7;
        {
            uint16_t ta = chrbase + (uint16_t)((ch & 0x3ff) * (bpp * 4));
            for (k = 0; k < bpp; k += 2) {
                uint16_t w = p->vram[(ta + row + k * 4) & 0x7fff];
                c |= ((w >> (7 - col)) & 1) << k;
                c |= ((w >> (15 - col)) & 1) << (k + 1);
            }
        }
        if (c) {
            int idx;
            if (bpp == 8) idx = c;
            else if (bpp == 4) idx = pal * 16 + c;
            else idx = ((p->bgmode & 7) == 0 ? n * 32 : 0) + pal * 4 + c;
            pix[x] = (uint8_t)idx; pri[x] = (uint8_t)pr;
        } else { pix[x] = 0; pri[x] = 0; }
    }
}

static const uint8_t spr_w[8][2] = { {8,16}, {8,32}, {8,64}, {16,32}, {16,64}, {32,64}, {16,32}, {16,32} };
static const uint8_t spr_h[8][2] = { {8,16}, {8,32}, {8,64}, {16,32}, {16,64}, {32,64}, {32,64}, {32,32} };

/* the sprites' line: colour index (0 transparent; else 128-255) and priority */
static void obj_line(snes_t *s, int V, uint8_t *pix, uint8_t *pri)
{
    snes_ppu_t *p = &s->ppu;
    int sz = p->obsel >> 5, first = p->oam_prio ? (p->oamreload >> 1) & 127 : 0;
    uint16_t base = (p->obsel & 7) << 13, gap = ((p->obsel >> 3) & 3) + 1;
    int found[32], nf = 0, i, slivers = 0;
    memset(pix, 0, 256);
    memset(pri, 0, 256);
    for (i = 0; i < 128; i++) {
        int n = (first + i) & 127;
        uint8_t hi = p->oam[512 + (n >> 2)] >> ((n & 3) * 2);
        int large = (hi >> 1) & 1, w = spr_w[sz][large], h = spr_h[sz][large];
        int x = p->oam[n * 4] | ((hi & 1) << 8), y = p->oam[n * 4 + 1];
        int row = (V - 1 - y) & 0xff;
        if (x >= 256) x -= 512;
        if (row >= h) continue;
        if (x <= -w) continue;
        if (nf == 32) { p->stat_over |= 0x40; break; }
        found[nf++] = n;
    }
    /* draw the last found first, so the first is in front */
    for (i = nf - 1; i >= 0; i--) {
        int n = found[i];
        uint8_t hi = p->oam[512 + (n >> 2)] >> ((n & 3) * 2);
        int large = (hi >> 1) & 1, w = spr_w[sz][large], h = spr_h[sz][large];
        int x = p->oam[n * 4] | ((hi & 1) << 8), y = p->oam[n * 4 + 1];
        uint8_t t = p->oam[n * 4 + 2], at = p->oam[n * 4 + 3];
        int row = (V - 1 - y) & 0xff, col;
        if (x >= 256) x -= 512;
        if (at & 0x80) row = h - 1 - row;
        for (col = 0; col < w; col += 8) {
            int sx = x + ((at & 0x40) ? w - 8 - col : col), k;
            uint8_t tile = (uint8_t)(((t >> 4) + (row >> 3)) << 4 | ((t + (col >> 3)) & 15));
            uint16_t ta = base + ((at & 1) ? gap << 12 : 0) + tile * 16 + (row & 7);
            uint16_t w0, w1;
            if (sx <= -8 || sx >= 256) continue;
            if (++slivers > 34) { p->stat_over |= 0x80; continue; }
            w0 = p->vram[ta & 0x7fff]; w1 = p->vram[(ta + 8) & 0x7fff];
            for (k = 0; k < 8; k++) {
                int b = (at & 0x40) ? k : 7 - k;
                int c = ((w0 >> b) & 1) | (((w0 >> (b + 8)) & 1) << 1) | (((w1 >> b) & 1) << 2) | (((w1 >> (b + 8)) & 1) << 3);
                int px = sx + k;
                if (c && px >= 0 && px < 256) { pix[px] = (uint8_t)(128 + ((at >> 1) & 7) * 16 + c); pri[px] = (at >> 4) & 3; }
            }
        }
    }
}

void snes_ppu_line(snes_t *s, int V)
{
    snes_ppu_t *p = &s->ppu;
    uint16_t *out = s->fb[V - 1];
    uint8_t bp[4][256], bq[4][256], op[256], oq[256];
    int mode = p->bgmode & 7, n, x, bright = p->inidisp & 15;
    const uint8_t *ord;
    if (V == 1) p->stat_over = 0;
    p->drawing = !(p->inidisp & 0x80);
    if (!p->drawing) { memset(out, 0, 256 * 2); if (s->hook_line) s->hook_line(s->hook_ctx, V, out); return; }
    for (n = 0; n < 4; n++) {
        if (bpp_of[mode][n] && ((p->tm | p->ts) & (1 << n))) bg_line(s, n, bpp_of[mode][n], V, bp[n], bq[n]);
        else memset(bp[n], 0, 256);
    }
    if (mode == 7 && ((p->tm | p->ts) & 1)) m7_line(s, V, bp[0], bq[0]);
    obj_line(s, V, op, oq);      /* found whether shown or not (the gateware's search runs always) */
    ord = mode == 0 ? order0 : mode == 1 ? ((p->bgmode & 8) ? order1h : order1) : mode == 7 ? order7 : order2;
    for (x = 0; x < 256; x++) {
        int idx[2] = { 0, 0 }, lay[2] = { 5, 5 }, k, scr, cw = window(p, 5, x), clip, math, l;
        uint16_t c;
        for (scr = 0; scr < 2; scr++) {
            uint8_t on = scr ? p->ts : p->tm, wm = scr ? p->tsw : p->tmw;
            for (k = 0; ord[k] != 0xff; k++) {
                l = ord[k] & 7;
                if (!(on & (1 << (l >= 4 ? 4 : l)))) continue;
                if ((wm & (1 << (l >= 4 ? 4 : l))) && window(p, l >= 4 ? 4 : l, x)) continue;
                if (l >= 4) { if (op[x] && oq[x] == l - 4) { idx[scr] = op[x]; lay[scr] = 4; break; } }
                else if (bp[l][x] && bq[l][x] == (ord[k] >> 3)) { idx[scr] = bp[l][x]; lay[scr] = l; break; }
            }
        }
        switch (p->cgwsel >> 6) { case 0: clip = 0; break; case 1: clip = !cw; break; case 2: clip = cw; break; default: clip = 1; }
        switch ((p->cgwsel >> 4) & 3) { case 0: math = 1; break; case 1: math = cw; break; case 2: math = !cw; break; default: math = 0; }
        math = math && ((p->cgadsub >> lay[0]) & 1) && (lay[0] != 4 || (idx[0] & 0x40));
        c = clip ? 0 : p->cgram[idx[0]];
        if (math) {
            int fixed = !(p->cgwsel & 2) || lay[1] == 5;
            uint16_t o = fixed ? p->coldata : p->cgram[idx[1]];
            int half = (p->cgadsub & 0x40) && !clip && !(lay[1] == 5 && (p->cgwsel & 2)), sh;
            uint16_t r = 0;
            for (sh = 0; sh < 15; sh += 5) {
                int a = (c >> sh) & 31, b = (o >> sh) & 31, t = (p->cgadsub & 0x80) ? a - b : a + b;
                if (half) t >>= 1;
                if (t < 0) t = 0;
                if (t > 31) t = 31;
                r |= (uint16_t)(t << sh);
            }
            c = r;
        }
        if (bright != 15) {
            int r = c & 31, g = (c >> 5) & 31, b = (c >> 10) & 31;
            r = r * (bright + 1) >> 4; g = g * (bright + 1) >> 4; b = b * (bright + 1) >> 4;
            c = (uint16_t)(r | g << 5 | b << 10);
        }
        out[x] = c;
    }
    if (s->hook_line) s->hook_line(s->hook_ctx, V, out);
}
