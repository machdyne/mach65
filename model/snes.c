/*
 * mach65 -- reference model of the SNES. See snes.h.
 *
 * Time is master clocks (21.477 MHz). A line is 1364 of them (1360 on
 * line 240 of every other frame when not interlaced), a frame 262
 * lines; the line clock `h` runs 0..1363 and the dot is h / 4. A
 * processor cycle takes 6, 8 or 12 clocks by what it touches, and
 * its read or write happens at its end. Things that stop the
 * processor take their clocks while a cycle is under way: the memory
 * refresh (40 clocks at h = 538), HDMA (at h = 1104 of lines 0-224,
 * and its start at h = 12 of line 0) and DMA (after the opcode fetch
 * that follows the write to 420Bh).
 *
 * Where the wiki gives no figure, this model's choice is written here
 * and in docs/snes.md, and the gateware makes the same one:
 *   - vertical blank and the NMI flag rise at h = 2 of line 225 (240
 *     with the taller picture); the flag falls at h = 2 of line 0;
 *   - the pads are read at h = 130 of that line, the busy flag held
 *     for 4224 clocks;
 *   - the timer interrupt is looked at on each dot (h a multiple of
 *     4), dot 0 to 339;
 *   - DMA costs 8 clocks to start, 8 a channel and 8 a byte, each
 *     byte moved at the end of its 8; HDMA 18 a line, 8 a channel, 8
 *     a byte, 8 to read a new line count and 16 more for an indirect
 *     address, all moved at once and the clocks then waited (nothing
 *     can see the difference: the processor and DMA wait, and the
 *     picture is made far from h = 1104); its start at line 0 the
 *     same, without the 18;
 *   - the multiplier and divider have their answers at once;
 *   - a line of picture is made at h = 88 of its line, from the
 *     registers as they are then; from then until h = 1096 the
 *     picture unit's memories take no writes if that line is being
 *     drawn (the gateware draws it in that time). Otherwise VRAM and
 *     OAM take writes in vertical blank or forced blank, CGRAM always;
 *   - the sound unit (snes_apu.c) runs at 1.024 MHz in step with the
 *     master clock, its cycle's access before the main processor's
 *     in the same clock; a port read by the main processor in the
 *     clock the sound processor writes it gets the byte before.
 *
 * Sources: SNESDEV (timing, memory map, MMIO, DMA and PPU register
 * pages), WDC-816.
 */
#include <string.h>
#include "snes.h"

#define LINE_CLOCKS 1364
#define VSTART(s) (((s)->ppu.setini & 4) ? 240 : 225)

static int hdma_init(snes_t *s);
static int hdma_line(snes_t *s);
static void dma_run(snes_t *s);

/* ---- time ---- */

static int line_len(snes_t *s)
{
    return (s->v == 240 && s->field && !(s->ppu.setini & 1)) ? 1360 : LINE_CLOCKS;
}

static uint32_t rom_index(snes_t *s, uint32_t i)
{
    /* a size that is not a power of two: what is past it mirrors the
     * half below (as a 3 MB cartridge's last megabyte answers twice) */
    i &= s->rom_mask;
    while (i >= s->rom_size) i -= (s->rom_mask + 1) >> 1;
    return i;
}

static void irq_check(snes_t *s)
{
    int mode = (s->nmitimen >> 4) & 3, dot = s->h >> 2;
    if (s->h & 3) return;
    if (dot > 339) return;
    if ((mode == 1 && dot == s->htime) || (mode == 2 && s->v == s->vtime && dot == 0) ||
        (mode == 3 && s->v == s->vtime && dot == s->htime))
        s->irq_flag = 1;
}

static void lines_out(snes_t *s)
{
    s->cpu.nmi_line = s->nmi_flag && (s->nmitimen & 0x80);
    s->cpu.irq_line = s->irq_flag;
}

/* one master clock, with what happens at it; returns clocks the
 * processor must also wait (HDMA, refresh) */
