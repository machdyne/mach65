/*
 * mach65 -- reference model of the Atari 2600 (a2600.h).
 *
 * The TIA is a colour clock at a time. In each clock, in this order:
 * the line's events (its start, the end of the horizontal blank); on a
 * grid clock (quarter 2 of the horizontal count) the motion logic;
 * then each object: an extra (motion) clock steps it before its pixel,
 * the pixel is taken, a motion clock steps it after; the playfield's
 * cell is taken on its own clocks; the pixel is put together, the
 * collisions are latched; the sound steps on its two clocks a line;
 * last, what the picture path sees a clock late is taken.
 *
 * A processor cycle is three colour clocks, then its bus access; the
 * RIOT's timer counts once a cycle, before the access. A write is seen
 * by the TIA from the next colour clock, a read sees the latches as
 * the third clock left them. While WSYNC holds RDY, a read cycle is
 * repeated, each one a bus access.
 *
 * Each mechanism, and where the descriptions leave a choice, is in
 * docs/a2600.md; the fact sheets' section numbers are given here.
 *
 * Sources: A26-FACTS tia.md (2 registers, 3 the horizontal counter,
 * 4 the order in a cycle, 5 WSYNC, 6 RSYNC, 7 VSYNC and VBLANK, 8 the
 * playfield, 9 to 12 the objects, 13 priority, 14 collisions, 15 to 17
 * HMOVE, 18 the sound, 20 the inputs), bus.md (decode, floating bus,
 * RDY), riot.md (the 6532), cartridge.md (the boards).
 */
#include <string.h>
#include "a2600.h"

/* ---------------- the TIA ---------------- */

enum { P0, P1, M0, M1, BL };

void a26_tia_init(a26_tia_t *t)
{
    memset(t, 0, sizeof *t);
    t->hblank = 1;
    t->ripple = 15;
    for (int i = 0; i < 5; i++) { t->o[i].r = 255; t->o[i].scan = 8; }
    for (int i = 0; i < 2; i++) { t->aud[i].bits = 0x1ff; t->fire_pin[i] = 1; t->fire_latch[i] = 1; }
    t->out = 0x100;
}

/* NUSIZ D2 to D0: is copy n (1 close, 2 medium, 3 far) drawn? (10) */
static int copy_ok(uint8_t nz, int n)
{
    switch (nz & 7) {
    case 1: return n == 1;
    case 2: return n == 2;
    case 3: return n == 1 || n == 2;
    case 4: return n == 3;
    case 6: return n == 2 || n == 3;
    default: return 0;
    }
}

static void deliver(a26_tia_t *t, int i)
{
    a26_obj_t *o = &t->o[i];
    int copy = o->pend - 1;
    o->pend = 0;
    if (copy != 0 && (i == BL || !copy_ok(t->nusiz[i & 1], copy)))
        return;
    o->r = 0;
    if (i <= P1) { o->scan = -1; o->main = (copy == 0); }
}

/* the player's scan counter takes this step? (10, 11.1: by the size, at the counter's quarter) */
static int scan_gate(a26_tia_t *t, int p)
{
    int q = t->o[p].c & 3, sz = t->nusiz[p] & 7;
    if (sz == 5) return q == 1 || q == 3;
    if (sz == 7) return q == 1;
    return 1;
}

static void scan_step(a26_tia_t *t, int p)
{
    a26_obj_t *o = &t->o[p];
    if (o->scan == 8 || !scan_gate(t, p))
        return;
    o->scan++;
    /* RESMP: the missile is reset as the main copy's scan reaches %010 (11.1): held for this clock and
       two motion clocks, so that it lands 4, 6 or 10 pixels right of the player's first */
    if (o->scan == 2 && o->main && (t->resmp[p] & 2)) {
        a26_obj_t *m = &t->o[M0 + p];
        m->hold = 3; m->r = 255;
    }
}

/* one step of the position counter (9.1) */
static void obj_step(a26_tia_t *t, int i)
{
    a26_obj_t *o = &t->o[i];
    if (i <= P1) scan_step(t, i);
    if (o->r != 255) o->r = (o->r >= 7) ? 255 : o->r + 1;
    o->c = (o->c == 159) ? 0 : o->c + 1;
    if (o->c == 156) o->pend = 1;
    else if (i != BL && o->c == 12) o->pend = 2;
    else if (i != BL && o->c == 28) o->pend = 3;
    else if (i != BL && o->c == 60) o->pend = 4;
    else if ((o->c & 3) == 0 && o->pend) deliver(t, i);
}

