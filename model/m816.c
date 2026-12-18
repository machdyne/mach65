/*
 * mach65 -- reference model of the 16-bit core (m816). See m816.h.
 *
 * Written an instruction at a time, as model/m65.c is: each reads and
 * writes the bus in the order and at the addresses the real processor
 * does, its internal cycles included (an internal cycle puts an
 * address on the bus and reads nothing), so the list of calls is the
 * list of bus cycles. The gateware (rtl/cpu/m816/m816.v) is a state
 * machine a cycle at a time; the two meet in the tests.
 *
 * Sources: WDC-816 (the instructions and the cycle-by-cycle table of
 * the addressing modes), SST-816 (observed behaviour where the data
 * sheet leaves it open). Interrupt polling as m65 (NESDEV-INT).
 */
#include "m816.h"

#define C M816_C
#define Z M816_Z
#define I M816_I
#define D M816_D
#define XF M816_X
#define MF M816_M
#define V M816_V
#define N M816_N
#define VDA M816_VDA
#define VPA M816_VPA
#define VPB M816_VPB
#define MLB M816_MLB

#define PCA(c) ((uint32_t)(c)->pbr << 16 | (c)->pc)
#define M8(c) ((c)->p & MF)
#define X8(c) ((c)->p & XF)

/* ---- the bus ---- */

static int poll(m816_t *c) { return c->nmi_latch || (c->irq_line && !(c->p & I)); }
static void after_cycle(m816_t *c)
{
    if (c->nmi_line && !c->nmi_prev) c->nmi_latch = 1;
    c->nmi_prev = c->nmi_line;
    if (c->k < 16) c->hist[c->k] = poll(c);
    c->k++;
    c->cycles++;
}
static uint8_t rdk(m816_t *c, uint32_t a, int k) { uint8_t v = c->rd(c->ctx, a & 0xffffff, k); after_cycle(c); return v; }
static void wrk(m816_t *c, uint32_t a, uint8_t v, int k) { c->wr(c->ctx, a & 0xffffff, v, k); after_cycle(c); }
static void io(m816_t *c, uint32_t a) { c->io(c->ctx, a & 0xffffff, 0); after_cycle(c); }
static uint8_t rd(m816_t *c, uint32_t a) { return rdk(c, a, VDA); }
static void wr(m816_t *c, uint32_t a, uint8_t v) { wrk(c, a, v, VDA); }
static uint8_t fetch(m816_t *c) { uint8_t v = rdk(c, PCA(c), VPA); c->pc++; return v; }
static void io_pc(m816_t *c) { io(c, PCA(c)); }                 /* at the next byte */
static void io_pc1(m816_t *c) { io(c, (uint32_t)c->pbr << 16 | (uint16_t)(c->pc - 1)); }  /* at the byte just read */

/* addresses: data addresses carry into the next bank; those in bank 0
 * (direct page, stack) wrap within it */
static uint32_t inc24(uint32_t a) { return (a + 1) & 0xffffff; }
static uint32_t inc0(uint32_t a) { return (uint16_t)(a + 1); }

/* ---- the stack ---- */
/* the old 6502 instructions keep S in page 1 in emulation mode; the
 * new ones use the whole 16 bits until the instruction ends */
static void push(m816_t *c, uint8_t v)
{
    wr(c, c->s, v);
    c->s--;
    if (c->e) c->s = 0x100 | (c->s & 0xff);
}
static uint8_t pull(m816_t *c)
{
    c->s++;
    if (c->e) c->s = 0x100 | (c->s & 0xff);
    return rd(c, c->s);
}
static void pushn(m816_t *c, uint8_t v) { wr(c, c->s, v); c->s--; }
static uint8_t pulln(m816_t *c) { c->s++; return rd(c, c->s); }
static void fix_s(m816_t *c) { if (c->e) c->s = 0x100 | (c->s & 0xff); }

/* ---- flags ---- */
static void setf(m816_t *c, uint8_t f, int on) { c->p = on ? (c->p | f) : (c->p & ~f); }
static void nz8(m816_t *c, uint8_t v) { setf(c, N, v & 0x80); setf(c, Z, !v); }
static void nz16(m816_t *c, uint16_t v) { setf(c, N, v & 0x8000); setf(c, Z, !v); }
static void nzw(m816_t *c, uint16_t v, int w16) { if (w16) nz16(c, v); else nz8(c, (uint8_t)v); }

/* the P register's rules: X set clears the index registers' high
 * bytes; emulation mode keeps M and X set */