static int tick(snes_t *s)
{
    int extra = 0;
    s->clk++;
    snes_apu_tick(&s->apu, s->clk);
    if (++s->h >= line_len(s)) {
        s->h = 0;
        s->hdma_line_done = 0; s->refresh_done = 0; s->ppu.drawing = 0;
        if (++s->v >= 262) { s->v = 0; s->field ^= 1; s->hdma_init_done = 0; }
    }
    if (s->h == 2 && s->v == VSTART(s)) {
        s->vblank = 1; s->nmi_flag = 1;
        if (!(s->ppu.inidisp & 0x80)) s->ppu.oamaddr = s->ppu.oamreload << 1;
        s->frame_done = 1;
    }
    if (s->h == 2 && s->v == 0) { s->vblank = 0; s->nmi_flag = 0; }
    if (s->h == 130 && s->v == VSTART(s) && (s->nmitimen & 1)) {
        s->joy_auto[0] = s->pads[0]; s->joy_auto[1] = s->pads[1]; s->joy_auto[2] = s->joy_auto[3] = 0;
        s->autojoy_busy = 1; s->joy_until = s->clk + 4224;
    }
    if (s->autojoy_busy && s->clk >= s->joy_until) s->autojoy_busy = 0;
    if (s->h == 88 && s->v >= 1 && s->v <= s->lines) snes_ppu_line(s, s->v);
    irq_check(s);
    if (s->h == 12 && s->v == 0 && !s->hdma_init_done) { s->hdma_init_done = 1; extra += hdma_init(s); }
    if (s->h == 538 && !s->refresh_done) { s->refresh_done = 1; extra += 40; }
    if (s->h == 1104 && s->v < VSTART(s) && !s->hdma_line_done) { s->hdma_line_done = 1; extra += hdma_line(s); }
    lines_out(s);
    return extra;
}

static void advance(snes_t *s, int n)
{
    while (n-- > 0) n += tick(s);
}

/* ---- the processor's chip: registers ---- */

static uint8_t cpu_reg_rd(snes_t *s, uint16_t a)
{
    uint8_t v;
    switch (a) {
    case 0x4210: v = (s->nmi_flag << 7) | (s->mdr & 0x70) | 2; s->nmi_flag = 0; return v;
    case 0x4211: v = (s->irq_flag << 7) | (s->mdr & 0x7f); s->irq_flag = 0; return v;
    case 0x4212: {
        int hb = s->h >= 1096 || s->h < 4;
        return (s->vblank << 7) | (hb << 6) | (s->mdr & 0x3e) | s->autojoy_busy; }
    case 0x4213: return s->wrio;
    case 0x4214: return s->rddiv & 0xff;
    case 0x4215: return s->rddiv >> 8;
    case 0x4216: return s->rdmpy & 0xff;
    case 0x4217: return s->rdmpy >> 8;
    }
    if (a >= 0x4218 && a <= 0x421f) {
        uint16_t j = s->joy_auto[(a - 0x4218) >> 1];
        return (a & 1) ? j >> 8 : j & 0xff;
    }
    return s->mdr;
}

static void cpu_reg_wr(snes_t *s, uint16_t a, uint8_t d)
{
    switch (a) {
    case 0x4200: s->nmitimen = d; if (!(d & 0x30)) s->irq_flag = 0; break;
    case 0x4201: s->wrio = d; break;
    case 0x4202: s->wrmpya = d; break;
    case 0x4203: s->wrmpyb = d; s->rdmpy = (uint16_t)(s->wrmpya * d); s->rddiv = d; break;
    case 0x4204: s->wrdiv = (s->wrdiv & 0xff00) | d; break;
    case 0x4205: s->wrdiv = (s->wrdiv & 0x00ff) | (d << 8); break;
    case 0x4206:
        s->wrdivb = d;
        if (d) { s->rddiv = s->wrdiv / d; s->rdmpy = s->wrdiv % d; }
        else { s->rddiv = 0xffff; s->rdmpy = s->wrdiv; }
        break;
    case 0x4207: s->htime = (s->htime & 0x100) | d; break;
    case 0x4208: s->htime = (s->htime & 0xff) | ((d & 1) << 8); break;
    case 0x4209: s->vtime = (s->vtime & 0x100) | d; break;
    case 0x420a: s->vtime = (s->vtime & 0xff) | ((d & 1) << 8); break;
    case 0x420b: s->mdmaen = d; if (d) s->dma_pending = 1; break;
    case 0x420c: s->hdmaen = d; break;
    case 0x420d: s->memsel = d & 1; break;
    }
}

