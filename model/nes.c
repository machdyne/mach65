/*
 * mach65 -- reference model of the NES. See nes.h and docs/nes.md.
 *
 * Time: the picture unit makes a dot every four master clocks, the
 * processor a cycle every twelve, so three dots a cycle. Of the three
 * dots of a cycle, the processor's access to a register of the
 * picture unit falls together with the third: what it reads is the
 * state before that dot, what it writes counts from the dot after.
 *
 * Sources: NESDEV-PPU (rendering, registers, scrolling, sprite
 * evaluation, frame timing), NESDEV-CPU (memory map, sprite DMA,
 * controllers), NESDEV-INES (mirroring).
 */
#include <string.h>
#include "nes.h"

/* ---- the picture unit's memory ---- */

/* ---- the cartridge ----
 * Mappers: 0 none; 1 MMC1; 2 UxROM; 3 CNROM; 4 MMC3 (as its "revision
 * B" counts scanlines); 7 AxROM. Sizes are powers of two.
 */
static int prg_bank(nes_t *n, int s);
static int chr_bank(nes_t *n, int s);
static uint32_t m5_chr(nes_t *n, uint16_t a);
static uint32_t cart_prg(nes_t *n, uint16_t a)
{
    uint32_t i, b;
    switch (n->mapper) {
    case 1:
        b = n->m1_prg & 15;
        switch ((n->m1_ctrl >> 2) & 3) {
        case 0: case 1: b = (b & 14) | ((a >> 14) & 1); break;
        case 2: if (a < 0xc000) b = 0; break;
        default: if (a >= 0xc000) b = 15; break;
        }
        if (n->prg_mask > 0x3ffff) b |= n->m1_chr0 & 16;       /* 512 KB: the pattern register's bit 4 picks the half */
        i = (b << 14) | (a & 0x3fff);
        break;
    case 2: i = ((a < 0xc000 ? n->bank : 0xffu) << 14) | (a & 0x3fff); break;
    case 4: case 118: case 119: {
        int slot = (a >> 13) & 3, mode = (n->m3_sel >> 6) & 1;
        b = slot == 3 ? 0xff : slot == 1 ? n->m3_r[7] : (slot == 0) == !mode ? n->m3_r[6] : 0xfe;
        i = (b << 13) | (a & 0x1fff);
        break;
    }
    case 7: i = ((n->bank & 7u) << 15) | (a & 0x7fff); break;
    case 0: i = a & 0x7fff; break;
    default: i = ((uint32_t)prg_bank(n, (a >> 13) & 3) << 13) | (a & 0x1fff); break;
    }
    return i & n->prg_mask;
}
static uint32_t cart_chr(nes_t *n, uint16_t a)
{
    uint32_t i, b;
    switch (n->mapper) {
    case 1:
        if (n->m1_ctrl & 16) b = (a & 0x1000) ? n->m1_chr1 : n->m1_chr0;
        else b = (n->m1_chr0 & 30) | ((a >> 12) & 1);
        i = (b << 12) | (a & 0xfff);
        break;
    case 3: i = ((uint32_t)n->bank << 13) | (a & 0x1fff); break;
    case 5: return m5_chr(n, a);
    case 4: case 118: case 119:
        if (n->m3_sel & 0x80) a ^= 0x1000;
        if (a < 0x1000) b = (n->m3_r[(a >> 11) & 1] & 0xfe) | ((a >> 10) & 1);
        else b = n->m3_r[2 + ((a >> 10) & 3)];
        i = (b << 10) | (a & 0x3ff);
        break;
    case 0: case 2: case 7: i = a & 0x1fff; break;
    default: i = ((uint32_t)chr_bank(n, (a >> 10) & 7) << 10) | (a & 0x3ff); break;
    }
    return i & n->chr_mask;
}
static void m3_clock(nes_t *n)
{
    /* the scanline counter: reloaded at 0 or on request, else counted
     * down; after either, at 0 it asks for an interrupt */
    if (n->m3_cnt == 0 || n->m3_reload) { n->m3_cnt = n->m3_latch; n->m3_reload = 0; }
    else n->m3_cnt--;
    if (n->m3_cnt == 0 && n->m3_irq_en) n->m3_irq = 1;
}
#include "nes_cart.h"