static int obj_out(a26_tia_t *t, int i)
{
    a26_obj_t *o = &t->o[i];
    if (i <= P1) {
        if (o->scan < 0 || o->scan > 7) return 0;
        int b = (t->refp[i] & 8) ? o->scan : 7 - o->scan;
        return (t->gd[i] >> b) & 1;
    }
    if (o->r == 255) return 0;
    if (i == BL) {
        if (!(((t->vdelbl & 1) ? t->enabl_old : t->enabl_new) & 2)) return 0;
        return o->r < (1 << ((t->ctrlpf >> 4) & 3));
    }
    if (t->resmp[i - M0] & 2) return 0;
    if (!(t->enam[i - M0] & 2)) return 0;
    return o->r < (1 << ((t->nusiz[i - M0] >> 4) & 3));
}

/* the playfield's cell n, 0 to 39 (8) */
static int pf_bit(a26_tia_t *t, int n)
{
    if (n >= 20) { n -= 20; if (t->ctrlpf & 1) n = 19 - n; }
    if (n < 4) return (t->pf0 >> (4 + n)) & 1;
    if (n < 12) return (t->pf1 >> (11 - n)) & 1;
    return (t->pf2 >> (n - 12)) & 1;
}

/* one divided pulse of a sound channel (18.4) */
static void aud_pulse(a26_aud_t *a, uint8_t c)
{
    unsigned b = a->bits, n = b;
    unsigned C2 = (b >> 2) & 1, C4 = (b >> 4) & 1, C5 = (b >> 5) & 1,
             C7 = (b >> 7) & 1, C8 = (b >> 8) & 1;
    unsigned nc0;
    if (c == 0) nc0 = 1;
    else if ((c & 3) == 0) nc0 = (b == 0) ? 1 : (C8 ^ C4);
    else nc0 = ((b & 0x1f) == 0) ? 1 : (C2 ^ C4);
    int p4 = 0;
    switch (c & 3) {
    case 0: case 1: p4 = 1; break;
    case 2: { unsigned v = b & 0x1f; p4 = (v == 8 || v == 24); break; }
    case 3: p4 = C4; break;
    }
    n = ((b << 1) & 0x1e) | nc0 | (b & 0x1e0);
    if (p4) {
        unsigned nc5;
        if (c == 0) nc5 = 1;
        else switch (c >> 2) {
        case 0: nc5 = (((b >> 5) & 0xf) == 0) ? 1 : (C7 ^ C8); break;
        case 1: nc5 = !C5; break;
        case 2: nc5 = C4; break;
        default: nc5 = (((b >> 5) & 7) == 5) ? 1 : !C7; break;
        }
        n = (n & 0x1f) | ((b << 1) & 0x1c0) | (nc5 << 5);
    }
    a->bits = n & 0x1ff;
}

/* an audio step (18.2, 18.3): the divider, and a pulse where it comes */
static void aud_step(a26_tia_t *t, int ch)
{
    a26_aud_t *a = &t->aud[ch];
    if (a->cnt == (t->audf[ch] & 31)) { a->cnt = 0; aud_pulse(a, t->audc[ch] & 15); }
    else a->cnt = (a->cnt + 1) & 31;
}

static void level(a26_tia_t *t)
{
    t->level = ((t->aud[0].bits >> 8) & 1) * (t->audv[0] & 15) + ((t->aud[1].bits >> 8) & 1) * (t->audv[1] & 15);
}

