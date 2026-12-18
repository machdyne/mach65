/*
 * mach65 -- reference model of the NES: the cartridges' logic. Included
 * once, by nes.c; rtl/nes/nes_cart.v is the same in gateware.
 *
 * A cartridge's logic turns the processor's addresses into its program
 * ROM's, the picture unit's into its pattern ROM's, says which of the
 * two name tables each of the four the picture unit sees is, may keep
 * registers the processor reads, and may ask for interrupts.
 *
 * Mappers 0-4 and 7 keep their own code (cart_prg, cart_chr below);
 * every other one is described by
 *   prg_bank(slot)  the 8 KB bank in 8000h, A000h, C000h, E000h
 *   chr_bank(slot)  the 1 KB bank in each eighth of the patterns
 *   nt_page(q)      the name table under 2000h, 2400h, 2800h, 2C00h
 * and its writes, reads and counters. A bank number counts from the
 * start; FFh is the last bank, FEh the one before (the masks of the
 * ROMs' sizes make it so).
 *
 * The mappers, by iNES number:
 *   9 MMC2, 10 MMC4             pattern banks switched by the picture
 *                               unit's own fetches of tiles FDh and FEh
 *   11 Color Dreams, 66 GxROM, 140 Jaleco JF-11/14, 34 BNROM and
 *   NINA-001, 79 113 146 AVE NINA-03/06, 87, 70, 152, 78, 89, 93, 94,
 *   97, 180, 184 Sunsoft-1, 185, 71 and 232 Camerica: one register or
 *   two, no counters
 *   21 22 23 25 VRC2/VRC4, 24 26 VRC6, 85 VRC7, 73 VRC3, 75 VRC1 (Konami)
 *   16 153 159 Bandai FCG, 18 Jaleco SS88006, 19 Namco 163, 210 Namco
 *   175/340, 32 Irem G-101, 65 Irem H3001, 33 Taito TC0190, 48 Taito
 *   TC0690, 80 207 Taito X1-005, 82 Taito X1-017, 64 158 Tengen
 *   RAMBO-1, 67 Sunsoft-3, 69 Sunsoft FME-7, 118 MMC3 with its name
 *   tables from the patterns' bank, 206 76 88 95 154 Namco 108
 *   5 MMC5 (below), 13 CPROM (16 KB of pattern RAM), 68 Sunsoft-4,
 *   119 TQROM (MMC3 with pattern ROM and RAM both)
 * Not here: sound of their own (VRC6, VRC7, Namco 163, Sunsoft 5B,
 * MMC5), name tables from ROM where the chip allows (Namco 163, VRC6,
 * Sunsoft-4), Namco 163's sound memory; MMC5's program RAM beyond
 * 8 KB, its pattern ROM beyond 256 KB.
 *
 * Order within a processor cycle: the counters that count cycles move
 * first (cart_cycle), then the cycle's write is taken (cart_wr); the
 * gateware does the same in one clock, the write winning.
 *
 * Sources: NESDEV-MAP (each mapper's page), NESDEV-INES (submappers),
 * EEPROM-DS (Bandai's serial EEPROMs, ee_*).
 */

enum { MH = 0, MV = 1, MA = 2, MB = 3 };   /* n->mirror: horizontal, vertical, one-screen A, B */

static int cart_known(int m)
{
    static const uint8_t k[] = {
        0, 1, 2, 3, 4, 5, 7, 9, 10, 11, 13, 16, 18, 19, 21, 22, 23, 24, 25, 26, 32, 33, 34,
        48, 64, 65, 66, 67, 68, 69, 70, 71, 73, 75, 76, 78, 79, 80, 82, 85, 87, 88, 89,
        93, 94, 95, 97, 113, 118, 119, 140, 146, 152, 153, 154, 158, 159, 180, 184, 185,
        206, 207, 210, 232
    };
    unsigned i;
    for (i = 0; i < sizeof k; i++) if (k[i] == m) return 1;
    return 0;
}

/* VRC2/4/6: which of a register's four addresses: two address lines,
 * which they are depending on the board (VRC4's variants are told apart
 * by using both possible pairs at once). */
static int vrc_ab(nes_t *n, uint16_t a)
{
    int b0, b1;
    switch (n->mapper) {
    case 21: b0 = ((a >> 1) | (a >> 6)) & 1; b1 = ((a >> 2) | (a >> 7)) & 1; break;
    case 22: b0 = (a >> 1) & 1; b1 = a & 1; break;
    case 23: b0 = (a | (a >> 2)) & 1; b1 = ((a >> 1) | (a >> 3)) & 1; break;
    case 25: b0 = ((a >> 1) | (a >> 3)) & 1; b1 = (a | (a >> 2)) & 1; break;
    case 24: b0 = a & 1; b1 = (a >> 1) & 1; break;
    default: b0 = (a >> 1) & 1; b1 = a & 1; break;         /* 26 */
    }
    return b1 << 1 | b0;
}
/* mapper 210: the Namco 340 (mirroring of its own) or the 175 */
static int is_n340(nes_t *n) { return n->sub == 2 || (n->sub == 0 && !n->batt); }
/* mapper 34: NINA-001 (patterns in ROM, 4 KB banks) or BNROM */
static int is_nina1(nes_t *n) { return n->sub == 1 || (n->sub == 0 && !n->has_chr_ram && n->chr_mask > 0x1fff); }