static void cart_wr(nes_t *n, uint16_t a, uint8_t d)
{
    switch (n->mapper) {
    case 1:
        if (d & 0x80) { n->m1_sr = 0; n->m1_cnt = 0; n->m1_ctrl |= 0x0c; break; }
        if (n->m1_lastw) break;         /* of writes in cycles one after another only the first's bit counts (a reset always does) */
        n->m1_sr = (uint8_t)((n->m1_sr >> 1) | ((d & 1) << 4));
        if (++n->m1_cnt == 5) {
            switch ((a >> 13) & 3) {
            case 0: n->m1_ctrl = n->m1_sr; break;
            case 1: n->m1_chr0 = n->m1_sr; break;
            case 2: n->m1_chr1 = n->m1_sr; break;
            default: n->m1_prg = n->m1_sr; break;
            }
            n->m1_sr = 0; n->m1_cnt = 0;
        }
        break;
    case 2: case 3: case 7: n->bank = d; break;
    case 4: case 118: case 119:
        switch (((a >> 12) & 6) | (a & 1)) {
        case 0: n->m3_sel = d; break;
        case 1: n->m3_r[n->m3_sel & 7] = d; break;
        case 2: if (n->mapper != 118) n->mirror = d & 1 ? 0 : 1; break;
        case 3: break;                  /* memory protection: not kept */
        case 4: n->m3_latch = d; break;
        case 5: n->m3_cnt = 0; n->m3_reload = 1; break;
        case 6: n->m3_irq_en = 0; n->m3_irq = 0; break;
        default: n->m3_irq_en = 1; break;
        }
        break;
    default: cart_wr2(n, a, d); break;
    }
}
static int cart_mirror(nes_t *n)
{
    if (n->mapper == 1) { static const uint8_t m[4] = { 2, 3, 1, 0 }; return m[n->m1_ctrl & 3]; }
    if (n->mapper == 7) return 2 + ((n->bank >> 4) & 1);
    return n->mirror;
}
static int cart_wram(nes_t *n) { return n->has_wram && !(n->mapper == 1 && (n->m1_prg & 16)); }

/* ---- the picture unit's memory ---- */

static uint16_t nt_index(nes_t *n, uint16_t a)
{
    int q = (a >> 10) & 3, hi;
    if (n->mapper == 1 || n->mapper == 7) { int m = cart_mirror(n); hi = m == 0 ? q >> 1 : m == 1 ? q & 1 : m & 1; }
    else hi = nt_page(n, q);
    return (uint16_t)((a & 0x3ff) | (hi << 10));
}
/* TQROM (119): a bank number with bit 6 set is in the pattern RAM: 1, with the place there */
static int chr_in_ram(nes_t *n, uint16_t a, uint32_t *at)
{
    uint32_t b;
    if (n->mapper != 119) { *at = cart_chr(n, a) & (n->mapper == 13 ? 0x3fff : 0x1fff); return n->has_chr_ram; }
    if (n->m3_sel & 0x80) a ^= 0x1000;
    if (a < 0x1000) b = (n->m3_r[(a >> 11) & 1] & 0xfe) | ((a >> 10) & 1);
    else b = n->m3_r[2 + ((a >> 10) & 3)];
    *at = ((b & 7) << 10) | (a & 0x3ff);
    return (b >> 6) & 1;
}
static uint8_t pmem_rd(nes_t *n, uint16_t a)
{
    uint32_t at;
    a &= 0x3fff;
    if (a < 0x2000) return chr_off(n) ? 0xff : chr_in_ram(n, a, &at) ? n->chr_ram[at] : n->chr[cart_chr(n, a)];
    if (n->mapper == 5) return m5_nt(n, a);
    return n->vram[nt_index(n, a)];
}
static void pmem_wr(nes_t *n, uint16_t a, uint8_t v)
{
    uint32_t at;
    a &= 0x3fff;
    if (a < 0x2000) { if (chr_in_ram(n, a, &at)) n->chr_ram[at] = v; }
    else if (n->mapper == 5) m5_nt_wr(n, a, v);
    else n->vram[nt_index(n, a)] = v;
}
static int pal_index(uint16_t a) { a &= 0x1f; return (a & 0x13) == 0x10 ? a & 0x0f : a; }

/* ---- one dot ---- */