static uint8_t dma_reg_rd(snes_t *s, uint16_t a)
{
    snes_dma_t *c = &s->dma[(a >> 4) & 7];
    switch (a & 15) {
    case 0: return c->dmap;
    case 1: return c->bbad;
    case 2: return c->a1t & 0xff;
    case 3: return c->a1t >> 8;
    case 4: return c->a1b;
    case 5: return c->das & 0xff;
    case 6: return c->das >> 8;
    case 7: return c->dasb;
    case 8: return c->a2a & 0xff;
    case 9: return c->a2a >> 8;
    case 10: return c->nltr;
    case 11: case 15: return c->unused;
    }
    return s->mdr;
}

static void dma_reg_wr(snes_t *s, uint16_t a, uint8_t d)
{
    snes_dma_t *c = &s->dma[(a >> 4) & 7];
    switch (a & 15) {
    case 0: c->dmap = d; break;
    case 1: c->bbad = d; break;
    case 2: c->a1t = (c->a1t & 0xff00) | d; break;
    case 3: c->a1t = (c->a1t & 0x00ff) | (d << 8); break;
    case 4: c->a1b = d; break;
    case 5: c->das = (c->das & 0xff00) | d; break;
    case 6: c->das = (c->das & 0x00ff) | (d << 8); break;
    case 7: c->dasb = d; break;
    case 8: c->a2a = (c->a2a & 0xff00) | d; break;
    case 9: c->a2a = (c->a2a & 0x00ff) | (d << 8); break;
    case 10: c->nltr = d; break;
    case 11: case 15: c->unused = d; break;
    }
}

/* ---- the B bus: picture unit, sound ports, work RAM port ---- */

static uint8_t bbus_rd(snes_t *s, uint8_t r)
{
    if (r < 0x40) return snes_ppu_rd(s, r);
    if (r < 0x80) return snes_apu_port_rd(&s->apu, r & 3, s->clk);
    switch (r) {
    case 0x80: { uint8_t v = s->wram[s->wmadd]; s->wmadd = (s->wmadd + 1) & 0x1ffff; return v; }
    }
    return s->mdr;
}

static void bbus_wr(snes_t *s, uint8_t r, uint8_t d)
{
    if (r < 0x40) { snes_ppu_wr(s, r, d); return; }
    if (r < 0x80) { snes_apu_port_wr(&s->apu, r & 3, d); return; }
    switch (r) {
    case 0x80: s->wram[s->wmadd] = d; s->wmadd = (s->wmadd + 1) & 0x1ffff; break;
    case 0x81: s->wmadd = (s->wmadd & 0x1ff00) | d; break;
    case 0x82: s->wmadd = (s->wmadd & 0x100ff) | (d << 8); break;
    case 0x83: s->wmadd = (s->wmadd & 0x0ffff) | ((d & 1) << 16); break;
    }
}

/* ---- the A bus ---- */

/* the cartridge: where an address lands in ROM or SRAM; -1 neither */
static int cart_rd(snes_t *s, uint32_t a, uint8_t *v)
{
    uint8_t b = a >> 16;
    uint16_t o = a & 0xffff;
    if (!s->rom_size) return 0;
    if (s->hirom) {
        if ((b & 0x7f) >= 0x20 && (b & 0x7f) < 0x40 && o >= 0x6000 && o < 0x8000 && s->sram_size) {
            *v = s->sram[(((b & 0x1f) << 13) | (o & 0x1fff)) & s->sram_mask]; return 1;
        }
        if ((b & 0x40) || o >= 0x8000) { *v = s->rom[rom_index(s, ((b & 0x3f) << 16) | o)]; return 1; }
        return 0;
    }
    if ((b & 0x7f) >= 0x70 && (b & 0x7f) < 0x7e && o < 0x8000 && s->sram_size) {
        *v = s->sram[(((b & 0x0f) << 15) | o) & s->sram_mask]; return 1;
    }
    if ((b & 0x40) || o >= 0x8000) { *v = s->rom[rom_index(s, ((b & 0x7f) << 15) | (o & 0x7fff))]; return 1; }
    return 0;
}
static void cart_wr(snes_t *s, uint32_t a, uint8_t d)
{
    uint8_t b = a >> 16;
    uint16_t o = a & 0xffff;
    if (!s->sram_size) return;
    if (s->hirom) {
        if ((b & 0x7f) >= 0x20 && (b & 0x7f) < 0x40 && o >= 0x6000 && o < 0x8000)
            s->sram[(((b & 0x1f) << 13) | (o & 0x1fff)) & s->sram_mask] = d;
    } else if ((b & 0x7f) >= 0x70 && (b & 0x7f) < 0x7e && o < 0x8000)
        s->sram[(((b & 0x0f) << 15) | o) & s->sram_mask] = d;
}