/* ---- MMC5 ----
 * Program: four modes (one 32 KB bank, two of 16, 16 + 8 + 8, four of
 * 8) from 5113h-5117h; bit 7 of 5114h-5116h chooses ROM (1) or the
 * cartridge's RAM (0); 6000h-7FFFh is always RAM (5113h). Of the RAM
 * there are 8 KB here, whatever the bank: games with more do not run.
 * Writes to it need 5102h = 2 and 5103h = 1.
 * Patterns: four modes (8, 4, 2, 1 KB), two sets of registers: with
 * 8x16 sprites (and the picture on) 5120h-5127h serve the sprites,
 * 5128h-512Bh the background; with 8x8 sprites the first set serves
 * all; with the picture off, the set written last. 5130h gives the top
 * bits of a register as it is written.
 * Name tables: each quarter from 5105h: the console's two, MMC5's own
 * 1 KB (ExRAM), or "fill": every tile 5106h, every attribute 5107h.
 * ExRAM, by 5104h: 0 a name table; 1 the same and extended attributes
 * (each tile's byte there: bits 5-0 its 4 KB pattern bank, under
 * 5130h's two bits, bits 7-6 its palette); 2 memory for the processor;
 * 3 the same, read only. In modes 0 and 1 the processor's writes count
 * while the picture is drawn, and write 0 otherwise; its reads give
 * nothing (the bus).
 * Vertical split (5200h-5202h): the tiles left or right of a column
 * come from ExRAM, scrolled by their own count of lines, with patterns
 * from the 4 KB bank 5202h.
 * Lines: on each line of the picture, at its fifth dot, with the
 * picture on: the first of a frame sets "in frame" and its count to 0;
 * each after counts up, and at 5203h's number asks (5204h bit 7 lets
 * the request through). "In frame" ends, the request and count cleared
 * with it, at line 240, when the picture is turned off, and when the
 * processor reads the NMI vector. 5204h reads the request (7) and "in
 * frame" (6), clearing the request. 5205h x 5206h: their product.
 * Not here: its sound (5000h-5015h).
 * The picture unit's fetch is told by its dot (nes_ppu.v hands the
 * gateware the same): MMC5 itself counts the fetches.
 */
enum { F_NONE, F_NT, F_AT, F_BG, F_SP };
static int m5_in_split(nes_t *n, int k);
/* what the picture unit is fetching at this dot, and for the background which tile (0-33) */
static int m5_fetch(nes_t *n, int *k)
{
    const nes_ppu_t *p = &n->ppu;
    int d = p->dot, l = p->line, q = (d - 1) & 7;
    *k = 34;
    if (!(p->bg_en || p->spr_en) || !(l < 240 || l == 261) || d == 0) return F_NONE;
    if (d >= 257 && d <= 320) return F_SP;
    if (d <= 256) *k = ((d - 1) >> 3) + 2;
    else if (d <= 336) *k = (d - 321) >> 3;
    return q < 2 ? F_NT : q < 4 ? F_AT : F_BG;
}
static int m5_prg(nes_t *n, int s, int *ram)
{
    const mmc5_t *m = &n->m5;
    int v;
    switch (m->prg_mode) {
    case 0: v = m->prg[4] | 0x80; v = (v & 0xfc) | s; break;
    case 1: v = m->prg[s < 2 ? 2 : 4]; if (s >= 2) v |= 0x80; v = (v & 0xfe) | (s & 1); break;
    case 2: if (s < 2) v = (m->prg[2] & 0xfe) | s; else v = m->prg[s + 1] | (s == 3 ? 0x80 : 0); break;
    default: v = m->prg[s + 1] | (s == 3 ? 0x80 : 0); break;
    }
    if (ram) *ram = !(v & 0x80);
    return v & 0x7f;
}
static int m5_ram_ok(nes_t *n) { return (n->m5.prot1 & 3) == 2 && (n->m5.prot2 & 3) == 1; }
/* The 1 KB pattern bank for a fetch of `a` (below 2000h) */
static uint32_t m5_chr(nes_t *n, uint16_t a)
{
    const mmc5_t *m = &n->m5;
    const nes_ppu_t *p = &n->ppu;
    int k, f = m5_fetch(n, &k), s = (a >> 10) & 7, b;
    uint32_t v;
    if (f == F_BG && m5_in_split(n, k)) return (((uint32_t)m->split_bank << 12) | (a & 0xfff)) & n->chr_mask;
    if (f == F_BG && m->ex_mode == 1)
        return (((uint32_t)(m->chr_hi & 3) << 18) | ((uint32_t)(m->ext & 0x3f) << 12) | (a & 0xfff)) & n->chr_mask;
    b = p->spr16 && (f == F_NONE ? m->last_b : f != F_SP);
    switch (m->chr_mode) {
    case 0: v = (b ? m->chr_b[3] : m->chr_a[7]) & 0xff; v = v * 8 + s; break;
    case 1: v = (b ? m->chr_b[3] : m->chr_a[s | 3]) & 0xff; v = v * 4 + (s & 3); break;
    case 2: v = b ? m->chr_b[(s & 3) | 1] : m->chr_a[s | 1]; v = (((v >> 8) & 1) << 8 | (v & 0xff)) * 2 + (s & 1); break;
    default: v = b ? m->chr_b[s & 3] : m->chr_a[s]; break;
    }
    return ((v << 10) | (a & 0x3ff)) & n->chr_mask;
}
/* the background tile `k` (0-33) is in the split */
static int m5_in_split(nes_t *n, int k)
{
    const mmc5_t *m = &n->m5;
    int t = m->split_ctl & 31;
    return (m->split_ctl & 0x80) && m->ex_mode <= 1 && k < 34 && ((m->split_ctl & 0x40) ? k >= t : k < t);
}
/* the split's tile `k` on its current line: its name byte, or its attribute (as four copies) */
static uint8_t m5_split(nes_t *n, int k, int attr)
{
    const mmc5_t *m = &n->m5;
    int row = (m->split_y >> 3) & 31, col = k & 31;
    if (!attr) return m->ex[(row << 5) | col];
    return (uint8_t)(((m->ex[0x3c0 | ((row >> 2) << 3) | (col >> 2)] >> (((row & 2) << 1) | (col & 2))) & 3) * 0x55);
}
/* A read of the name tables (2000h-3EFFh) */
static uint8_t m5_nt(nes_t *n, uint16_t a)
{
    const mmc5_t *m = &n->m5;
    int k, f = m5_fetch(n, &k), src = (m->nt_map >> (2 * ((a >> 10) & 3))) & 3;
    if ((f == F_NT || f == F_AT) && m5_in_split(n, k)) return m5_split(n, k, f == F_AT);
    if (f == F_AT && m->ex_mode == 1) return (uint8_t)(((m->ext >> 6) & 3) * 0x55);
    switch (src) {
    case 0: case 1: return n->vram[(a & 0x3ff) | (src << 10)];
    case 2: return m->ex_mode <= 1 ? m->ex[a & 0x3ff] : 0;
    default: return (a & 0x3ff) >= 0x3c0 ? (uint8_t)((m->fill_attr & 3) * 0x55) : m->fill_tile;
    }
}
static void m5_nt_wr(nes_t *n, uint16_t a, uint8_t v)
{
    int src = (n->m5.nt_map >> (2 * ((a >> 10) & 3))) & 3;
    if (src < 2) n->vram[(a & 0x3ff) | (src << 10)] = v;
    else if (src == 2 && n->m5.ex_mode <= 1) n->m5.ex[a & 0x3ff] = v;
}
static void m5_frame_end(mmc5_t *m) { m->in_frame = 0; m->irq_pend = 0; m->line_cnt = 0; }
/* before each dot: a tile's first dot takes its ExRAM byte; a line's fifth counts it (both where no read in that dot uses them: nes_mmc5.v) */
static void m5_dot(nes_t *n)
{
    mmc5_t *m = &n->m5;
    const nes_ppu_t *p = &n->ppu;
    int k, f = m5_fetch(n, &k);
    if (f == F_NT && ((p->dot - 1) & 7) == 0) m->ext = m->ex[p->addr & 0x3ff];
    if (p->line == 240 && p->dot == 0) m5_frame_end(m);
    if (p->dot == 5 && p->line < 240 && (p->bg_en || p->spr_en)) {
        if (!m->in_frame) { m->in_frame = 1; m->line_cnt = 0; m->split_y = m->split_scroll; }
        else {
            m->line_cnt++;
            if (m->line_cnt == m->irq_target) m->irq_pend = 1;
            m->split_y = m->split_y == 239 ? 0 : (uint8_t)(m->split_y + 1);
        }
    }
}
static int m5_rd(nes_t *n, uint16_t a, uint8_t *v)
{
    mmc5_t *m = &n->m5;
    if (a == 0x5204) { *v = (uint8_t)(m->irq_pend << 7 | m->in_frame << 6); m->irq_pend = 0; return 1; }
    if (a == 0x5205) { *v = (uint8_t)(m->mul_a * m->mul_b); return 1; }
    if (a == 0x5206) { *v = (uint8_t)((m->mul_a * m->mul_b) >> 8); return 1; }
    if (a >= 0x5c00 && a < 0x6000 && m->ex_mode >= 2) { *v = m->ex[a & 0x3ff]; return 1; }
    return 0;
}
static void m5_wr(nes_t *n, uint16_t a, uint8_t d)
{
    mmc5_t *m = &n->m5;
    if (a >= 0x5c00 && a < 0x6000) {
        if (m->ex_mode <= 1) m->ex[a & 0x3ff] = m->in_frame ? d : 0;
        else if (m->ex_mode == 2) m->ex[a & 0x3ff] = d;
        return;
    }
    if (a >= 0x5120 && a <= 0x5127) { m->chr_a[a & 7] = (uint16_t)((m->chr_hi & 3) << 8 | d); m->last_b = 0; return; }
    if (a >= 0x5128 && a <= 0x512b) { m->chr_b[a & 3] = (uint16_t)((m->chr_hi & 3) << 8 | d); m->last_b = 1; return; }
    if (a >= 0x5113 && a <= 0x5117) { m->prg[a - 0x5113] = d; return; }
    switch (a) {
    case 0x5100: m->prg_mode = d & 3; break;
    case 0x5101: m->chr_mode = d & 3; break;
    case 0x5102: m->prot1 = d & 3; break;
    case 0x5103: m->prot2 = d & 3; break;
    case 0x5104: m->ex_mode = d & 3; break;
    case 0x5105: m->nt_map = d; break;
    case 0x5106: m->fill_tile = d; break;
    case 0x5107: m->fill_attr = d & 3; break;
    case 0x5130: m->chr_hi = d & 3; break;
    case 0x5200: m->split_ctl = d; break;
    case 0x5201: m->split_scroll = d; break;
    case 0x5202: m->split_bank = d; break;
    case 0x5203: m->irq_target = d; break;
    case 0x5204: m->irq_en = d >> 7; break;
    case 0x5205: m->mul_a = d; break;
    case 0x5206: m->mul_b = d; break;
    default: break;
    }
}