static void set_p(m816_t *c, uint8_t v)
{
    if (c->e) v |= MF | XF;
    c->p = v;
    if (c->p & XF) { c->x &= 0xff; c->y &= 0xff; }
}

/* ---- arithmetic ---- */
static void adc(m816_t *c, uint16_t m, int w16)
{
    unsigned a = w16 ? c->a : (c->a & 0xff), cin = c->p & C, r, sign = w16 ? 0x8000 : 0x80;
    unsigned mask = w16 ? 0xffff : 0xff;
    if (c->p & D) {
        int digits = w16 ? 4 : 2, i;
        unsigned res = 0, cy = cin, bin = 0;
        for (i = 0; i < digits; i++) {
            unsigned d = ((a >> (4 * i)) & 15) + ((m >> (4 * i)) & 15) + cy;
            if (i == digits - 1) bin = res | (d << (4 * i));     /* before the top digit's correction */
            if (d > 9) d += 6;
            cy = d > 15;
            res |= (d & 15) << (4 * i);
        }
        setf(c, V, ~(a ^ m) & (a ^ bin) & sign);
        r = res; setf(c, C, cy);
    } else {
        r = a + (m & mask) + cin;
        setf(c, V, ~(a ^ m) & (a ^ r) & sign);
        setf(c, C, r > mask);
    }
    r &= mask;
    if (w16) c->a = (uint16_t)r; else c->a = (c->a & 0xff00) | r;
    nzw(c, (uint16_t)r, w16);
}
static void sbc(m816_t *c, uint16_t m, int w16)
{
    unsigned a = w16 ? c->a : (c->a & 0xff), cin = c->p & C, r, sign = w16 ? 0x8000 : 0x80;
    unsigned mask = w16 ? 0xffff : 0xff;
    if (c->p & D) {
        int digits = w16 ? 4 : 2, i;
        unsigned res = 0, bw = !cin, bin = 0;
        unsigned mm = ~m & mask;
        for (i = 0; i < digits; i++) {
            /* a + (15 - digit) + carry, corrected downwards */
            int d = (int)((a >> (4 * i)) & 15) + (int)((mm >> (4 * i)) & 15) + (int)!bw;
            if (i == digits - 1) bin = res | ((unsigned)d << (4 * i));
            if (d <= 15) { d -= 6; bw = 1; } else bw = 0;
            res |= ((unsigned)d & 15) << (4 * i);
        }
        setf(c, V, ~(a ^ mm) & (a ^ bin) & sign);
        r = res; setf(c, C, !bw);
    } else {
        unsigned mm = ~m & mask;
        r = a + mm + cin;
        setf(c, V, ~(a ^ mm) & (a ^ r) & sign);
        setf(c, C, r > mask);
    }
    r &= mask;
    if (w16) c->a = (uint16_t)r; else c->a = (c->a & 0xff00) | r;
    nzw(c, (uint16_t)r, w16);
}
static void cmp(m816_t *c, uint16_t reg, uint16_t m, int w16)
{
    unsigned mask = w16 ? 0xffff : 0xff;
    unsigned r = (reg & mask) + (~m & mask) + 1;
    setf(c, C, r > mask);
    nzw(c, (uint16_t)r, w16);
}

/* ---- addressing ---- */
enum { AM_IMM, AM_ABS, AM_ABSX, AM_ABSY, AM_LONG, AM_LONGX, AM_DP, AM_DPX, AM_DPY,
       AM_DPI, AM_DPXI, AM_DPIY, AM_DPIL, AM_DPILY, AM_SR, AM_SRIY };

/* a direct-page address, with the emulation mode's wrap in the page
 * when the direct register's low byte is 0 */
static uint16_t dpa(m816_t *c, unsigned off)
{
    if (c->e && !(c->d & 0xff)) return (c->d & 0xff00) | (off & 0xff);
    return (uint16_t)(c->d + off);
}
static void dp_extra(m816_t *c) { if (c->d & 0xff) io_pc1(c); }

/* the cycles that make the address; *b0 = 1 when the data's second
 * byte stays in bank 0 */