/* dma: 1 when the address is one a DMA may not reach (the I/O) */
static uint8_t abus_rd(snes_t *s, uint32_t a, int dma)
{
    uint8_t b = a >> 16, v;
    uint16_t o = a & 0xffff;
    if (b == 0x7e || b == 0x7f) return s->wram[((b & 1) << 16) | o];
    if (!(b & 0x40)) {
        if (o < 0x2000) return s->wram[o];
        if (o >= 0x2100 && o < 0x2200) return dma ? s->mdr : bbus_rd(s, o & 0xff);
        if (o == 0x4016 || o == 0x4017) {
            int p = o & 1;
            uint8_t bit;
            if (dma) return s->mdr;
            bit = s->joy_shift[p] >= 16 ? 1 : (s->pads[p] >> (15 - s->joy_shift[p])) & 1;
            if (!(s->joyout & 1) && s->joy_shift[p] < 16) s->joy_shift[p]++;
            return p ? ((s->mdr & 0xe0) | 0x1c | bit) : ((s->mdr & 0xfc) | bit);
        }
        if (o >= 0x4200 && o < 0x4220) return dma ? s->mdr : cpu_reg_rd(s, o);
        if (o >= 0x4300 && o < 0x4380) return dma ? s->mdr : dma_reg_rd(s, o);
    }
    if (cart_rd(s, a, &v)) return v;
    return s->mdr;
}

static void abus_wr(snes_t *s, uint32_t a, uint8_t d, int dma)
{
    uint8_t b = a >> 16;
    uint16_t o = a & 0xffff;
    if (b == 0x7e || b == 0x7f) { s->wram[((b & 1) << 16) | o] = d; return; }
    if (!(b & 0x40)) {
        if (o < 0x2000) { s->wram[o] = d; return; }
        if (o >= 0x2100 && o < 0x2200) { if (!dma) bbus_wr(s, o & 0xff, d); return; }
        if (o == 0x4016) {
            if (dma) return;
            s->joyout = d;
            if (d & 1) s->joy_shift[0] = s->joy_shift[1] = 0;
            return;
        }
        if (o >= 0x4200 && o < 0x4220) { if (!dma) cpu_reg_wr(s, o, d); return; }
        if (o >= 0x4300 && o < 0x4380) { if (!dma) dma_reg_wr(s, o, d); return; }
    }
    cart_wr(s, a, d);
}

/* how many master clocks a processor cycle at this address takes */
static int speed(snes_t *s, uint32_t a)
{
    uint8_t b = a >> 16;
    uint16_t o = a & 0xffff;
    if (!(b & 0x40)) {
        if (o < 0x2000) return 8;
        if (o < 0x4000) return 6;
        if (o < 0x4200) return 12;
        if (o < 0x6000) return 6;
        if (o < 0x8000) return 8;
        return (b & 0x80) && s->memsel ? 6 : 8;
    }
    return (b & 0x80) && s->memsel ? 6 : 8;
}

/* ---- DMA and HDMA ---- */

static const uint8_t pat_len[8] = { 1, 2, 2, 4, 4, 4, 2, 4 };
static const uint8_t pat_off[8][4] = { {0,0,0,0}, {0,1,0,1}, {0,0,0,0}, {0,0,1,1}, {0,1,2,3}, {0,1,0,1}, {0,0,0,0}, {0,0,1,1} };

static void dma_byte(snes_t *s, snes_dma_t *c, uint32_t abus, uint8_t breg)
{
    if (c->dmap & 0x80) { uint8_t v = bbus_rd(s, breg); abus_wr(s, abus, v, 1); }
    else { uint8_t v = abus_rd(s, abus, 1); bbus_wr(s, breg, v); }
}

static void advance(snes_t *s, int n);