static int prg_bank(nes_t *n, int s)
{
    const uint8_t *r = n->r;
    switch (n->mapper) {
    case 9:  return s == 0 ? r[0] : 0xfc + s;
    case 10: case 71: case 70: case 152: case 78: case 89: case 93: case 94: case 67:
        return s < 2 ? r[0] * 2 + s : 0xfc + s;
    case 11: case 66: case 140: case 34: case 79: case 146: case 113:
        return r[0] * 4 + s;
    case 232: return ((r[1] << 2) | (s < 2 ? r[0] : 3)) * 2 + (s & 1);
    case 97: return s < 2 ? 0xfe + s : r[0] * 2 + (s & 1);
    case 180: return s < 2 ? s : r[0] * 2 + (s & 1);
    case 16: case 159: return s < 2 ? r[8] * 2 + s : 0xfc + s;
    case 153: return ((s < 2 ? r[8] : 15) | (n->x & 1) << 4) * 2 + (s & 1);
    case 21: case 22: case 23: case 25: case 32: case 65:
        /* a mode bit swaps 8000h with the bank before last at C000h */
        if (s == 1) return r[1];
        if (s == 3) return 0xff;
        return ((s == 0) == !(n->mode & 2)) ? r[0] : 0xfe;
    case 24: case 26: return s < 2 ? r[0] * 2 + s : s == 2 ? r[1] : 0xff;
    case 73: return s < 2 ? r[0] * 2 + s : 0xfc + s;
    case 75: case 85: case 18: case 19: case 210: case 69: case 80: case 207: case 82:
        return s < 3 ? r[s] : 0xff;
    case 33: case 48: return s < 2 ? r[s] : 0xfc + s;
    case 64: case 158:
        if (s == 1) return r[7];
        if (s == 3) return 0xff;
        return ((s == 0) == !(n->sel & 0x40)) ? r[6] : r[15];
    case 206: case 76: case 88: case 95: case 154:
        return s < 2 ? r[6 + s] & 15 : 0xfc + s;
    case 68: return s < 2 ? (r[6] & 15) * 2 + s : 0xfc + s;
    case 5: return m5_prg(n, s, 0);
    default: return 0xfc + s;      /* 87, 184, 185, 13; 118 and 119 are MMC3's */
    }
}