static void ppu_tick(nes_t *n)
{
    nes_ppu_t *p = &n->ppu;
    int d = p->dot, l = p->line;
    int ren = p->bg_en || p->spr_en;
    int vis = l < 240, pre = l == 261;
    uint8_t din = pmem_rd(n, p->addr);
    int k;

    /* the dot on the screen */
    if (vis && d >= 1 && d <= 256) {
        int x = d - 1;
        unsigned bg = 0, bga = 0, sp = 0, spa = 0, sppri = 0, s0 = 0, idx;
        if (p->bg_en && (x >= 8 || p->bg_left)) {
            bg  = (((p->bgh >> (15 - p->fx)) & 1) << 1) | ((p->bgl >> (15 - p->fx)) & 1);
            bga = (((p->ath >> (15 - p->fx)) & 1) << 1) | ((p->atl >> (15 - p->fx)) & 1);
        }
        for (k = 7; k >= 0; k--) {
            if (p->sp_x[k] == 0) {
                unsigned pix = ((p->sp_hi[k] >> 7) << 1) | (p->sp_lo[k] >> 7);
                if (pix && p->spr_en && (x >= 8 || p->spr_left)) {
                    sp = pix; spa = p->sp_at[k] & 3; sppri = (p->sp_at[k] >> 5) & 1;
                    s0 = (k == 0);
                }
            }
        }
        /* sprite 0 over the background: the first sprite's own dot,
         * whichever sprite is shown */
        {
            unsigned pix0 = p->sp_x[0] == 0 ? (unsigned)(((p->sp_hi[0] >> 7) << 1) | (p->sp_lo[0] >> 7)) : 0;
            if (p->s0line && pix0 && bg && p->spr_en && (x >= 8 || p->spr_left) && x != 255) p->s0hit = 1;
        }
        (void)s0;
        if (sp && (!bg || !sppri)) idx = 0x10 | (spa << 2) | sp;
        else if (bg) idx = (bga << 2) | bg;
        else idx = 0;
        if (!ren && (p->v & 0x3f00) == 0x3f00) idx = pal_index(p->v);
        n->frame[l][x] = (uint16_t)((p->pal[idx] & (p->grey ? 0x30 : 0x3f)) | (p->emph << 6));
        /* the sprites' counters and shifters */
        for (k = 0; k < 8; k++) {
            if (p->sp_x[k]) p->sp_x[k]--;
            else { p->sp_lo[k] <<= 1; p->sp_hi[k] <<= 1; }
        }
    }

    if (ren && (vis || pre)) {
        int fetch = (d >= 1 && d <= 256) || (d >= 321 && d <= 336);
        int q = (d - 1) & 7;
        /* the background: a tile every eight dots, two tiles ahead */
        if (fetch) {
            p->bgl <<= 1; p->bgh <<= 1; p->atl <<= 1; p->ath <<= 1;
            switch (q) {
            case 1: p->nt = din; break;
            case 3: p->at = (din >> ((((p->v >> 6) & 1) << 2) | (p->v & 2))) & 3; break;
            case 5: p->ptl = din; break;
            case 7:
                p->bgl |= p->ptl; p->bgh |= din;
                p->atl |= (p->at & 1) ? 0xff : 0; p->ath |= (p->at & 2) ? 0xff : 0;
                /* one tile to the right */
                if ((p->v & 0x1f) == 31) p->v = (p->v & ~0x1f) ^ 0x400; else p->v++;
                break;
            default: break;
            }
        }
        if (d == 256) {         /* one line down */
            if ((p->v & 0x7000) != 0x7000) p->v += 0x1000;
            else {
                int y = (p->v >> 5) & 0x1f;
                p->v &= ~0x7000;
                if (y == 29) { y = 0; p->v ^= 0x800; } else if (y == 31) y = 0; else y++;
                p->v = (uint16_t)((p->v & ~0x3e0) | (y << 5));
            }
        }
        if (d == 257) p->v = (p->v & ~0x41f) | (p->t & 0x41f);
        if (pre && d >= 280 && d <= 304) p->v = (p->v & ~0x7be0) | (p->t & 0x7be0);
        /* The address for the next dot. A fetch is two dots: the address
         * comes out with the first, the byte is taken at the end of the
         * second. (Cartridges watch these addresses: the MMC3 counts
         * lines by them.) */
        {
            int e = d + 1;
            if ((e >= 1 && e <= 256) || (e >= 321 && e <= 336)) {
                switch ((e - 1) & 7) {
                case 0: p->addr = 0x2000 | (p->v & 0x0fff); break;
                case 2: p->addr = 0x23c0 | (p->v & 0x0c00) | ((p->v >> 4) & 0x38) | ((p->v >> 2) & 7); break;
                case 4: p->addr = (uint16_t)((p->bg_tab << 12) | (p->nt << 4) | ((p->v >> 12) & 7)); break;
                case 6: p->addr = (uint16_t)((p->bg_tab << 12) | (p->nt << 4) | 8 | ((p->v >> 12) & 7)); break;
                default: break;
                }
            } else if (e >= 257 && e <= 320) {
                int ks = (e - 257) >> 3;
                unsigned row = (unsigned)(l - p->sec_y[ks]) & 0xff;
                unsigned tile = p->sec_t[ks];
                uint16_t pa;
                if (p->sec_a[ks] & 0x80) row = (p->spr16 ? 15 : 7) - row;
                if (p->spr16) pa = (uint16_t)(((tile & 1) << 12) | ((tile & 0xfe) << 4) | ((row & 8) << 1) | (row & 7));
                else pa = (uint16_t)((p->spr_tab << 12) | (tile << 4) | (row & 7));
                switch ((e - 257) & 7) {
                case 0: case 2: p->addr = 0x2000 | (p->v & 0x0fff); break;
                case 4: p->addr = pa; break;
                case 6: p->addr = pa | 8; break;
                default: break;
                }
            } else if (e == 337 || e == 339)
                p->addr = 0x2000 | (p->v & 0x0fff);
        }

        /* which sprites are on the next line. From dot 65 the 64 are gone
         * through a byte at a time: read on the odd dots, acted on on the
         * even ones. A sprite on the line takes eight dots (its four bytes
         * are copied), one that is not takes two. When eight are found the
         * search goes on for a ninth, to set the overflow flag, and there
         * the real unit's mistake is kept: it steps on to the next byte
         * as well as the next sprite, so it compares the wrong bytes. */
        if (d == 64) { p->sec_n = 0; p->sec_s0 = 0; for (k = 0; k < 8; k++) p->sec_ok[k] = 0;
                       p->ev_n = 0; p->ev_m = 0; p->ev_state = 0; }
        if (vis && d >= 65 && d <= 256) {
            if (d & 1)
                p->ev_latch = p->oam[(p->ev_n << 2) | p->ev_m];
            else {
                int on = l >= p->ev_latch && l - p->ev_latch < (p->spr16 ? 16 : 8);
                switch (p->ev_state) {
                case 0:             /* a sprite's first byte */
                    k = p->sec_n;
                    p->sec_y[k] = p->ev_latch;
                    if (on) { if (p->ev_n == 0) p->sec_s0 = 1; p->ev_m = 1; p->ev_state = 1; }
                    else { p->ev_n = (p->ev_n + 1) & 63; if (p->ev_n == 0) p->ev_state = 4; }
                    break;
                case 1:             /* its other three */
                    k = p->sec_n;
                    if (p->ev_m == 1) p->sec_t[k] = p->ev_latch;
                    else if (p->ev_m == 2) p->sec_a[k] = p->ev_latch;
                    else p->sec_x[k] = p->ev_latch;
                    p->ev_m = (p->ev_m + 1) & 3;
                    if (p->ev_m == 0) {
                        p->sec_ok[k] = 1; p->sec_n++;
                        p->ev_n = (p->ev_n + 1) & 63;
                        p->ev_state = p->ev_n == 0 ? 4 : p->sec_n == 8 ? 2 : 0;
                    }
                    break;
                case 2:             /* eight found: is there a ninth? */
                    if (on) { p->ovf = 1; p->ev_m = (p->ev_m + 1) & 3; if (p->ev_m == 0) p->ev_n = (p->ev_n + 1) & 63; p->ev_state = 3; }
                    else {
                        p->ev_n = (p->ev_n + 1) & 63; p->ev_m = (p->ev_m + 1) & 3;
                        if (p->ev_n == 0) p->ev_state = 4;
                    }
                    break;
                case 3:             /* the ninth's other bytes are read, to no purpose */
                    p->ev_m = (p->ev_m + 1) & 3;
                    if (p->ev_m == 0) { p->ev_n = (p->ev_n + 1) & 63; p->ev_state = 4; }
                    break;
                default:
                    p->ev_n = (p->ev_n + 1) & 63;
                    break;
                }
            }
        }
        /* their patterns */
        if (d >= 257 && d <= 320) {
            int sq = (d - 257) & 7;
            k = (d - 257) >> 3;
            p->oam_addr = 0;
            {
                switch (sq) {
                case 5: p->ptl = din; break;
                case 7: {
                    uint8_t lo = p->ptl, hi = din;
                    if (p->sec_a[k] & 0x40) {      /* mirrored: the other way round */
                        uint8_t a = 0, b = 0; int j;
                        for (j = 0; j < 8; j++) { a |= ((lo >> j) & 1) << (7 - j); b |= ((hi >> j) & 1) << (7 - j); }
                        lo = a; hi = b;
                    }
                    if (!p->sec_ok[k]) lo = hi = 0;
                    p->sp_lo[k] = lo; p->sp_hi[k] = hi;
                    p->sp_at[k] = p->sec_a[k]; p->sp_x[k] = p->sec_x[k];
                    break;
                }
                default: break;
                }
            }
            if (d == 257) p->s0line = p->sec_s0;
        }
    }
    if (!ren || (!vis && !pre)) p->addr = p->v & 0x3fff;

    if (p->rd_cnt && --p->rd_cnt == 0) p->rdbuf = p->rd_latch;

    /* the flags */
    if (l == 241 && d == 1) {
        p->vbl = 1;
        /* the register latch forgets: a bit not refreshed for 36 frames (0.6 s) is 0 */
        for (k = 0; k < 3; k++) if (p->decay[k] && --p->decay[k] == 0) p->iolatch &= (uint8_t)~(k == 0 ? 0xc0 : k == 1 ? 0x20 : 0x1f);
    }
    if (pre && d == 1) { p->vbl = 0; p->s0hit = 0; p->ovf = 0; }

    /* the counters; every other frame is a dot shorter while drawing */
    n->dots++;
    if (d == 340 || (pre && d == 339 && p->odd && ren)) {
        p->dot = 0;
        if (l == 261) { p->line = 0; p->odd ^= 1; } else p->line = l + 1;
        if (l == 239) {
            n->frames++;
            n->frame_dots = n->dots - n->last_frame_at;
            n->last_frame_at = n->dots;
        }
    } else
        p->dot = d + 1;
}