void a26_tia_clock(a26_tia_t *t)
{
    int hc = t->hc;
    /* the line's events (3, 5, 15) */
    if (hc == 0) {
        t->hblank = 1; t->wsync = 0; t->hmove_latch = 0;
        if ((t->vsync & 2) && !t->vs_prev) t->fline = 0;
        else if (t->fline < 511) t->fline++;
        t->vs_prev = t->vsync & 2;
    }
    if (hc == 68 && !t->hmove_latch) t->hblank = 0;
    if (hc == 76) t->hblank = 0;
    if (t->hmove_pend && t->hmove_age < 255) t->hmove_age++;
    int motck = !t->hblank;
    int extra[5] = { 0, 0, 0, 0, 0 };
    if ((hc & 3) == 2) {
        /* the motion logic (17.1): extra clocks, the ripple counter, HMOVE taken, the comparisons */
        for (int i = 0; i < 5; i++) extra[i] = t->o[i].mlatch;
        if (t->rip_run) { if (t->ripple == 0) { t->ripple = 15; t->rip_run = 0; } else t->ripple--; }
        if (t->hmove_pend && t->hmove_age >= 5) {
            t->hmove_pend = 0;
            if (!t->rip_run) { t->ripple = 15; t->rip_run = 1; }
            for (int i = 0; i < 5; i++) t->o[i].mlatch = 1;
            t->hmove_latch = 1;
        }
        for (int i = 0; i < 5; i++)
            if (t->o[i].mlatch && t->ripple == ((t->hm[i] >> 4) ^ 7)) t->o[i].mlatch = 0;
    }
    /* the objects (9, 15) */
    int out[5];
    for (int i = 0; i < 5; i++) {
        a26_obj_t *o = &t->o[i];
        if (o->hold) {
            out[i] = obj_out(t, i);
            if (o->hold == 4) {         /* the strobe cuts off the start after this clock's pixel (9.1) */
                o->r = 255;
                if (i <= P1 && o->scan == -1) o->scan = 8;
            }
            if (i <= P1 && motck) scan_step(t, i);
            if (o->hold > 2) o->hold--;
            else if (motck || extra[i]) o->hold--;
            if (o->hold == 0) {
                o->c = 0;
                if (i == BL) { o->pend = 1; deliver(t, i); }
                else if (o->pend) deliver(t, i);
            }
            continue;
        }
        if (extra[i]) obj_step(t, i);
        out[i] = obj_out(t, i);
        if (motck && !extra[i]) obj_step(t, i);
    }
    /* the playfield: cell n takes its bit two clocks before its first pixel, and shows it from there (8) */
    if (hc >= 68 && ((hc - 68) & 3) == 0) { t->pf_cur = t->pf_smp; t->pf_cell = t->pf_smp_cell; }
    if (hc >= 66 && hc <= 222 && ((hc - 66) & 3) == 0) {
        t->pf_smp_cell = (hc - 66) >> 2;
        t->pf_smp = pf_bit(t, t->pf_smp_cell);
    }
    int pf = (hc >= 68) ? t->pf_cur : 0;
    /* collisions: the objects' outputs, gated by VBLANK alone (14) */
    if (!(t->vb_d & 2)) {
        int p0 = out[P0], p1 = out[P1], m0 = out[M0], m1 = out[M1], bl = out[BL];
        t->cx[0] |= ((m0 && p1) << 1) | (m0 && p0);
        t->cx[1] |= ((m1 && p0) << 1) | (m1 && p1);
        t->cx[2] |= ((p0 && pf) << 1) | (p0 && bl);
        t->cx[3] |= ((p1 && pf) << 1) | (p1 && bl);
        t->cx[4] |= ((m0 && pf) << 1) | (m0 && bl);
        t->cx[5] |= ((m1 && pf) << 1) | (m1 && bl);
        t->cx[6] |= ((bl && pf) << 1);
        t->cx[7] |= ((p0 && p1) << 1) | (m0 && m1);
    }
    /* the pixel (13) */
    if (t->hblank || (t->vb_d & 2)) t->out = 0x100;
    else {
        int pri = t->ctrlpf & 4, score = (t->ctrlpf & 2) && !pri;
        uint8_t pfcol = score ? t->colup[t->pf_cell >= 20] : t->colupf;
        int l0 = out[P0] || out[M0], l1 = out[P1] || out[M1], l2 = pf || out[BL];
        uint8_t c2 = pf ? pfcol : t->colupf, col;
        if (pri) col = l2 ? c2 : l0 ? t->colup[0] : l1 ? t->colup[1] : t->colubk;
        else     col = l0 ? t->colup[0] : l1 ? t->colup[1] : l2 ? c2 : t->colubk;
        t->out = col & 0xfe;
    }
    /* the sound: both channels at colour clocks 36 and 148 (18.2) */
    if (hc == 36 || hc == 148) { aud_step(t, 0); aud_step(t, 1); }
    level(t);
    /* the fire buttons' latches (20.2) */
    for (int i = 0; i < 2; i++) {
        if (!(t->vblank & 0x40)) t->fire_latch[i] = 1;
        else if (!t->fire_pin[i]) t->fire_latch[i] = 0;
    }
    /* what the picture path sees a clock late (4) */
    for (int p = 0; p < 2; p++) t->gd[p] = (t->vdelp[p] & 1) ? t->grp_old[p] : t->grp_new[p];
    t->vb_d = t->vblank;
    /* the next clock: RSYNC restarts the line three clocks after it lands (6) */
    if (t->rsync_cnt && --t->rsync_cnt == 0) t->hc = 0;
    else t->hc = (hc == 227) ? 0 : hc + 1;
}