static uint32_t ea_of(m816_t *c, int am, int wrt, int *b0)
{
    unsigned o, lo, hi, bk;
    uint32_t base, ea;
    *b0 = 0;
    switch (am) {
    case AM_ABS:
        lo = fetch(c); hi = fetch(c);
        return (uint32_t)c->dbr << 16 | hi << 8 | lo;
    case AM_ABSX: case AM_ABSY: {
        uint16_t ix = am == AM_ABSX ? c->x : c->y;
        lo = fetch(c); hi = fetch(c);
        base = (uint32_t)c->dbr << 16 | hi << 8 | lo;
        ea = (base + ix) & 0xffffff;
        if (wrt || !X8(c) || ((lo + (ix & 0xff)) > 0xff))
            io(c, (base & 0xffff00) | ((lo + ix) & 0xff));
        return ea; }
    case AM_LONG: case AM_LONGX:
        lo = fetch(c); hi = fetch(c); bk = fetch(c);
        ea = bk << 16 | hi << 8 | lo;
        if (am == AM_LONGX) ea = (ea + c->x) & 0xffffff;
        return ea;
    case AM_DP:
        o = fetch(c); dp_extra(c); *b0 = 1;
        return (uint16_t)(c->d + o);
    case AM_DPX: case AM_DPY:
        o = fetch(c); dp_extra(c); io_pc1(c); *b0 = 1;
        return dpa(c, o + (am == AM_DPX ? c->x : c->y));
    case AM_DPI:
        o = fetch(c); dp_extra(c);
        lo = rd(c, dpa(c, o)); hi = rd(c, dpa(c, o + 1));
        return (uint32_t)c->dbr << 16 | hi << 8 | lo;
    case AM_DPXI: {
        uint16_t p0;
        o = fetch(c); dp_extra(c); io_pc1(c);
        if (c->e && !(c->d & 0xff)) {
            p0 = dpa(c, o + c->x);
            lo = rd(c, p0); hi = rd(c, (c->d & 0xff00) | ((p0 + 1) & 0xff));
        } else {
            p0 = (uint16_t)(c->d + o + c->x);
            lo = rd(c, p0); hi = rd(c, (uint16_t)(p0 + 1));
        }
        return (uint32_t)c->dbr << 16 | hi << 8 | lo; }
    case AM_DPIY:
        o = fetch(c); dp_extra(c);
        lo = rd(c, dpa(c, o)); hi = rd(c, dpa(c, o + 1));
        base = (uint32_t)c->dbr << 16 | hi << 8 | lo;
        if (wrt || !X8(c) || ((lo + (c->y & 0xff)) > 0xff))
            io(c, (base & 0xffff00) | ((lo + c->y) & 0xff));
        return (base + c->y) & 0xffffff;
    case AM_DPIL: case AM_DPILY:
        o = fetch(c); dp_extra(c);
        lo = rd(c, (uint16_t)(c->d + o)); hi = rd(c, (uint16_t)(c->d + o + 1)); bk = rd(c, (uint16_t)(c->d + o + 2));
        ea = bk << 16 | hi << 8 | lo;
        if (am == AM_DPILY) ea = (ea + c->y) & 0xffffff;
        return ea;
    case AM_SR:
        o = fetch(c); io_pc1(c); *b0 = 1;
        return (uint16_t)(c->s + o);
    case AM_SRIY:
        o = fetch(c); io_pc1(c);
        lo = rd(c, (uint16_t)(c->s + o)); hi = rd(c, (uint16_t)(c->s + o + 1));
        io(c, (uint16_t)(c->s + o + 1));
        base = (uint32_t)c->dbr << 16 | hi << 8 | lo;
        return (base + c->y) & 0xffffff;
    }
    return 0;
}

/* read an operand of 1 or 2 bytes */
static uint16_t rd_op(m816_t *c, int am, int w16)
{
    int b0;
    uint32_t ea;
    uint16_t v;
    if (am == AM_IMM) {
        v = fetch(c);
        if (w16) v |= fetch(c) << 8;
        return v;
    }
    ea = ea_of(c, am, 0, &b0);
    v = rd(c, ea);
    if (w16) v |= rd(c, b0 ? inc0(ea) : inc24(ea)) << 8;
    return v;
}
static void wr_op(m816_t *c, int am, int w16, uint16_t v)
{
    int b0;
    uint32_t ea = ea_of(c, am, 1, &b0);
    wr(c, ea, (uint8_t)v);
    if (w16) wr(c, b0 ? inc0(ea) : inc24(ea), v >> 8);
}