/* ---- the picture unit's registers ---- */

static uint8_t ppu_reg_rd(nes_t *n, int r)
{
    nes_ppu_t *p = &n->ppu;
    switch (r) {
    case 2: return (uint8_t)((p->vbl << 7) | (p->s0hit << 6) | (p->ovf << 5) | (p->iolatch & 0x1f));
    case 4:
        /* while the picture is drawn, the port shows what the search is at */
        if ((p->bg_en || p->spr_en) && p->line < 240) {
            if (p->dot >= 1 && p->dot <= 64) return 0xff;
            if (p->dot >= 65 && p->dot <= 256) return p->ev_latch;
        }
        return (p->oam_addr & 3) == 2 ? p->oam[p->oam_addr] & 0xe3 : p->oam[p->oam_addr];
    case 7:
        if ((p->v & 0x3f00) == 0x3f00) return (uint8_t)((p->pal[pal_index(p->v)] & (p->grey ? 0x30 : 0x3f)) | (p->iolatch & 0xc0));
        return p->rdbuf;
    default: return p->iolatch;
    }
}
/* what an access does, after the dot it fell together with */
#define DECAY 36
static void ppu_reg_side(nes_t *n, int r, int wr, uint8_t d, uint8_t rdval, uint8_t bus, int pal_rd)
{
    nes_ppu_t *p = &n->ppu;
    if (!wr) {
        /* a read refreshes the latch only in the bits the unit itself drove */
        if (r == 2) { p->iolatch = (p->iolatch & 0x1f) | (rdval & 0xe0); p->decay[0] = p->decay[1] = DECAY; }
        if (r == 4) { p->iolatch = rdval; p->decay[0] = p->decay[1] = p->decay[2] = DECAY; }
        if (r == 7) {
            if (pal_rd) { p->iolatch = (p->iolatch & 0xc0) | (rdval & 0x3f); p->decay[1] = p->decay[2] = DECAY; }
            else { p->iolatch = rdval; p->decay[0] = p->decay[1] = p->decay[2] = DECAY; }
        }
        if (r == 2) { p->vbl = 0; p->w = 0; }
        if (r == 7) {
            /* what the bus carried in that dot, in the buffer three dots on:
             * a second read in the very next cycle still gets the old byte */
            p->rd_latch = bus; p->rd_cnt = 3;
            p->v = (p->v + (p->inc32 ? 32 : 1)) & 0x7fff;
        }
        return;
    }
    p->decay[0] = p->decay[1] = p->decay[2] = DECAY;
    p->iolatch = d;
    switch (r) {
    case 0:
        p->nmi_en = d >> 7; p->spr16 = (d >> 5) & 1; p->bg_tab = (d >> 4) & 1; p->spr_tab = (d >> 3) & 1;
        p->inc32 = (d >> 2) & 1;
        p->t = (p->t & ~0x0c00) | ((d & 3) << 10);
        break;
    case 1:
        p->grey = d & 1; p->bg_left = (d >> 1) & 1; p->spr_left = (d >> 2) & 1;
        p->bg_en = (d >> 3) & 1; p->spr_en = (d >> 4) & 1; p->emph = d >> 5;
        break;
    case 3: p->oam_addr = d; break;
    case 4: p->oam[p->oam_addr++] = d; break;
    case 5:
        if (!p->w) { p->t = (p->t & ~0x001f) | (d >> 3); p->fx = d & 7; }
        else p->t = (p->t & ~0x73e0) | ((d & 7) << 12) | ((d >> 3) << 5);
        p->w ^= 1;
        break;
    case 6:
        if (!p->w) p->t = (p->t & 0x00ff) | ((d & 0x3f) << 8);
        else { p->t = (p->t & 0x7f00) | d; p->v = p->t; }
        p->w ^= 1;
        break;
    case 7:
        if ((p->v & 0x3f00) == 0x3f00) p->pal[pal_index(p->v)] = d & 0x3f;
        else pmem_wr(n, p->v, d);
        p->v = (p->v + (p->inc32 ? 32 : 1)) & 0x7fff;
        break;
    default: break;
    }
}