void a26_tia_write(a26_tia_t *t, int reg, uint8_t v)
{
    switch (reg & 0x3f) {
    case 0x00: t->vsync = v; break;
    case 0x01: t->vblank = v; break;
    case 0x02: t->wsync = 1; break;
    case 0x03: t->rsync_cnt = 3; break;
    case 0x04: t->nusiz[0] = v; break;
    case 0x05: t->nusiz[1] = v; break;
    case 0x06: t->colup[0] = v; break;
    case 0x07: t->colup[1] = v; break;
    case 0x08: t->colupf = v; break;
    case 0x09: t->colubk = v; break;
    case 0x0a: t->ctrlpf = v; break;
    case 0x0b: t->refp[0] = v; break;
    case 0x0c: t->refp[1] = v; break;
    case 0x0d: t->pf0 = v; break;
    case 0x0e: t->pf1 = v; break;
    case 0x0f: t->pf2 = v; break;
    case 0x10: case 0x11: case 0x12: case 0x13: case 0x14: t->o[(reg & 0x3f) - 0x10].hold = 4; break;
    case 0x15: t->audc[0] = v; break;
    case 0x16: t->audc[1] = v; break;
    case 0x17: t->audf[0] = v; break;
    case 0x18: t->audf[1] = v; break;
    case 0x19: t->audv[0] = v; level(t); break;
    case 0x1a: t->audv[1] = v; level(t); break;
    case 0x1b: t->grp_new[0] = v; t->grp_old[1] = t->grp_new[1]; break;
    case 0x1c: t->grp_new[1] = v; t->grp_old[0] = t->grp_new[0]; t->enabl_old = t->enabl_new; break;
    case 0x1d: t->enam[0] = v; break;
    case 0x1e: t->enam[1] = v; break;
    case 0x1f: t->enabl_new = v; break;
    case 0x20: case 0x21: case 0x22: case 0x23: case 0x24: t->hm[(reg & 0x3f) - 0x20] = v; break;
    case 0x25: t->vdelp[0] = v; break;
    case 0x26: t->vdelp[1] = v; break;
    case 0x27: t->vdelbl = v; break;
    case 0x28: t->resmp[0] = v; break;
    case 0x29: t->resmp[1] = v; break;
    case 0x2a: t->hmove_pend = 1; t->hmove_age = 0; break;
    case 0x2b: for (int i = 0; i < 5; i++) t->hm[i] = 0; break;
    case 0x2c: memset(t->cx, 0, sizeof t->cx); break;
    default: break;
    }
}

/* a read: the bits the TIA drives, the rest from the bus (2.2, bus.md 4) */
uint8_t a26_tia_read(a26_tia_t *t, int reg, uint8_t bus)
{
    reg &= 15;
    if (reg <= 5 || reg == 7) return (uint8_t)((t->cx[reg] << 6) | (bus & 0x3f));
    if (reg == 6) return (uint8_t)(((t->cx[6] >> 1) << 7) | (bus & 0x7f));
    if (reg <= 11) return bus & 0x7f;                           /* the paddle ports: nothing connected */
    if (reg <= 13) {
        int i = reg - 12;
        int v = (t->vblank & 0x40) ? t->fire_latch[i] : t->fire_pin[i];
        return (uint8_t)((v << 7) | (bus & 0x7f));
    }
    return bus;
}

/* ---------------- the RIOT ---------------- */

static void riot_tick(a26_riot_t *r)
{
    r->uflow_now = 0;
    if (r->free || r->pre == 0) {
        if (!r->free) r->pre = (uint16_t)((1u << r->shift) - 1);
        if (r->count == 0 && !r->free) { r->free = 1; r->tflag = 1; r->uflow_now = 1; }
        r->count--;
    } else r->pre--;
}