/* read-modify-write: the operations on a value of 8 or 16 bits */
enum { R_ASL, R_ROL, R_LSR, R_ROR, R_INC, R_DEC, R_TSB, R_TRB };
static uint16_t rmw_fn(m816_t *c, int f, uint16_t v, int w16)
{
    unsigned sign = w16 ? 0x8000 : 0x80, mask = w16 ? 0xffff : 0xff, r = v;
    switch (f) {
    case R_ASL: setf(c, C, v & sign); r = (v << 1) & mask; break;
    case R_ROL: r = ((v << 1) | (c->p & C)) & mask; setf(c, C, v & sign); break;
    case R_LSR: setf(c, C, v & 1); r = v >> 1; break;
    case R_ROR: r = (v >> 1) | ((c->p & C) ? sign : 0); setf(c, C, v & 1); break;
    case R_INC: r = (v + 1) & mask; break;
    case R_DEC: r = (v - 1) & mask; break;
    case R_TSB: setf(c, Z, !((c->a & mask) & v)); return (uint16_t)(v | (c->a & mask));
    case R_TRB: setf(c, Z, !((c->a & mask) & v)); return (uint16_t)(v & ~(c->a & mask) & mask);
    }
    nzw(c, (uint16_t)r, w16);
    return (uint16_t)r;
}
static void rmw(m816_t *c, int am, int f)
{
    int b0, w16 = !M8(c);
    uint32_t ea = ea_of(c, am, 1, &b0), ea1 = b0 ? inc0(ea) : inc24(ea);
    uint16_t v = rdk(c, ea, VDA | MLB);
    if (w16) v |= rdk(c, ea1, VDA | MLB) << 8;
    if (c->e) wrk(c, ea, (uint8_t)v, MLB);         /* emulation: the old value written back, as a 6502 does (VDA not given) */
    else { c->io(c->ctx, (w16 ? ea1 : ea) & 0xffffff, MLB); after_cycle(c); }
    v = rmw_fn(c, f, v, w16);
    if (w16) wrk(c, ea1, v >> 8, VDA | MLB);
    wrk(c, ea, (uint8_t)v, VDA | MLB);
}

/* ---- interrupts ---- */
enum { V_COP, V_BRK, V_ABORT, V_NMI, V_IRQ };
static void vector(m816_t *c, unsigned which, int brk)
{
    static const uint16_t nat[] = { 0xffe4, 0xffe6, 0xffe8, 0xffea, 0xffee };
    static const uint16_t emu[] = { 0xfff4, 0xfffe, 0xfff8, 0xfffa, 0xfffe };
    uint16_t va = c->e ? emu[which] : nat[which];
    uint8_t lo, hi;
    if (!c->e) push(c, c->pbr);
    push(c, c->pc >> 8);
    push(c, (uint8_t)c->pc);
    push(c, c->e ? ((c->p & ~M816_B) | (brk ? M816_B : 0) | MF) : c->p);
    c->p = (c->p | I) & ~D;
    c->pbr = 0;
    lo = rdk(c, va, VDA | VPB);
    hi = rdk(c, va + 1, VDA | VPB);
    c->pc = hi << 8 | lo;
}
static void interrupt(m816_t *c)
{
    int nmi;
    io(c, PCA(c));
    io(c, PCA(c));
    nmi = c->nmi_latch;         /* decided here; the pushes follow */
    if (nmi) c->nmi_latch = 0;
    vector(c, nmi ? V_NMI : V_IRQ, 0);
}

void m816_reset(m816_t *c)
{
    c->k = 0; c->take = 0; c->wai = 0; c->stp = 0;
    c->nmi_latch = 0; c->nmi_prev = c->nmi_line;
    c->e = 1; c->d = 0; c->dbr = 0; c->pbr = 0;
    c->p = (c->p | MF | XF | I) & ~D;
    c->x &= 0xff; c->y &= 0xff; c->s = 0x100 | (c->s & 0xff);
    io(c, PCA(c)); io(c, PCA(c));
    rd(c, c->s); rd(c, 0x100 | ((c->s - 1) & 0xff)); rd(c, 0x100 | ((c->s - 2) & 0xff));
    c->s = 0x100 | ((c->s - 3) & 0xff);
    {
        uint8_t lo = rdk(c, 0xfffc, VDA | VPB), hi = rdk(c, 0xfffd, VDA | VPB);
        c->pc = hi << 8 | lo;
    }
}

/* ---- branches ---- */
static void branch(m816_t *c, int taken)
{
    int8_t off = (int8_t)fetch(c);
    uint16_t to;
    if (!taken) return;
    to = (uint16_t)(c->pc + off);
    io_pc1(c);
    if (c->e && ((to ^ c->pc) & 0xff00)) io_pc1(c);
    c->pc = to;
}

/* ---- the instructions ---- */

/* a transfer to a register: its width is the destination's */
static void ld_a(m816_t *c, uint16_t v) { if (M8(c)) { c->a = (c->a & 0xff00) | (v & 0xff); nz8(c, (uint8_t)v); } else { c->a = v; nz16(c, v); } }
static void ld_x(m816_t *c, uint16_t *r, uint16_t v) { if (X8(c)) { *r = v & 0xff; nz8(c, (uint8_t)v); } else { *r = v; nz16(c, v); } }