/* ---- the processor's side ---- */

/* One processor cycle: two dots, then the access together with the third. */
static uint8_t raw_cycle(nes_t *n, uint16_t a, int wr, uint8_t d)
{
    uint8_t v = n->bus, av;         /* where nothing answers, the last byte stays on the bus */
    cart_dot(n, 0); ppu_tick(n); cart_dot(n, 0); ppu_tick(n);
    n->phase ^= 1;
    cart_cycle(n);                  /* the cartridge's counters move, then the access (its write) */
    if (a < 0x2000) { if (wr) n->ram[a & 0x7ff] = d; else v = n->ram[a & 0x7ff]; cart_dot(n, 1); ppu_tick(n); }
    else if (a < 0x4000) {
        uint8_t bus = pmem_rd(n, n->ppu.addr);
        int pal_rd = (n->ppu.v & 0x3f00) == 0x3f00;
        if (!wr) v = ppu_reg_rd(n, a & 7);
        cart_dot(n, 1); ppu_tick(n);
        ppu_reg_side(n, a & 7, wr, d, v, bus, pal_rd);
    } else {
        cart_dot(n, 1); ppu_tick(n);
        if (a == 0x4016 && wr) {
            /* while the strobe is high the buttons pass straight through;
             * when it falls they are held, to be shifted out */
            if ((d & 1) || n->strobe) { n->pad_sh[0] = n->pad[0]; n->pad_sh[1] = n->pad[1]; }
            n->strobe = d & 1;
        } else if ((a == 0x4016 || a == 0x4017) && !wr) {
            int i = a & 1;
            /* the port drives the low five bits; the rest is the bus */
            v &= 0xe0;
            if (n->strobe) v |= n->pad[i] & 1;
            else {
                v |= n->pad_sh[i] & 1;
                /* the port's clock is the read line: reads in cycles one
                 * after another are one long pulse, and shift once */
                if (!n->joy_last[i]) n->pad_sh[i] = (uint8_t)((n->pad_sh[i] >> 1) | 0x80);
            }
        } else {
            int b6, ram = 1;
            if (n->mapper == 5 && a >= 0x6000) {
                /* MMC5: program RAM at 6000h, and in 8000h-DFFFh where a bank says so */
                if (a >= 0x8000) m5_prg(n, (a >> 13) & 3, &ram);
                if (ram && wr && m5_ram_ok(n)) n->wram[a & 0x1fff] = d;
                else if (ram && !wr) v = n->wram[a & 0x1fff];
                else if (!wr) v = n->prg[cart_prg(n, a)];
                if (!wr && (a == 0xfffa || a == 0xfffb)) m5_frame_end(&n->m5);
            } else if (a >= 0x8000 && !wr)
                v = n->prg[cart_prg(n, a)];
            else if (a >= 0x8000)
                cart_wr(n, a, d);
            else if (a >= 0x6000 && (b6 = prg6_bank(n)) >= 0) {
                if (!wr) v = n->prg[(((uint32_t)b6 << 13) | (a & 0x1fff)) & n->prg_mask];
            } else if (a >= 0x6000 && ee_has(n)) {
                if (!wr) v = (uint8_t)((v & ~0x10) | (ee_line(n) << 4));    /* the EEPROM's data line; the rest is the bus */
            } else if (a >= 0x6000 && cart_wram(n) && !wram6_off(n)) {
                if (wr) n->wram[a & 0x1fff] = d; else v = n->wram[a & 0x1fff];
            } else if (a >= 0x4020 && !wr)
                cart_rd(n, a, &v);
            if (a >= 0x4020 && a < 0x8000 && wr) cart_wr2(n, a, d);
        }
    }
    if (a >= 0x2000 && a < 0x4000 && (a & 7) == 7 && !wr && n->reads2007 < 2) n->reads2007++;
    n->joy_last[0] = !wr && a == 0x4016; n->joy_last[1] = !wr && a == 0x4017;
    n->m1_lastw = wr && a >= 0x8000;
    n->dmc_wait = n->apu.d_req ? n->dmc_wait + 1 : 0;
    /* the sound unit: a cycle of its own time, with this cycle's access */
    /* the IRQ line is the flags as they stood before this cycle */
    /* the sound unit's requests as they were before this cycle; the
     * cartridge's as it is after this cycle's last dot (set by mmc3_test's
     * scanline timing) */
    n->cpu.irq_line = n->apu.f_irq || n->apu.d_irq || n->m3_irq || n->iflag || (n->m5.irq_pend && n->m5.irq_en);
    av = nes_apu_tick(&n->apu, wr && a >= 0x4000 && a <= 0x4017, a & 0x1f, d, !wr && a == 0x4015, n->bus);
    if (!wr && a == 0x4015) v = av;
    /* the processor looks at the NMI line as the cycle ends: after the
     * third dot, and after what this access did to the flag or the enable */
    n->cpu.nmi_line = n->ppu.vbl && n->ppu.nmi_en;
    if (!(!wr && a == 0x4015)) n->bus = wr ? d : v;     /* 4015h is read inside the chip: the bus keeps its byte */
    if (n->trace) n->trace(a, wr, wr ? d : v);
    return v;
}
/* A cycle the processor sits out. It still watches its interrupt
 * lines: stopped in the middle of an instruction, what it sees in the
 * last such cycle counts as seen in the cycle before it goes on.
 * Stopped before an opcode fetch, that fetch is still a fetch: an
 * interrupt that arrived meanwhile waits for the instruction after. */