static int chr_bank(nes_t *n, int s)
{
    const uint8_t *r = n->r;
    int lo = s & 1;
    switch (n->mapper) {
    case 9: case 10: {
        int b = s < 4 ? (n->latch0 ? r[2] : r[1]) : (n->latch1 ? r[4] : r[3]);
        return b * 4 + (s & 3);
    }
    case 11: case 66: case 140: return r[1] * 8 + s;
    case 34: return is_nina1(n) ? r[1 + (s >> 2)] * 4 + (s & 3) : s;
    case 79: case 146: return (r[1] & 7) * 8 + s;
    case 113: return r[1] * 8 + s;
    case 70: case 152: case 78: case 89: case 87: case 185: return r[1] * 8 + s;
    case 184: return r[1 + (s >> 2)] * 4 + (s & 3);
    case 75: return r[4 + (s >> 2)] * 4 + (s & 3);
    case 21: case 23: case 25: case 24: case 26: case 85: case 16: case 159: case 18: case 19:
    case 210: case 32: case 65: case 69:
        return n->c[s];
    case 22: return (n->c[s] >> 1);
    case 68: return r[s >> 1] * 2 + lo;
    case 13: return s < 4 ? s : (r[0] & 3) * 4 + (s & 3);       /* (in the 16 KB of RAM) */
    case 67: return n->c[s >> 1] * 2 + lo;
    case 33: case 48: return s < 4 ? n->c[s >> 1] * 2 + lo : n->c[s - 2];
    case 80: case 207: case 82: {
        /* two 2 KB banks (bit 0 ignored) and four of 1 KB; X1-017 can swap the halves */
        int t = (n->mapper == 82 && (n->mode & 2)) ? s ^ 4 : s;
        return t < 4 ? (n->c[t >> 1] & 0xfe) | lo : n->c[t - 2];
    }
    case 64: case 158: {
        int t = (n->sel & 0x80) ? s ^ 4 : s;
        if (t >= 4) return r[t - 2];
        if (n->sel & 0x20) { static const uint8_t m[4] = { 0, 8, 1, 9 }; return r[m[t]]; }
        return (r[t >> 1] & 0xfe) | lo;
    }
    case 206: case 95: return s < 4 ? (r[s >> 1] & 0x3e) | lo : r[s - 2] & 0x3f;
    case 76: return r[2 + (s >> 1)] * 2 + lo;
    case 88: case 154: return s < 4 ? (r[s >> 1] & 0x3e) | lo : (r[s - 2] & 0x3f) | 0x40;
    case 118: {
        int t = (n->m3_sel & 0x80) ? s ^ 4 : s;
        return t < 4 ? (n->m3_r[t >> 1] & 0xfe) | lo : n->m3_r[t - 2];
    }
    default: return s;    /* 93, 94, 97, 180, 71, 232, 73, 153: 8 KB of patterns, RAM */
    }
}

/* Which name table (0 or 1) is under PPU 2000h + 400h q. */
static int nt_page(nes_t *n, int q)
{
    int m = n->mirror;
    switch (n->mapper) {
    case 118: case 158: return (chr_bank(n, q) >> 7) & 1;
    case 5: return (n->m5.nt_map >> (2 * q)) & 1;       /* (2 and 3: m5_nt) */
    case 95: return (n->r[q >> 1] >> 5) & 1;
    case 207: return (n->c[q >> 1] >> 7) & 1;
    case 19: return n->r[8 + q] & 1;
    default: break;
    }
    return m == MH ? q >> 1 : m == MV ? q & 1 : m & 1;
}

/* Some mappers' program ROM at 6000h: the bank, or -1 */
static int prg6_bank(nes_t *n)
{
    if (n->mapper == 69 && !(n->r[8] & 0x40)) return n->r[8] & 0x3f;
    return -1;
}
/* ... or nothing at all there (open bus) */
static int wram6_off(nes_t *n)
{
    if (n->mapper == 69) return (n->r[8] & 0xc0) == 0x40;
    if (n->mapper == 68) return !(n->r[6] & 0x10);
    return 0;
}
/* Mapper 185's patterns switched off: reads give FFh */
static int chr_off(nes_t *n)
{
    if (n->mapper != 185) return 0;
    if (n->sub >= 4) return (n->r[1] & 3) != n->sub - 4;
    return n->reads2007 < 2;
}

/* A read the cartridge answers (4020h-5FFFh): 1, with the byte */
static int cart_rd(nes_t *n, uint16_t a, uint8_t *v)
{
    if (n->mapper == 5) return m5_rd(n, a, v);
    if (n->mapper == 19 && (a & 0xf800) == 0x5000) { *v = (uint8_t)n->ic; return 1; }
    if (n->mapper == 19 && (a & 0xf800) == 0x5800) { *v = (uint8_t)((n->ic >> 8) | (n->ien << 7)); return 1; }
    return 0;
}

/* ---- the counters of processor cycles: one cycle ---- */

/* VRC4/6/7's counter: one clock */
static void vrc_clock(nes_t *n)
{
    if (n->ic == 0xff) { n->ic = n->il; n->iflag = 1; }
    else n->ic++;
}
/* RAMBO-1's counter (and TC0690's, MMC3-like): one clock, from line 12 or the cycles */
static void rambo_clock(nes_t *n)
{
    if (n->m3_reload) { n->m3_cnt = n->m3_latch ? n->m3_latch | (n->mapper == 48 ? 0 : 1) : 0; n->m3_reload = 0; }
    else if (n->m3_cnt == 0) n->m3_cnt = n->m3_latch;
    else n->m3_cnt--;
    if (n->m3_cnt == 0 && n->m3_irq_en && !n->idly) n->idly = n->mapper == 48 ? 4 : 2;
}