static uint8_t swcha_pins(a2600_t *m)
{
    uint8_t sw = 0xff;      /* the joysticks' switches, 1 open */
    for (int p = 0; p < 2; p++) {
        uint8_t pd = m->pad[p], n = 0xf;
        if (pd & 0x80) n &= ~8;     /* right */
        if (pd & 0x40) n &= ~4;     /* left */
        if (pd & 0x20) n &= ~2;     /* down */
        if (pd & 0x10) n &= ~1;     /* up */
        sw &= p ? (0xf0 | n) : ((n << 4) | 0x0f);
    }
    /* an output reads its register, pulled to 0 by a closed switch (riot.md 5) */
    return (uint8_t)((m->riot.ora & m->riot.ddra & sw) | (sw & ~m->riot.ddra));
}

static uint8_t swchb_pins(a2600_t *m)
{
    uint8_t v = 0x34;
    if (!(m->pad[0] & 8)) v |= 1;           /* Game Reset: Start */
    if (!(m->pad[0] & 4)) v |= 2;           /* Game Select: Select */
    if (!m->sw_bw) v |= 8;
    if (m->sw_diff[0]) v |= 0x40;
    if (m->sw_diff[1]) v |= 0x80;
    return v;
}

static void pa7_check(a2600_t *m)
{
    a26_riot_t *r = &m->riot;
    int now = swcha_pins(m) >> 7;
    if (now != r->pa7_prev && now == r->pa7_pos) r->pa7_flag = 1;
    r->pa7_prev = now;
}

static uint8_t riot_read(a2600_t *m, uint16_t a)
{
    a26_riot_t *r = &m->riot;
    if (!(a & 4)) {
        switch (a & 3) {
        case 0: return swcha_pins(m);
        case 1: return r->ddra;
        case 2: return (uint8_t)((r->orb & r->ddrb) | (swchb_pins(m) & ~r->ddrb));
        default: return r->ddrb;
        }
    }
    if (a & 1) {
        uint8_t v = (uint8_t)((r->tflag << 7) | (r->pa7_flag << 6));
        r->pa7_flag = 0;
        return v;
    }
    /* INTIM (riot.md 6) */
    if (!r->uflow_now) {
        r->tflag = 0;
        if (r->free) { r->free = 0; r->pre = (uint16_t)((1u << r->shift) - 1); }
    }
    return r->count;
}

static void riot_write(a2600_t *m, uint16_t a, uint8_t v)
{
    a26_riot_t *r = &m->riot;
    if (!(a & 4)) {
        switch (a & 3) {
        case 0: r->ora = v; break;
        case 1: r->ddra = v; break;
        case 2: r->orb = v; break;
        default: r->ddrb = v; break;
        }
        pa7_check(m);
        return;
    }
    if (!(a & 0x10)) { r->pa7_pos = a & 1; return; }
    static const uint8_t sh[4] = { 0, 3, 6, 10 };
    r->count = v; r->shift = sh[a & 3]; r->pre = 0; r->tflag = 0; r->free = 0;
}

/* ---------------- the cartridge (cartridge.md) ---------------- */

int a2600_scheme_of(uint32_t size, const uint8_t *rom, int *sc)
{
    a26_guess_t g;
    a26_guess_init(&g);
    for (uint32_t i = 0; i < size; i++) a26_guess_byte(&g, rom[i]);
    return a26_guess_end(&g, sc);
}

/* the image's byte for a window offset (0 to $FFF), by the board's banks */
static uint32_t rom_addr(a2600_t *m, int off, int bank)
{
    switch (m->scheme) {
    case A26_2K: return (uint32_t)off & 0x7ff;
    case A26_E0: {      /* four 1 KB windows; the last the image's last 1 KB (HORTON) */
        int w = off >> 10;
        int s = (w == 3) ? 7 : m->slice[w];
        return (uint32_t)s * 1024 + (uint32_t)(off & 0x3ff);
    }
    case A26_E7:        /* $1000 the chosen 2 KB; $1800 the last 2 KB (its $1A00 up shows) */
        return (off < 0x800) ? (uint32_t)bank * 2048 + (uint32_t)off : 7u * 2048 + (uint32_t)(off & 0x7ff);
    case A26_3F: {      /* $1000 the chosen 2 KB slice; $1800 the last (HORTON, 2K6SPECS) */
        uint32_t last = (m->rom_mask + 1) / 2048 - 1;
        return (off < 0x800) ? (uint32_t)bank * 2048 + (uint32_t)off : last * 2048 + (uint32_t)(off & 0x7ff);
    }
    default:
        return (uint32_t)bank * 4096 + (uint32_t)off;
    }
}