static uint8_t idle(nes_t *n, uint16_t a, int wr, uint8_t d)
{
    m65_t *c = &n->cpu;
    uint8_t v = raw_cycle(n, a, wr, d), pend;
    if (c->nmi_line && !c->nmi_prev) c->nmi_latch = 1;
    c->nmi_prev = c->nmi_line;
    pend = c->nmi_latch || (c->irq_line && !(c->p & M65_I));
    if (c->k >= 1 && c->k <= 16) c->hist[c->k - 1] = pend;
    c->cycles++;
    return v;
}
/* Any cycle of the processor's. If the sample channel wants a byte,
 * the processor is stopped at its next read: that read is made and
 * thrown away, once or twice more, then the byte is fetched (in a
 * "get" cycle), then the read is made for good. A register that
 * counts its reads counts all of them. */
static void dmc_fetch(nes_t *n, uint16_t a)
{
    uint8_t b;
    idle(n, a, 0, 0);
    idle(n, a, 0, 0);
    if (n->phase == 1) idle(n, a, 0, 0);
    b = idle(n, n->apu.d_addr, 0, 0);
    nes_apu_dmc_byte(&n->apu, b);
}
static uint8_t cycle(nes_t *n, uint16_t a, int wr, uint8_t d)
{
    if (!wr && n->apu.d_req) dmc_fetch(n, a);
    return raw_cycle(n, a, wr, d);
}