static void cart_cycle(nes_t *n)
{
    uint16_t m;
    /* RAMBO-1 and TC0690 ask a few cycles after their counter's zero
     * (this cycle's countdown before a new zero is counted) */
    if (n->idly && !--n->idly && n->m3_irq_en) n->iflag = 1;
    switch (n->mapper) {
    case 21: case 23: case 25: case 24: case 26: case 85:
        if (!(n->ien & 2)) break;
        if (n->ien & 4) vrc_clock(n);
        else { n->ipre -= 3; if (n->ipre <= 0) { n->ipre += 341; vrc_clock(n); } }
        break;
    case 73:
        if (!(n->ien & 2)) break;
        if (n->ien & 4) {                       /* 8 bits */
            if ((n->ic & 0xff) == 0xff) { n->ic = (n->ic & 0xff00) | (n->il & 0xff); n->iflag = 1; }
            else n->ic++;
        } else {
            if (n->ic == 0xffff) { n->ic = n->il; n->iflag = 1; }
            else n->ic++;
        }
        break;
    case 69:
        if (n->icen) { if (n->ic == 0 && n->ien) n->iflag = 1; n->ic--; }
        break;
    case 67:
        if (n->icen) { if (n->ic == 0) { n->iflag = 1; n->icen = 0; } n->ic--; }
        break;
    case 65:
        if (n->icen && n->ic) { if (--n->ic == 0) n->iflag = 1; }
        break;
    case 16: case 159: case 153:
        if (n->icen) { n->ic--; if (n->ic == 0) n->iflag = 1; }
        break;
    case 18:
        if (n->ien & 1) {
            m = (n->ien & 8) ? 0x000f : (n->ien & 4) ? 0x00ff : (n->ien & 2) ? 0x0fff : 0xffff;
            if ((n->ic & m) == 0) { n->iflag = 1; n->ic |= m; }
            else n->ic--;
        }
        break;
    case 19:
        if (n->ien && n->ic != 0x7fff) { if (++n->ic == 0x7fff) n->iflag = 1; }
        break;
    case 64: case 158:
        if (n->mode & 1) { if (++n->ipre == 4) { n->ipre = 0; rambo_clock(n); } }
        break;
    case 5:                     /* the picture turned off ends the frame */
        if (!(n->ppu.bg_en || n->ppu.spr_en) && n->m5.in_frame) m5_frame_end(&n->m5);
        break;
    default: break;
    }
}

/* ---- the picture unit's side: a dot ---- */

/* A rise of address line 12 after four cycles low: MMC3's clock (and
 * 118's, TC0690's, RAMBO-1's in its line mode). MMC2/MMC4: when the
 * address leaves one of the four tiles' second bytes, the latch turns. */
static void cart_dot(nes_t *n, int third)
{
    uint16_t pa = n->ppu.addr, p = n->p_prev;
    int a12 = (pa >> 12) & 1;
    if (a12 && !n->a12_prev && n->a12_low >= 4) {
        if (n->mapper == 4 || n->mapper == 118 || n->mapper == 119) m3_clock(n);
        else if (n->mapper == 48 || ((n->mapper == 64 || n->mapper == 158) && !(n->mode & 1))) rambo_clock(n);
    }
    if (a12) n->a12_low = 0;
    else if (third && n->a12_low < 4) n->a12_low++;
    n->a12_prev = (uint8_t)a12;
    if ((n->mapper == 9 || n->mapper == 10) && pa != p) {
        int wide = n->mapper == 10 || (p & 0x1000);
        uint16_t t = wide ? (p & 0x3ff8) : p;
        if (t == 0x0fd8) n->latch0 = 0;
        if (t == 0x0fe8) n->latch0 = 1;
        if (t == 0x1fd8) n->latch1 = 0;
        if (t == 0x1fe8) n->latch1 = 1;
    }
    n->p_prev = pa;
    if (n->mapper == 5) m5_dot(n);
}

/* ---- the processor's writes, 4020h-FFFFh (the old mappers' in nes.c) ---- */

static void vrc_irq_wr(nes_t *n, int k, uint8_t d)
{
    switch (k) {
    case 0: n->il = d; break;                               /* latch (VRC4: low half, below) */
    case 1:                                                 /* control */
        n->ien = d & 7; n->ia = d & 1; n->iflag = 0; n->ipre = 341;
        if (d & 2) n->ic = n->il;
        break;
    default: n->iflag = 0; n->ien = (uint8_t)((n->ien & ~2) | (n->ia << 1)); break;   /* acknowledge */
    }
}

/* ---- Bandai's serial EEPROM ----
 * 24C02 (256 bytes; mapper 16 submappers 0 and 5): the usual two-wire
 * transfer, most significant bit first: start, the device's byte
 * (1010xxx and read/write), for a write the address and data bytes (an
 * 8-byte page: the address's low three bits wrap), for a read the bytes
 * from the address on, each acknowledged by the reader; stop.
 * X24C01 (128 bytes; mapper 159): no device byte: after the start the
 * seven address bits and read/write in one byte; pages of 4 bytes.
 * Its bytes are taken least significant bit first here (from memory of
 * the part: a different order would only scramble where bytes go, the
 * same way for reading as for writing). The bytes are the first of the
 * cartridge RAM's, saved as a battery's would be.
 * The processor drives the lines with 800Dh (bit 5 the clock, 6 the
 * data, 7 letting go of the data to read) and reads the data line at
 * 6000h-7FFFh, bit 4. A write takes no time here (the part needs 5 ms
 * and does not answer meanwhile).
 */