/* the bank a hotspot selects (or E0's slice, as 8 x window + slice), -1 if the offset is none */
static int hotspot(a2600_t *m, int off)
{
    switch (m->scheme) {
    case A26_F8: return (off == 0xff8 || off == 0xff9) ? off - 0xff8 : -1;
    case A26_F6: return (off >= 0xff6 && off <= 0xff9) ? off - 0xff6 : -1;
    case A26_F4: return (off >= 0xff4 && off <= 0xffb) ? off - 0xff4 : -1;
    case A26_FA: return (off >= 0xff8 && off <= 0xffa) ? off - 0xff8 : -1;
    case A26_E0: return (off >= 0xfe0 && off <= 0xff7) ? off - 0xfe0 : -1;   /* three windows of eight (HORTON) */
    case A26_E7: return (off >= 0xfe0 && off <= 0xfe7) ? off - 0xfe0 : (off >= 0xff8 && off <= 0xffb) ? 8 + off - 0xff8 : -1;
    case A26_F0: return (off == 0xff0) ? ((m->bank + 1) & 15) : -1;           /* the next bank (HORTON) */
    default: return -1;
    }
}

static uint8_t rom_at(a2600_t *m, int off)
{
    return m->rom[rom_addr(m, off, m->bank) & m->rom_mask];
}

static uint8_t cart(a2600_t *m, uint16_t a, int w, uint8_t v)
{
    int off = a & 0xfff;
    int h = hotspot(m, off);
    if (h >= 0) {
        switch (m->scheme) {
        case A26_FA: {
            /* FA: the switch only with D0 high, of the data written or of the old bank's byte (7.2) */
            uint8_t b = w ? v : rom_at(m, off);
            if (b & 1) m->bank = h;
            return b;
        }
        case A26_E0: m->slice[h >> 3] = h & 7; break;
        case A26_E7:
            if (h < 7) { m->bank = h; m->e7_ram = 0; }
            else if (h == 7) m->e7_ram = 1;
            else m->e7_sel = h - 8;
            break;
        default: m->bank = h; break;
        }
        /* (E0's and E7's hotspots are in their fixed ROM: the byte is the same either way) */
    }
    if (m->scheme == A26_E7) {
        /* E7's RAM (HORTON): 1 KB at $1000 (writes $1000-$13FF, reads $1400-$17FF) when chosen;
           256 of 1 KB at $1800 (writes $1800-$18FF, reads $1900-$19FF). A read of a write
           port writes the bus there, as the Superchip's does (cartridge.md 6). */
        if (off < 0x800 && m->e7_ram) {
            if (off < 0x400) { m->cram[off] = w ? v : m->bus; return m->bus; }
            return w ? m->bus : m->cram[off - 0x400];
        }
        if (off >= 0x800 && off < 0x900) { m->cram[1024 + m->e7_sel * 256 + (off & 0xff)] = w ? v : m->bus; return m->bus; }
        if (off >= 0x900 && off < 0xa00) return w ? m->bus : m->cram[1024 + m->e7_sel * 256 + (off & 0xff)];
        return w ? v : rom_at(m, off);
    }
    int ram = m->sc ? 128 : (m->scheme == A26_FA ? 256 : 0);
    if (ram) {
        if (off < ram) { m->cram[off] = w ? v : m->bus; return m->bus; }   /* the write port: a read writes the bus (6) */
        if (off < 2 * ram) return w ? m->bus : m->cram[off - ram];
    }
    return w ? v : rom_at(m, off);
}

/* ---------------- the machine ---------------- */

static void clocks3(a2600_t *m)
{
    for (int i = 0; i < 3; i++) {
        int hc = m->tia.hc, fl = m->tia.fline;
        m->tia.fire_pin[0] = !(m->pad[0] & 3);
        m->tia.fire_pin[1] = !(m->pad[1] & 3);
        a26_tia_clock(&m->tia);
        if (m->clock_out) m->clock_out(m->clock_ctx, m->tia.out, hc, fl);
        m->clocks++;
    }
    riot_tick(&m->riot);
}