static uint8_t cpu_rd(void *x, uint16_t a) { return cycle((nes_t *)x, a, 0, 0); }
static void cpu_wr(void *x, uint16_t a, uint8_t d)
{
    nes_t *n = (nes_t *)x;
    cycle(n, a, 1, d);
    if (a == 0x4014) { n->dma = 1; n->dma_page = d; }
}
/* Sprite DMA: the processor stops at the cycle after the write, waits
 * for a "get" cycle, then 256 times a byte is read and written to the
 * sprite memory's port. 513 or 514 cycles. If the sample channel
 * wants its byte meanwhile, it has the next "get" cycle that comes
 * two cycles or more after it asked, and the sprite copy waits a
 * cycle more to be in step again. */
static void dma(nes_t *n)
{
    int i;
    n->dma = 0;
    idle(n, n->cpu.pc, 0, 0);
    if (n->phase == 1) idle(n, n->cpu.pc, 0, 0);
    for (i = 0; i < 256; i++) {
        uint8_t b;
        if (n->apu.d_req && n->dmc_wait >= 2) {
            b = idle(n, n->apu.d_addr, 0, 0);
            nes_apu_dmc_byte(&n->apu, b);
            idle(n, n->cpu.pc, 0, 0);
        }
        b = idle(n, (uint16_t)((n->dma_page << 8) | i), 0, 0);
        idle(n, 0x2004, 1, b);
    }
    /* asked for at the very end: the copy's last cycles were its wait */
    if (n->apu.d_req && n->dmc_wait >= 1) {
        uint8_t b;
        if (n->dmc_wait == 1) { idle(n, n->cpu.pc, 0, 0); idle(n, n->cpu.pc, 0, 0); }
        b = idle(n, n->apu.d_addr, 0, 0);
        nes_apu_dmc_byte(&n->apu, b);
    }
}