enum { EE_IDLE, EE_DEV, EE_ADDR, EE_WADDR, EE_WRITE, EE_READ, EE_ACK, EE_ACKED, EE_DONE };
static int ee_small(nes_t *n) { return n->mapper == 159; }
static int ee_has(nes_t *n) { return n->mapper == 159 || (n->mapper == 16 && (n->sub == 0 || n->sub == 5)); }
/* the data line as the processor reads it */
static int ee_line(nes_t *n) { return n->ee.out & (n->ee.rw_host ? 1 : n->ee.sda); }
static void ee_read_bit(nes_t *n)       /* (a clock's fall in a read) the next bit out */
{
    eeprom_t *e = &n->ee;
    if (e->bits == 0) e->byte = n->wram[e->addr];
    if (e->bits < 8) { e->out = (uint8_t)((ee_small(n) ? e->byte >> e->bits : e->byte >> (7 - e->bits)) & 1); e->bits++; }
    else if (e->bits == 8) { e->out = 1; e->bits = 9; }     /* the reader's acknowledge */
}
static void ee_wr(nes_t *n, uint8_t d)
{
    eeprom_t *e = &n->ee;
    int scl = (d >> 5) & 1, host = (d & 0x80) ? 1 : (d >> 6) & 1;
    int was = e->out & e->sda, now;
    e->rw_host = 0;
    now = e->out & host;
    if (e->scl && scl && was && !now) {                     /* start */
        e->state = ee_small(n) ? EE_ADDR : EE_DEV; e->bits = 0; e->byte = 0; e->out = 1;
    } else if (e->scl && scl && !was && now) {              /* stop */
        e->state = EE_IDLE; e->out = 1;
    } else if (!e->scl && scl) {                            /* the clock rises: a bit is taken */
        int bit = now;
        switch (e->state) {
        case EE_DEV: case EE_ADDR: case EE_WADDR: case EE_WRITE:
            if (ee_small(n)) e->byte = (uint8_t)(e->byte | bit << e->bits);
            else e->byte = (uint8_t)(e->byte << 1 | bit);
            if (++e->bits == 8) {
                int next = EE_DONE;
                switch (e->state) {
                case EE_DEV: if ((e->byte & 0xf0) == 0xa0) next = (e->byte & 1) ? EE_READ : EE_WADDR; break;
                case EE_ADDR: e->addr = e->byte & 0x7f; next = (e->byte & 0x80) ? EE_READ : EE_WRITE; break;
                case EE_WADDR: e->addr = e->byte; next = EE_WRITE; break;
                default:
                    n->wram[e->addr] = e->byte;
                    e->addr = ee_small(n) ? (uint8_t)((e->addr & 0x7c) | ((e->addr + 1) & 3)) : (uint8_t)((e->addr & 0xf8) | ((e->addr + 1) & 7));
                    next = EE_WRITE;
                    break;
                }
                e->rw = (uint8_t)next;              /* where to go after the acknowledge */
                e->state = next == EE_DONE ? EE_DONE : EE_ACK;
            }
            break;
        case EE_READ:
            if (e->bits == 9) {
                if (!bit) { e->addr = ee_small(n) ? (uint8_t)((e->addr + 1) & 0x7f) : (uint8_t)(e->addr + 1); e->bits = 0; }
                else e->state = EE_DONE;
            }
            break;
        default: break;
        }
    } else if (e->scl && !scl) {                            /* the clock falls: the chip's next output */
        switch (e->state) {
        case EE_ACK: e->out = 0; e->state = EE_ACKED; break;
        case EE_ACKED:
            e->out = 1; e->bits = 0; e->byte = 0; e->state = e->rw;
            if (e->state == EE_READ) ee_read_bit(n);
            break;
        case EE_READ: ee_read_bit(n); break;
        default: break;
        }
    }
    e->scl = (uint8_t)scl; e->sda = (uint8_t)host;
    e->rw_host = (d >> 7) & 1;
}