/* a general DMA: every channel asked for, lowest first, a byte every
 * 8 clocks (HDMA can come in between) */
static void dma_run(snes_t *s)
{
    int n;
    advance(s, 8);
    for (n = 0; n < 8; n++) {
        snes_dma_t *c = &s->dma[n];
        int k = 0;
        if (!(s->mdmaen & (1 << n))) continue;
        advance(s, 8);
        do {
            uint8_t p = c->dmap & 7;
            advance(s, 8);
            dma_byte(s, c, (uint32_t)c->a1b << 16 | c->a1t, (uint8_t)(c->bbad + pat_off[p][k & 3]));
            k++;
            if ((c->dmap & 0x18) == 0x00) c->a1t++;
            else if ((c->dmap & 0x18) == 0x10) c->a1t--;
            c->das--;
        } while (c->das);
        s->mdmaen &= ~(1 << n);
    }
    s->mdmaen = 0;
}

static uint8_t hdma_fetch(snes_t *s, snes_dma_t *c) { uint8_t v = abus_rd(s, (uint32_t)c->a1b << 16 | c->a2a, 1); c->a2a++; return v; }

/* read a channel's next line count (and indirect address); its clocks */
static int hdma_entry(snes_t *s, snes_dma_t *c)
{
    int clocks = 8;
    c->nltr = hdma_fetch(s, c);
    if (!c->nltr) { c->hdma_done = 1; c->hdma_do = 0; return clocks; }
    if (c->dmap & 0x40) {
        uint8_t lo = hdma_fetch(s, c), hi = hdma_fetch(s, c);
        c->das = hi << 8 | lo;
        clocks += 16;
    }
    c->hdma_do = 1;
    return clocks;
}

static int hdma_init(snes_t *s)
{
    int n, clocks = 0;
    for (n = 0; n < 8; n++) {
        snes_dma_t *c = &s->dma[n];
        c->hdma_done = 0; c->hdma_do = 0;
        if (!(s->hdmaen & (1 << n))) continue;
        c->a2a = c->a1t;
        clocks += 8 + hdma_entry(s, c);
    }
    return clocks;
}

static int hdma_line(snes_t *s)
{
    int n, clocks = 0, any = 0;
    for (n = 0; n < 8; n++) {
        snes_dma_t *c = &s->dma[n];
        int k;
        if (!(s->hdmaen & (1 << n)) || c->hdma_done) continue;
        any = 1;
        clocks += 8;
        if (c->hdma_do) {
            uint8_t p = c->dmap & 7;
            for (k = 0; k < pat_len[p]; k++) {
                uint32_t abus;
                if (c->dmap & 0x40) { abus = (uint32_t)c->dasb << 16 | c->das; c->das++; }
                else { abus = (uint32_t)c->a1b << 16 | c->a2a; c->a2a++; }
                dma_byte(s, c, abus, (uint8_t)(c->bbad + pat_off[p][k]));
                clocks += 8;
            }
        }
        c->nltr = (c->nltr & 0x80) | ((c->nltr - 1) & 0x7f);
        c->hdma_do = c->nltr & 0x80;
        if (!(c->nltr & 0x7f)) clocks += hdma_entry(s, c);
    }
    return any ? clocks + 18 : 0;
}

/* ---- the processor's bus ---- */

static void cycle_begin(snes_t *s, uint32_t a, int internal)
{
    advance(s, internal ? 6 : speed(s, a));
}
static uint8_t cpu_rd(void *x, uint32_t a, int kind)
{
    snes_t *s = (snes_t *)x;
    uint8_t v;
    cycle_begin(s, a, 0);
    v = abus_rd(s, a, 0);
    s->mdr = v;
    if (s->hook_bus) s->hook_bus(s->hook_ctx, a, 0, 0, v);
    if ((kind & (M816_VDA | M816_VPA)) == (M816_VDA | M816_VPA) && s->dma_pending) {
        s->dma_pending = 0;
        dma_run(s);
    }
    lines_out(s);
    return v;
}
static void cpu_wr(void *x, uint32_t a, uint8_t d, int kind)
{
    snes_t *s = (snes_t *)x;
    (void)kind;
    cycle_begin(s, a, 0);
    s->mdr = d;
    abus_wr(s, a, d, 0);
    if (s->hook_bus) s->hook_bus(s->hook_ctx, a, 1, 0, d);
    lines_out(s);
}
static void cpu_io(void *x, uint32_t a, int kind)
{
    snes_t *s = (snes_t *)x;
    (void)kind;
    cycle_begin(s, a, 1);
    if (s->hook_bus) s->hook_bus(s->hook_ctx, a, 0, 1, 0);
    lines_out(s);
}