static void push_w(m816_t *c, uint16_t v, int w16) { if (w16) push(c, v >> 8); push(c, (uint8_t)v); }
static uint16_t pull_w(m816_t *c, int w16) { uint16_t v = pull(c); if (w16) v |= pull(c) << 8; return v; }

static int g1_am(int op)
{
    switch (op & 0x1f) {
    case 0x01: return AM_DPXI; case 0x03: return AM_SR; case 0x05: return AM_DP; case 0x07: return AM_DPIL;
    case 0x09: return AM_IMM; case 0x0d: return AM_ABS; case 0x0f: return AM_LONG;
    case 0x11: return AM_DPIY; case 0x12: return AM_DPI; case 0x13: return AM_SRIY; case 0x15: return AM_DPX;
    case 0x17: return AM_DPILY; case 0x19: return AM_ABSY; case 0x1d: return AM_ABSX; case 0x1f: return AM_LONGX;
    }
    return -1;
}

static void exec(m816_t *c, uint8_t op)
{
    int w16 = !M8(c), xw16 = !X8(c), am;
    uint16_t v;
    uint8_t lo, hi, bk;

    /* the eight accumulator operations, in their fifteen addressing modes */
    am = g1_am(op);
    if (am >= 0 && op != 0x89) {
        switch (op >> 5) {
        case 0: v = rd_op(c, am, w16); ld_a(c, (c->a | v)); return;
        case 1: v = rd_op(c, am, w16); ld_a(c, c->a & v); return;
        case 2: v = rd_op(c, am, w16); ld_a(c, c->a ^ v); return;
        case 3: v = rd_op(c, am, w16); adc(c, v, w16); return;
        case 4: wr_op(c, am, w16, c->a); return;
        case 5: v = rd_op(c, am, w16); ld_a(c, v); return;
        case 6: v = rd_op(c, am, w16); cmp(c, c->a, v, w16); return;
        case 7: v = rd_op(c, am, w16); sbc(c, v, w16); return;
        }
    }

    switch (op) {
    /* shifts, rotates, increments: memory */
    case 0x06: rmw(c, AM_DP, R_ASL); return;   case 0x0e: rmw(c, AM_ABS, R_ASL); return;
    case 0x16: rmw(c, AM_DPX, R_ASL); return;  case 0x1e: rmw(c, AM_ABSX, R_ASL); return;
    case 0x26: rmw(c, AM_DP, R_ROL); return;   case 0x2e: rmw(c, AM_ABS, R_ROL); return;
    case 0x36: rmw(c, AM_DPX, R_ROL); return;  case 0x3e: rmw(c, AM_ABSX, R_ROL); return;
    case 0x46: rmw(c, AM_DP, R_LSR); return;   case 0x4e: rmw(c, AM_ABS, R_LSR); return;
    case 0x56: rmw(c, AM_DPX, R_LSR); return;  case 0x5e: rmw(c, AM_ABSX, R_LSR); return;
    case 0x66: rmw(c, AM_DP, R_ROR); return;   case 0x6e: rmw(c, AM_ABS, R_ROR); return;
    case 0x76: rmw(c, AM_DPX, R_ROR); return;  case 0x7e: rmw(c, AM_ABSX, R_ROR); return;
    case 0xc6: rmw(c, AM_DP, R_DEC); return;   case 0xce: rmw(c, AM_ABS, R_DEC); return;
    case 0xd6: rmw(c, AM_DPX, R_DEC); return;  case 0xde: rmw(c, AM_ABSX, R_DEC); return;
    case 0xe6: rmw(c, AM_DP, R_INC); return;   case 0xee: rmw(c, AM_ABS, R_INC); return;
    case 0xf6: rmw(c, AM_DPX, R_INC); return;  case 0xfe: rmw(c, AM_ABSX, R_INC); return;
    case 0x04: rmw(c, AM_DP, R_TSB); return;   case 0x0c: rmw(c, AM_ABS, R_TSB); return;
    case 0x14: rmw(c, AM_DP, R_TRB); return;   case 0x1c: rmw(c, AM_ABS, R_TRB); return;
    /* ... the accumulator */
    case 0x0a: case 0x2a: case 0x4a: case 0x6a: case 0x1a: case 0x3a: {
        static const int f[] = { R_ASL, R_ROL, R_LSR, R_ROR };
        int fn = op == 0x1a ? R_INC : op == 0x3a ? R_DEC : f[op >> 5];
        io_pc(c);
        v = rmw_fn(c, fn, w16 ? c->a : (c->a & 0xff), w16);
        c->a = w16 ? v : ((c->a & 0xff00) | (v & 0xff));
        return; }

    /* BIT */
    case 0x89: v = rd_op(c, AM_IMM, w16); setf(c, Z, !(v & c->a & (w16 ? 0xffff : 0xff))); return;
    case 0x24: case 0x2c: case 0x34: case 0x3c:
        v = rd_op(c, op == 0x24 ? AM_DP : op == 0x2c ? AM_ABS : op == 0x34 ? AM_DPX : AM_ABSX, w16);
        setf(c, Z, !(v & c->a & (w16 ? 0xffff : 0xff)));
        setf(c, N, v & (w16 ? 0x8000 : 0x80));
        setf(c, V, v & (w16 ? 0x4000 : 0x40));
        return;

    /* the index registers */
    case 0xa0: ld_x(c, &c->y, rd_op(c, AM_IMM, xw16)); return;
    case 0xa4: ld_x(c, &c->y, rd_op(c, AM_DP, xw16)); return;
    case 0xac: ld_x(c, &c->y, rd_op(c, AM_ABS, xw16)); return;
    case 0xb4: ld_x(c, &c->y, rd_op(c, AM_DPX, xw16)); return;
    case 0xbc: ld_x(c, &c->y, rd_op(c, AM_ABSX, xw16)); return;
    case 0xa2: ld_x(c, &c->x, rd_op(c, AM_IMM, xw16)); return;
    case 0xa6: ld_x(c, &c->x, rd_op(c, AM_DP, xw16)); return;
    case 0xae: ld_x(c, &c->x, rd_op(c, AM_ABS, xw16)); return;
    case 0xb6: ld_x(c, &c->x, rd_op(c, AM_DPY, xw16)); return;
    case 0xbe: ld_x(c, &c->x, rd_op(c, AM_ABSY, xw16)); return;
    case 0x84: wr_op(c, AM_DP, xw16, c->y); return;
    case 0x8c: wr_op(c, AM_ABS, xw16, c->y); return;
    case 0x94: wr_op(c, AM_DPX, xw16, c->y); return;
    case 0x86: wr_op(c, AM_DP, xw16, c->x); return;
    case 0x8e: wr_op(c, AM_ABS, xw16, c->x); return;
    case 0x96: wr_op(c, AM_DPY, xw16, c->x); return;
    case 0xc0: cmp(c, c->y, rd_op(c, AM_IMM, xw16), xw16); return;
    case 0xc4: cmp(c, c->y, rd_op(c, AM_DP, xw16), xw16); return;
    case 0xcc: cmp(c, c->y, rd_op(c, AM_ABS, xw16), xw16); return;
    case 0xe0: cmp(c, c->x, rd_op(c, AM_IMM, xw16), xw16); return;
    case 0xe4: cmp(c, c->x, rd_op(c, AM_DP, xw16), xw16); return;
    case 0xec: cmp(c, c->x, rd_op(c, AM_ABS, xw16), xw16); return;

    /* STZ */
    case 0x64: wr_op(c, AM_DP, w16, 0); return;
    case 0x74: wr_op(c, AM_DPX, w16, 0); return;
    case 0x9c: wr_op(c, AM_ABS, w16, 0); return;
    case 0x9e: wr_op(c, AM_ABSX, w16, 0); return;

    /* branches */
    case 0x10: branch(c, !(c->p & N)); return;
    case 0x30: branch(c, c->p & N); return;
    case 0x50: branch(c, !(c->p & V)); return;
    case 0x70: branch(c, c->p & V); return;
    case 0x90: branch(c, !(c->p & C)); return;
    case 0xb0: branch(c, c->p & C); return;
    case 0xd0: branch(c, !(c->p & Z)); return;
    case 0xf0: branch(c, c->p & Z); return;
    case 0x80: branch(c, 1); return;
    case 0x82: lo = fetch(c); hi = fetch(c); io_pc1(c); c->pc = (uint16_t)(c->pc + (hi << 8 | lo)); return;

    /* flags */
    case 0x18: io_pc(c); c->p &= ~C; return;
    case 0x38: io_pc(c); c->p |= C; return;
    case 0x58: io_pc(c); c->p &= ~I; return;
    case 0x78: io_pc(c); c->p |= I; return;
    case 0xb8: io_pc(c); c->p &= ~V; return;
    case 0xd8: io_pc(c); c->p &= ~D; return;
    case 0xf8: io_pc(c); c->p |= D; return;
    case 0xc2: v = fetch(c); io_pc1(c); set_p(c, c->p & ~v); return;
    case 0xe2: v = fetch(c); io_pc1(c); set_p(c, c->p | v); return;
    case 0xfb: {
        int e = c->p & C;
        io_pc(c);
        setf(c, C, c->e);
        c->e = e;
        if (c->e) { c->p |= MF | XF; c->x &= 0xff; c->y &= 0xff; c->s = 0x100 | (c->s & 0xff); }
        return; }

    /* transfers */
    case 0xaa: io_pc(c); ld_x(c, &c->x, c->a); return;
    case 0xa8: io_pc(c); ld_x(c, &c->y, c->a); return;
    case 0x8a: io_pc(c); ld_a(c, c->x); return;
    case 0x98: io_pc(c); ld_a(c, c->y); return;
    case 0x9b: io_pc(c); ld_x(c, &c->y, c->x); return;
    case 0xbb: io_pc(c); ld_x(c, &c->x, c->y); return;
    case 0xba: io_pc(c); ld_x(c, &c->x, c->s); return;
    case 0x9a: io_pc(c); c->s = c->e ? (0x100 | (c->x & 0xff)) : c->x; return;
    case 0x5b: io_pc(c); c->d = c->a; nz16(c, c->d); return;
    case 0x7b: io_pc(c); c->a = c->d; nz16(c, c->a); return;
    case 0x1b: io_pc(c); c->s = c->e ? (0x100 | (c->a & 0xff)) : c->a; return;
    case 0x3b: io_pc(c); c->a = c->s; nz16(c, c->a); return;
    case 0xeb: io_pc(c); io_pc(c); c->a = (uint16_t)(c->a << 8 | c->a >> 8); nz8(c, (uint8_t)c->a); return;

    /* increments of the index registers */
    case 0xe8: io_pc(c); ld_x(c, &c->x, c->x + 1); return;
    case 0xc8: io_pc(c); ld_x(c, &c->y, c->y + 1); return;
    case 0xca: io_pc(c); ld_x(c, &c->x, c->x - 1); return;
    case 0x88: io_pc(c); ld_x(c, &c->y, c->y - 1); return;

    /* the stack */
    case 0x48: io_pc(c); push_w(c, c->a, w16); return;
    case 0xda: io_pc(c); push_w(c, c->x, xw16); return;
    case 0x5a: io_pc(c); push_w(c, c->y, xw16); return;
    case 0x08: io_pc(c); push(c, c->e ? (c->p | M816_B | MF) : c->p); return;
    case 0x8b: io_pc(c); pushn(c, c->dbr); fix_s(c); return;
    case 0x4b: io_pc(c); pushn(c, c->pbr); fix_s(c); return;
    case 0x0b: io_pc(c); pushn(c, c->d >> 8); pushn(c, (uint8_t)c->d); fix_s(c); return;
    case 0x68: io_pc(c); io_pc(c); ld_a(c, pull_w(c, w16)); return;
    case 0xfa: io_pc(c); io_pc(c); ld_x(c, &c->x, pull_w(c, xw16)); return;
    case 0x7a: io_pc(c); io_pc(c); ld_x(c, &c->y, pull_w(c, xw16)); return;
    case 0x28: io_pc(c); io_pc(c); set_p(c, pull(c)); return;
    case 0xab: io_pc(c); io_pc(c); c->dbr = pulln(c); fix_s(c); nz8(c, c->dbr); return;
    case 0x2b: io_pc(c); io_pc(c); lo = pulln(c); hi = pulln(c); fix_s(c); c->d = hi << 8 | lo; nz16(c, c->d); return;
    case 0xf4: lo = fetch(c); hi = fetch(c); pushn(c, hi); pushn(c, lo); fix_s(c); return;
    case 0xd4: {
        unsigned o = fetch(c);
        dp_extra(c);
        lo = rd(c, (uint16_t)(c->d + o)); hi = rd(c, (uint16_t)(c->d + o + 1));
        pushn(c, hi); pushn(c, lo); fix_s(c);
        return; }
    case 0x62: lo = fetch(c); hi = fetch(c); io_pc1(c); v = (uint16_t)(c->pc + (hi << 8 | lo)); pushn(c, v >> 8); pushn(c, (uint8_t)v); fix_s(c); return;

    /* jumps and calls */
    case 0x4c: lo = fetch(c); hi = fetch(c); c->pc = hi << 8 | lo; return;
    case 0x5c: lo = fetch(c); hi = fetch(c); bk = fetch(c); c->pc = hi << 8 | lo; c->pbr = bk; return;
    case 0x6c: { uint16_t a; lo = fetch(c); hi = fetch(c); a = hi << 8 | lo;
        lo = rd(c, a); hi = rd(c, (uint16_t)(a + 1)); c->pc = hi << 8 | lo; return; }
    case 0x7c: { uint16_t a; lo = fetch(c); hi = fetch(c); a = (uint16_t)((hi << 8 | lo) + c->x); io_pc1(c);
        lo = rd(c, (uint32_t)c->pbr << 16 | a); hi = rd(c, (uint32_t)c->pbr << 16 | (uint16_t)(a + 1)); c->pc = hi << 8 | lo; return; }
    case 0xdc: { uint16_t a; lo = fetch(c); hi = fetch(c); a = hi << 8 | lo;
        lo = rd(c, a); hi = rd(c, (uint16_t)(a + 1)); bk = rd(c, (uint16_t)(a + 2)); c->pc = hi << 8 | lo; c->pbr = bk; return; }
    case 0x20: lo = fetch(c); hi = fetch(c); io_pc1(c); c->pc--; push(c, c->pc >> 8); push(c, (uint8_t)c->pc); c->pc = hi << 8 | lo; return;
    case 0x22:
        lo = fetch(c); hi = fetch(c);
        pushn(c, c->pbr); io(c, (uint16_t)(c->s + 1));
        bk = fetch(c); c->pc--;
        pushn(c, c->pc >> 8); pushn(c, (uint8_t)c->pc); fix_s(c);
        c->pc = hi << 8 | lo; c->pbr = bk;
        return;
    case 0xfc: { uint16_t a;
        lo = fetch(c);
        pushn(c, c->pc >> 8); pushn(c, (uint8_t)c->pc);
        hi = fetch(c); io_pc1(c);
        a = (uint16_t)((hi << 8 | lo) + c->x);
        fix_s(c);
        lo = rd(c, (uint32_t)c->pbr << 16 | a); hi = rd(c, (uint32_t)c->pbr << 16 | (uint16_t)(a + 1));
        c->pc = hi << 8 | lo; return; }
    case 0x60: io_pc(c); io_pc(c); lo = pull(c); hi = pull(c); io(c, c->s); c->pc = (uint16_t)((hi << 8 | lo) + 1); return;
    case 0x6b: io_pc(c); io_pc(c); lo = pulln(c); hi = pulln(c); bk = pulln(c); fix_s(c); c->pc = (uint16_t)((hi << 8 | lo) + 1); c->pbr = bk; return;
    case 0x40:
        io_pc(c); io_pc(c);
        set_p(c, pull(c));
        lo = pull(c); hi = pull(c); c->pc = hi << 8 | lo;
        if (!c->e) c->pbr = pull(c);
        return;
    case 0x00: fetch(c); vector(c, V_BRK, 1); return;
    case 0x02: fetch(c); vector(c, V_COP, 1); return;

    /* the block moves */
    case 0x54: case 0x44: {
        uint8_t db = fetch(c), sb = fetch(c);
        c->dbr = db;
        v = rd(c, (uint32_t)sb << 16 | c->x);
        wr(c, (uint32_t)db << 16 | c->y, (uint8_t)v);
        io(c, (uint32_t)db << 16 | c->y);
        io(c, (uint32_t)db << 16 | c->y);
        if (op == 0x54) { c->x++; c->y++; } else { c->x--; c->y--; }
        if (X8(c)) { c->x &= 0xff; c->y &= 0xff; }
        c->a--;
        if (c->a != 0xffff) c->pc -= 3;
        return; }

    /* the rest */
    case 0xea: io_pc(c); return;
    case 0x42: io_pc(c); c->pc++; return;     /* WDM: its second byte is not read */
    case 0xcb: io_pc(c); io_pc(c); c->wai = 1; return;
    case 0xdb: io_pc(c); io_pc(c); c->stp = 1; return;
    }
}

int m816_step(m816_t *c)
{
    uint8_t op;
    c->k = 0;
    if (c->stp) { io(c, PCA(c)); return c->k; }
    if (c->wai) {
        io(c, PCA(c));
        if (c->nmi_latch || c->irq_line) { c->wai = 0; c->take = poll(c); }
        return c->k;
    }
    if (c->take) { c->take = 0; interrupt(c); return c->k; }
    op = rdk(c, PCA(c), VDA | VPA);
    c->pc++;
    exec(c, op);
    c->take = c->k >= 2 ? c->hist[c->k - 2] : 0;
    return c->k;
}