static void cart_wr2(nes_t *n, uint16_t a, uint8_t d)
{
    uint8_t *r = n->r;
    int k, ab;
    switch (n->mapper) {
    case 5: if (a < 0x6000) m5_wr(n, a, d); break;
    case 13: if (a >= 0x8000) r[0] = d; break;
    case 68:                    /* 8000h-BFFFh patterns, C000h-DFFFh name tables from ROM (not kept to), E000h mirroring, F000h program */
        if (a < 0x8000) break;
        k = (a >> 12) & 7;
        if (k < 4) r[k] = d;
        else if (k < 6) r[k] = d;
        else if (k == 6) { r[7] = d; n->mirror = (uint8_t)((d & 3) == 0 ? MV : (d & 3) == 1 ? MH : (d & 3) == 2 ? MA : MB); }
        else r[6] = d;
        break;
    case 9: case 10:
        if (a < 0xa000) break;
        k = (a >> 12) - 0xa;
        if (k < 5) r[k] = d; else n->mirror = d & 1 ? MH : MV;
        break;
    case 11: case 66: case 70: case 152: case 78: case 89: case 93: case 94:
        if (a < 0x8000) break;
        switch (n->mapper) {
        case 11: r[0] = d & 3; r[1] = d >> 4; break;
        case 66: r[0] = (d >> 4) & 3; r[1] = d & 3; break;
        case 70: r[0] = d >> 4; r[1] = d & 15; break;
        case 152: r[0] = (d >> 4) & 7; r[1] = d & 15; n->mirror = d & 0x80 ? MB : MA; break;
        case 78: r[0] = d & 7; r[1] = d >> 4;
            if (n->alt || n->sub == 3) n->mirror = d & 8 ? MV : MH;
            else n->mirror = d & 8 ? MB : MA;
            break;
        case 89: r[0] = (d >> 4) & 7; r[1] = ((d >> 4) & 8) | (d & 7); n->mirror = d & 8 ? MB : MA; break;
        case 93: r[0] = (d >> 4) & 7; break;
        default: r[0] = (d >> 2) & 7; break;     /* 94 */
        }
        break;
    case 140: case 87: case 184:
        if (a < 0x6000 || a >= 0x8000) break;
        if (n->mapper == 140) { r[0] = (d >> 4) & 3; r[1] = d & 15; }
        else if (n->mapper == 87) r[1] = (uint8_t)(((d & 1) << 1) | ((d >> 1) & 1));
        else { r[1] = d & 7; r[2] = ((d >> 4) & 7) | 4; }
        break;
    case 34:
        if (is_nina1(n)) {
            if (a == 0x7ffd) r[0] = d & 1;
            else if (a == 0x7ffe) r[1] = d & 15;
            else if (a == 0x7fff) r[2] = d & 15;
        } else if (a >= 0x8000) r[0] = d;
        break;
    case 79: case 146: case 113:
        if ((a & 0xe100) != 0x4100) break;
        if (n->mapper == 113) { r[0] = (d >> 3) & 7; r[1] = (uint8_t)(((d >> 3) & 8) | (d & 7)); n->mirror = d & 0x80 ? MV : MH; }
        else { r[0] = (d >> 3) & 1; r[1] = d & 7; }
        break;
    case 71:
        if (a >= 0xc000) r[0] = d;
        else if (a >= 0x9000 && a < 0xa000) n->mirror = d & 0x10 ? MB : MA;
        break;
    case 232:
        if (a >= 0xc000) r[0] = d & 3;
        else if (a >= 0x8000) r[1] = (d >> 3) & 3;
        break;
    case 97:
        if (a >= 0x8000 && a < 0xc000) { r[0] = d & 31; n->mirror = d & 0x80 ? MV : MH; }
        break;
    case 180: if (a >= 0x8000) r[0] = d; break;
    case 185: if (a >= 0x8000) r[1] = d; break;
    case 75:
        switch (a & 0xf000) {
        case 0x8000: r[0] = d & 15; break;
        case 0x9000: n->mirror = d & 1 ? MH : MV; r[4] = (uint8_t)((r[4] & 15) | ((d & 2) << 3)); r[5] = (uint8_t)((r[5] & 15) | ((d & 4) << 2)); break;
        case 0xa000: r[1] = d & 15; break;
        case 0xc000: r[2] = d & 15; break;
        case 0xe000: r[4] = (uint8_t)((r[4] & 16) | (d & 15)); break;
        case 0xf000: r[5] = (uint8_t)((r[5] & 16) | (d & 15)); break;
        default: break;
        }
        break;
    case 21: case 22: case 23: case 25:
        if (a < 0x8000) break;
        ab = vrc_ab(n, a);
        switch (a & 0xf000) {
        case 0x8000: r[0] = d & 31; break;
        case 0x9000:
            if (n->mapper == 22) n->mirror = d & 1 ? MH : MV;
            else if (ab < 2) { static const uint8_t m[4] = { MV, MH, MA, MB }; n->mirror = m[d & 3]; }
            else if (ab == 2) n->mode = d & 3;
            break;
        case 0xa000: r[1] = d & 31; break;
        case 0xf000:
            if (n->mapper == 22) break;
            if (ab == 0) n->il = (uint16_t)((n->il & 0xf0) | (d & 15));
            else if (ab == 1) n->il = (uint16_t)((n->il & 0x0f) | ((d & 15) << 4));
            else vrc_irq_wr(n, ab - 1, d);
            break;
        default:
            k = ((a >> 12) - 0xb) * 2 + (ab >> 1);
            if (ab & 1) n->c[k] = (uint16_t)((n->c[k] & 15) | ((d & 31) << 4));
            else n->c[k] = (uint16_t)((n->c[k] & 0x1f0) | (d & 15));
            break;
        }
        break;
    case 24: case 26:
        if (a < 0x8000) break;
        ab = vrc_ab(n, a);
        switch (a & 0xf000) {
        case 0x8000: r[0] = d & 15; break;
        case 0xb000: if (ab == 3) { static const uint8_t m[4] = { MV, MH, MA, MB }; n->mirror = m[(d >> 2) & 3]; } break;
        case 0xc000: r[1] = d & 31; break;
        case 0xd000: n->c[ab] = d; break;
        case 0xe000: n->c[4 + ab] = d; break;
        case 0xf000: if (ab < 3) vrc_irq_wr(n, ab, d); break;
        default: break;                         /* sound */
        }
        break;
    case 85:
        if (a < 0x8000) break;
        ab = ((a >> 4) | (a >> 3)) & 1;
        switch (a & 0xf000) {
        case 0x8000: r[ab] = d & 63; break;
        case 0x9000: if (!ab) r[2] = d & 63; break;
        case 0xe000: if (!ab) { static const uint8_t m[4] = { MV, MH, MA, MB }; n->mirror = m[d & 3]; } else n->il = d; break;
        case 0xf000: vrc_irq_wr(n, 1 + ab, d); break;
        default: n->c[((a >> 12) - 0xa) * 2 + ab] = d; break;
        }
        break;
    case 73:
        switch (a & 0xf000) {
        case 0x8000: case 0x9000: case 0xa000: case 0xb000:
            k = ((a >> 12) - 8) * 4;
            n->il = (uint16_t)((n->il & ~(15 << k)) | ((d & 15) << k));
            break;
        case 0xc000: n->ien = d & 7; n->ia = d & 1; n->iflag = 0; if (d & 2) n->ic = n->il; break;
        case 0xd000: n->iflag = 0; n->ien = (uint8_t)((n->ien & ~2) | (n->ia << 1)); break;
        case 0xf000: r[0] = d & 7; break;
        default: break;
        }
        break;
    case 32:
        switch (a & 0xf000) {
        case 0x8000: r[0] = d & 31; break;
        case 0x9000: if (n->sub != 1) { n->mirror = d & 1 ? MH : MV; n->mode = d & 2; } break;
        case 0xa000: r[1] = d & 31; break;
        case 0xb000: n->c[a & 7] = d; break;
        default: break;
        }
        break;
    case 65:
        switch (a & 0xf007) {
        case 0x8000: r[0] = d; break;
        case 0x9000: n->mode = (d >> 6) & 2; break;
        case 0x9001: n->mirror = (d & 0x40) ? MA : (d & 0x80) ? MH : MV; break;
        case 0x9003: n->icen = d >> 7; n->iflag = 0; break;
        case 0x9004: n->ic = n->il; n->iflag = 0; break;
        case 0x9005: n->il = (uint16_t)((n->il & 0xff) | (d << 8)); break;
        case 0x9006: n->il = (uint16_t)((n->il & 0xff00) | d); break;
        case 0xa000: r[1] = d; break;
        default: if ((a & 0xf000) == 0xb000) n->c[a & 7] = d; break;
        }
        break;
    case 33: case 48:
        switch (a & 0xe003) {
        case 0x8000: r[0] = d & 63; if (n->mapper == 33) n->mirror = d & 0x40 ? MH : MV; break;
        case 0x8001: r[1] = d & 63; break;
        case 0x8002: n->c[0] = d; break;
        case 0x8003: n->c[1] = d; break;
        case 0xa000: case 0xa001: case 0xa002: case 0xa003: n->c[2 + (a & 3)] = d; break;
        default:
            if (n->mapper != 48) break;
            switch (a & 0xe003) {
            case 0xc000: n->m3_latch = d ^ 0xff; break;
            case 0xc001: n->m3_cnt = 0; n->m3_reload = 1; break;
            case 0xc002: n->m3_irq_en = 1; break;
            case 0xc003: n->m3_irq_en = 0; n->iflag = 0; n->idly = 0; break;
            case 0xe000: n->mirror = d & 0x40 ? MH : MV; break;
            default: break;
            }
        }
        break;
    case 80: case 207:
        if ((a & 0xff70) != 0x7e70) break;
        switch (a & 15) {
        case 0: case 1: case 2: case 3: case 4: case 5: n->c[a & 15] = d; break;
        case 6: if (n->mapper == 80) n->mirror = d & 1 ? MV : MH; break;
        case 10: case 11: r[0] = d; break;
        case 12: case 13: r[1] = d; break;
        case 14: case 15: r[2] = d; break;
        default: break;
        }
        break;
    case 82:
        if (a < 0x7ef0 || a > 0x7efc) break;
        switch (a & 15) {
        case 0: case 1: case 2: case 3: case 4: case 5: n->c[a & 15] = d; break;
        case 6: n->mirror = d & 1 ? MV : MH; n->mode = d & 2; break;
        case 10: r[0] = d >> 2; break;
        case 11: r[1] = d >> 2; break;
        case 12: r[2] = d >> 2; break;
        default: break;
        }
        break;
    case 64: case 158:
        if (a < 0x8000) break;
        switch (a & 0xe001) {
        case 0x8000: n->sel = d; break;
        case 0x8001: r[n->sel & 15] = d; break;
        case 0xa000: if (n->mapper == 64) n->mirror = d & 1 ? MH : MV; break;
        case 0xc000: n->m3_latch = d; break;
        case 0xc001: n->mode = d & 1; n->m3_reload = 1; n->ipre = 0; break;
        case 0xe000: n->m3_irq_en = 0; n->iflag = 0; n->idly = 0; break;
        case 0xe001: n->m3_irq_en = 1; break;
        default: break;                         /* A001h: nothing */
        }
        break;
    case 67:
        if (a < 0x8000) break;
        switch (a & 0xf800) {
        case 0x8800: case 0x9800: case 0xa800: case 0xb800: n->c[((a >> 12) - 8)] = d; break;
        case 0xc800: if (n->ipre_tog) n->ic = (uint16_t)((n->ic & 0xff00) | d); else n->ic = (uint16_t)((n->ic & 0xff) | (d << 8));
                     n->ipre_tog ^= 1; break;
        case 0xd800: n->icen = (d >> 4) & 1; n->ipre_tog = 0; break;
        case 0xe800: { static const uint8_t m[4] = { MV, MH, MA, MB }; n->mirror = m[d & 3]; } break;
        case 0xf800: r[0] = d & 15; break;
        default: if ((a & 0x8800) == 0x8000) n->iflag = 0; break;
        }
        break;
    case 69:
        if (a >= 0xc000 || a < 0x8000) break;
        if (a < 0xa000) { n->sel = d & 15; break; }
        k = n->sel;
        if (k < 8) n->c[k] = d;
        else if (k == 8) r[8] = d;
        else if (k < 12) r[k - 9] = d & 63;
        else if (k == 12) { static const uint8_t m[4] = { MV, MH, MA, MB }; n->mirror = m[d & 3]; }
        else if (k == 13) { n->ien = d & 1; n->icen = d >> 7; n->iflag = 0; }
        else if (k == 14) n->ic = (uint16_t)((n->ic & 0xff00) | d);
        else n->ic = (uint16_t)((n->ic & 0xff) | (d << 8));
        break;
    case 16: case 159: case 153: {
        /* FCG-1/2 at 6000h (the counter written directly), LZ93D50 at
         * 8000h (a latch, copied in when the control is written) */
        int fcg = a >= 0x6000 && a < 0x8000, lz = a >= 0x8000;
        if (n->mapper == 16 && n->sub == 4) lz = 0;
        if (n->mapper != 16 || n->sub == 5) fcg = 0;
        if (!fcg && !lz) break;
        k = a & 15;
        if (k == 13 && ee_has(n)) { ee_wr(n, d); break; }
        if (k < 8) { if (n->mapper == 153) n->x = d & 1; else n->c[k] = d; }
        else if (k == 8) r[8] = d & 15;
        else if (k == 9) { static const uint8_t m[4] = { MV, MH, MA, MB }; n->mirror = m[d & 3]; }
        else if (k == 10) { n->icen = d & 1; n->iflag = 0; if (lz) n->ic = n->il; if (n->icen && n->ic == 0) n->iflag = 1; }
        else if (k == 11) { if (lz) n->il = (uint16_t)((n->il & 0xff00) | d); else n->ic = (uint16_t)((n->ic & 0xff00) | d); }
        else if (k == 12) { if (lz) n->il = (uint16_t)((n->il & 0xff) | (d << 8)); else n->ic = (uint16_t)((n->ic & 0xff) | (d << 8)); }
        break;
    }
    case 18:
        if (a < 0x8000) break;
        k = (a >> 12) - 8;
        ab = a & 3;
        if (k < 2 && !(k == 1 && ab >= 2)) {
            int s = k * 2 + (ab >> 1);
            r[s] = (ab & 1) ? (uint8_t)((r[s] & 15) | ((d & 3) << 4)) : (uint8_t)((r[s] & 0x30) | (d & 15));
        } else if (k >= 2 && k <= 5) {
            int s = (k - 2) * 2 + (ab >> 1);
            n->c[s] = (ab & 1) ? (uint16_t)((n->c[s] & 15) | ((d & 15) << 4)) : (uint16_t)((n->c[s] & 0xf0) | (d & 15));
        } else if (k == 6) {
            n->il = (uint16_t)((n->il & ~(15 << (ab * 4))) | ((d & 15) << (ab * 4)));
        } else if (k == 7) {
            if (ab == 0) { n->ic = n->il; n->iflag = 0; }
            else if (ab == 1) { n->ien = d & 15; n->iflag = 0; }
            else if (ab == 2) { static const uint8_t m[4] = { MH, MV, MA, MB }; n->mirror = m[d & 3]; }
        }
        break;
    case 19: case 210:
        if (n->mapper == 19 && (a & 0xf800) == 0x5000) { n->ic = (uint16_t)((n->ic & 0x7f00) | d); n->iflag = 0; break; }
        if (n->mapper == 19 && (a & 0xf800) == 0x5800) { n->ic = (uint16_t)((n->ic & 0xff) | ((d & 0x7f) << 8)); n->ien = d >> 7; n->iflag = 0; break; }
        if (a < 0x8000) break;
        k = (a - 0x8000) >> 11;
        if (k < 8) n->c[k] = d;
        else if (k < 12) { if (n->mapper == 19) r[k] = d; }
        else if (k == 12) {
            r[0] = d & 63;
            if (n->mapper == 210 && is_n340(n)) { static const uint8_t m[4] = { MA, MV, MB, MH }; n->mirror = m[d >> 6]; }
        }
        else if (k == 13) r[1] = d & 63;
        else if (k == 14) r[2] = d & 63;
        break;
    case 206: case 76: case 88: case 95: case 154:
        if (a < 0x8000) break;
        if (n->mapper == 154) n->mirror = d & 0x40 ? MB : MA;
        if (a >= 0xa000) break;
        if (a & 1) r[n->sel & 7] = d; else n->sel = d & 7;
        break;
    default: break;
    }
}