static uint8_t access_rd(a2600_t *m, uint16_t a)
{
    a &= 0x1fff;
    if (a & 0x1000) return cart(m, a, 0, 0);
    if (!(a & 0x80)) return a26_tia_read(&m->tia, a, m->bus);
    if (!(a & 0x200)) return m->riot.ram[a & 0x7f];
    return riot_read(m, a);
}

static void access_wr(a2600_t *m, uint16_t a, uint8_t v)
{
    a &= 0x1fff;
    if (a & 0x1000) { cart(m, a, 1, v); return; }
    /* 3F: a write to $00-$3F (A12, A7, A6 low) is the bank register's too, as well as the TIA's
       (HORTON; 2K6SPECS: not at $7F). As many of D's low bits as the image has slices for. */
    if (m->scheme == A26_3F && !(a & 0xc0))
        m->bank = v & (int)((m->rom_mask + 1) / 2048 - 1);
    if (!(a & 0x80)) { a26_tia_write(&m->tia, a, v); return; }
    if (!(a & 0x200)) { m->riot.ram[a & 0x7f] = v; return; }
    riot_write(m, a, v);
}

static uint8_t rd(void *ctx, uint16_t a)
{
    a2600_t *m = (a2600_t *)ctx;
    for (;;) {
        clocks3(m);
        int halted = m->tia.wsync;
        uint8_t v = access_rd(m, a);
        m->bus = v;
        pa7_check(m);
        if (m->trace) m->trace(a, 0, v);
        if (!halted) return v;
    }
}

static void wr(void *ctx, uint16_t a, uint8_t v)
{
    a2600_t *m = (a2600_t *)ctx;
    clocks3(m);
    access_wr(m, a, v);
    m->bus = v;
    pa7_check(m);
    if (m->trace) m->trace(a, 1, v);
}

/* the board's state at power on: the last bank (cartridge.md 8); E0 the slices
   0, 1, 2 below the fixed last; E7 its bank 0, ROM, its RAM's first 256; 3F
   its last slice below as above (2K6SPECS: "initially bank 3") */
static void a2600_board(a2600_t *m, uint32_t size)
{
    m->bank = (m->scheme == A26_F8 || m->scheme == A26_F6 || m->scheme == A26_F4 || m->scheme == A26_FA || m->scheme == A26_F0)
              ? (int)(size / 4096) - 1 : 0;
    if (m->scheme == A26_3F) m->bank = (int)(size / 2048) - 1;
    m->slice[0] = 0; m->slice[1] = 1; m->slice[2] = 2;
    m->e7_ram = 0; m->e7_sel = 0;
}

void a2600_init(a2600_t *m, const uint8_t *rom, uint32_t size)
{
    int sc, s = a2600_scheme_of(size, rom, &sc);
    a2600_init_as(m, rom, size, s < 0 ? A26_4K : s, s < 0 ? 0 : sc);
}

/* (the board is set before the processor's reset, which reads its vector through it) */
void a2600_init_as(a2600_t *m, const uint8_t *rom, uint32_t size, int scheme, int sc)
{
    void (*tr)(uint16_t, int, uint8_t) = m->trace;
    void (*co)(void *, uint16_t, int, int) = m->clock_out;
    void *cc = m->clock_ctx;
    uint8_t pad0 = m->pad[0], pad1 = m->pad[1], bw = m->sw_bw, d0 = m->sw_diff[0], d1 = m->sw_diff[1];
    memset(m, 0, sizeof *m);
    m->trace = tr; m->clock_out = co; m->clock_ctx = cc;
    m->pad[0] = pad0; m->pad[1] = pad1; m->sw_bw = bw; m->sw_diff[0] = d0; m->sw_diff[1] = d1;
    a26_tia_init(&m->tia);
    m->riot.shift = 10; m->riot.pre = 1023; m->riot.pa7_prev = 1;
    m->rom = rom;
    m->rom_mask = 1; while (m->rom_mask < size) m->rom_mask <<= 1; m->rom_mask--;
    m->scheme = scheme;
    m->sc = sc;
    a2600_board(m, size);
    m->cpu.rd = rd; m->cpu.wr = wr; m->cpu.ctx = m;
    m->cpu.decimal = 1; m->cpu.ane_const = 0xee; m->cpu.lxa_const = 0xee;
    m65_reset(&m->cpu);
}

void a2600_run_cycle(a2600_t *m)
{
    m65_step(&m->cpu);
}