/* ---- the cartridge image ---- */

static int header_score(const uint8_t *img, long size, long at, int hi)
{
    const uint8_t *h;
    int score = 0, map;
    unsigned ck, cm;
    if (at + 0x40 > size) return -100;
    h = img + at;
    map = h[0x15];
    ck = h[0x1e] | h[0x1f] << 8; cm = h[0x1c] | h[0x1d] << 8;
    if ((ck ^ cm) == 0xffff) score += 4;
    if (hi && (map & 0x0f) == 1) score += 2;
    if (!hi && (map & 0x0f) == 0) score += 2;
    if ((map & 0xe0) == 0x20) score += 1;
    if (h[0x17] >= 7 && h[0x17] <= 13) score += 1;
    {
        unsigned rv = h[0x3c] | h[0x3d] << 8;     /* the reset vector: in ROM */
        if (rv >= 0x8000) score += 2;
    }
    return score;
}

int snes_load(snes_t *s, const uint8_t *img, long size)
{
    long skip = (size & 0x3ff) == 0x200 ? 0x200 : 0;    /* a copier's header */
    const uint8_t *h;
    int lo, hi;
    uint32_t sz;
    img += skip; size -= skip;
    if (size < 0x8000) return 0;
    lo = header_score(img, size, 0x7fc0, 0);
    hi = header_score(img, size, 0xffc0, 1);
    s->hirom = hi > lo;
    h = img + (s->hirom ? 0xffc0 : 0x7fc0);
    s->rom = img; s->rom_size = (uint32_t)size;
    for (sz = 1; sz < (uint32_t)size; sz <<= 1) ;
    s->rom_mask = sz - 1;
    s->sram_size = h[0x18] && h[0x18] <= 7 ? 0x400u << h[0x18] : 0;
    if (s->sram_size > sizeof s->sram) s->sram_size = sizeof s->sram;
    s->sram_mask = s->sram_size ? s->sram_size - 1 : 0;
    return 1;
}

void snes_reset(snes_t *s)
{
    m816_t *c = &s->cpu;
    int n;
    memset(c, 0, sizeof *c);
    c->rd = cpu_rd; c->wr = cpu_wr; c->io = cpu_io; c->ctx = s;
    c->s = 0x01ff; c->p = 0x34;
    s->clk = 0; s->h = 0; s->v = 0; s->field = 0; s->frame_done = 0;
    s->nmitimen = 0; s->wrio = 0xff; s->memsel = 0; s->wrmpya = 0xff; s->wrdiv = 0xffff;
    s->htime = s->vtime = 0x1ff; s->mdmaen = s->hdmaen = 0;
    s->nmi_flag = s->irq_flag = 0; s->vblank = 0; s->autojoy_busy = 0;
    s->joyout = 0; s->joy_shift[0] = s->joy_shift[1] = 0;
    s->mdr = 0; s->dma_pending = 0; s->hdma_line_done = s->hdma_init_done = s->refresh_done = 0;
    s->wmadd = 0;
    snes_apu_reset(&s->apu);
    for (n = 0; n < 8; n++) {
        snes_dma_t *d = &s->dma[n];
        d->dmap = d->bbad = 0xff; d->a1t = 0xffff; d->a1b = 0xff; d->das = 0xffff; d->dasb = 0xff;
        d->a2a = 0xffff; d->nltr = 0xff; d->unused = 0xff; d->hdma_done = 1; d->hdma_do = 0;
    }
    snes_ppu_reset(s);
    s->lines = 224;
    lines_out(s);
    m816_reset(c);
}

void snes_step(snes_t *s) { m816_step(&s->cpu); }

void snes_run_frame(snes_t *s)
{
    s->frame_done = 0;
    while (!s->frame_done) m816_step(&s->cpu);
    s->lines = (s->ppu.setini & 4) ? 239 : 224;
}