/* The cartridge's kind from an image's header, or -1 for a header this
 * does not read. Two things beyond the plain reading: an old image with
 * text in its last bytes (a dumping tool's name) has only the low half
 * of the number; a header in the later format (NES 2.0) is read if it
 * says nothing the old format could not. */
int nes_header_mapper(const uint8_t *h)
{
    int m = (h[6] >> 4) | (h[7] & 0xf0);
    if ((h[7] & 0x0c) == 0x08) return ((h[8] & 0x0f) || h[9]) ? -1 : m;
    if (h[12] | h[13] | h[14] | h[15]) m &= 0x0f;
    return m;
}
/* the NES 2.0 submapper, or 0 */
int nes_header_sub(const uint8_t *h)
{
    return (h[7] & 0x0c) == 0x08 ? h[8] >> 4 : 0;
}

int nes_load(nes_t *n, const uint8_t *img, long size)
{
    uint32_t prg_size, chr_size;
    int mapper;
    if (size < 16 || memcmp(img, "NES\x1a", 4)) return -1;
    mapper = nes_header_mapper(img);
    if (mapper < 0) return -1;
    prg_size = img[4] * 16384u; chr_size = img[5] * 8192u;
    if (!cart_known(mapper)) return -1;
    if (!prg_size || (prg_size & (prg_size - 1)) || (chr_size & (chr_size - 1))) return -1;
    if (prg_size > 0x80000 || chr_size > 0x40000) return -1;
    /* no trainer; no four screens (mapper 78 uses the bit to say which board) */
    if (size < (long)(16 + prg_size + chr_size) || (img[6] & 0x04) || ((img[6] & 0x08) && mapper != 78)) return -1;
    memset(n, 0, sizeof *n);
    n->mapper = mapper;
    n->prg = img + 16; n->prg_mask = prg_size - 1;
    n->chr = chr_size ? img + 16 + prg_size : 0; n->chr_mask = chr_size ? chr_size - 1 : 0x1fff;
    n->has_chr_ram = (chr_size == 0);
    n->mirror = img[6] & 1;
    n->sub = (uint8_t)nes_header_sub(img); n->alt = (img[6] >> 3) & 1; n->batt = (img[6] >> 1) & 1;
    n->m1_ctrl = 0x0c;
    n->latch0 = n->latch1 = 1;      /* MMC2/4: FE */
    if (mapper == 65) n->r[1] = 1;  /* H3001: games count on it */
    if (mapper == 32 && n->sub == 1) n->mirror = MB;
    if (mapper == 13) n->chr_mask = 0x3fff;
    n->ee.out = 1; n->ee.sda = 1;   /* the EEPROM's lines at rest */
    if (mapper == 5) {              /* as MMC5 starts: the last bank everywhere, RAM protected, ExRAM read only */
        memset(n->m5.prg, 0xff, sizeof n->m5.prg);
        n->m5.prg_mode = 3; n->m5.prot1 = 1; n->m5.prot2 = 2; n->m5.ex_mode = 3;
    }
    n->cpu.rd = cpu_rd; n->cpu.wr = cpu_wr; n->cpu.ctx = n;
    /* the NES's processor, as nes_instr_test finds it on a real one */
    n->cpu.ane_const = 0xee; n->cpu.lxa_const = 0xff;
    nes_apu_reset(&n->apu, 1);
    return 0;
}
void nes_reset(nes_t *n)
{
    nes_ppu_t *p = &n->ppu;
    /* the reset line clears the picture unit's control, mask and
     * scroll registers and its write toggle; not its flags, its
     * address or its memories */
    p->nmi_en = p->spr16 = p->bg_tab = p->spr_tab = p->inc32 = 0;
    p->grey = p->bg_left = p->spr_left = p->bg_en = p->spr_en = p->emph = 0;
    p->t = 0; p->fx = 0; p->w = 0; p->rdbuf = 0;
    n->dma = 0; n->strobe = 0;
    nes_apu_reset(&n->apu, 0);
    m65_reset(&n->cpu);
}
void nes_run_frame(nes_t *n)
{
    uint64_t f = n->frames;
    while (n->frames == f) {
        /* what stops the processor before an opcode fetch is done here,
         * so that an interrupt seen meanwhile is taken at that fetch */
        n->cpu.k = 0;
        if (n->dma) dma(n);
        if (n->apu.d_req && !n->cpu.jam) dmc_fetch(n, n->cpu.pc);
        m65_step(&n->cpu);
    }
}
