/*
 * mach65 -- reference model of the 8-bit core (m65). See m65.h.
 *
 * Written an instruction at a time: each reads and writes the bus in
 * the order and at the addresses the real processor does, dummy
 * accesses included, so the list of calls is the list of bus cycles.
 * The gateware (rtl/cpu/m65/m65.v) is written the other way, as a
 * state machine a cycle at a time; the two meet in the tests.
 *
 * Sources: MOS-PM, MOS-HM (appendix A, the cycle-by-cycle bus
 * tables), UNINT, SST-65. Interrupt polling: NESDEV-INT.
 */
#include "m65.h"
#include "m65_dec.h"

#define C M65_C
#define Z M65_Z
#define I M65_I
#define D M65_D
#define B M65_B
#define U M65_U
#define V M65_V
#define N M65_N

static void after_cycle(m65_t *c)
{
    if (c->nmi_line && !c->nmi_prev) c->nmi_latch = 1;
    c->nmi_prev = c->nmi_line;
    if (c->k < 16)
        c->hist[c->k] = c->nmi_latch || (c->irq_line && !(c->p & I));
    c->k++;
    c->cycles++;
}
static uint8_t rd(m65_t *c, uint16_t a) { uint8_t v = c->rd(c->ctx, a); after_cycle(c); return v; }
static void wr(m65_t *c, uint16_t a, uint8_t v) { c->wr(c->ctx, a, v); after_cycle(c); }

static void nz(m65_t *c, uint8_t v) { c->p = (c->p & ~(N | Z)) | (v & N) | (v ? 0 : Z); }
static void setc(m65_t *c, int on) { c->p = on ? (c->p | C) : (c->p & ~C); }
static void setv(m65_t *c, int on) { c->p = on ? (c->p | V) : (c->p & ~V); }

static void adc(m65_t *c, uint8_t m)
{
    unsigned cin = c->p & C;
    unsigned sum = c->a + m + cin;
    if (c->decimal && (c->p & D)) {
        /* NMOS decimal mode: Z from the binary sum, N and V from the
         * high digit before its correction (UNINT, MOS-PM 3.2.2) */
        unsigned al = (c->a & 15) + (m & 15) + cin;
        if (al > 9) al += 6;
        unsigned ah = (c->a >> 4) + (m >> 4) + (al > 15);
        c->p = (c->p & ~(N | Z | V | C)) | ((sum & 0xff) ? 0 : Z) | ((ah & 8) ? N : 0);
        if (~(c->a ^ m) & (c->a ^ (ah << 4)) & 0x80) c->p |= V;
        if (ah > 9) ah += 6;
        if (ah > 15) c->p |= C;
        c->a = (uint8_t)((ah << 4) | (al & 15));
        return;
    }
    setv(c, ~(c->a ^ m) & (c->a ^ sum) & 0x80);
    setc(c, sum > 0xff);
    c->a = (uint8_t)sum;
    nz(c, c->a);
}
static void sbc(m65_t *c, uint8_t m)
{
    if (c->decimal && (c->p & D)) {
        unsigned cin = c->p & C;
        unsigned diff = c->a - m - !cin;
        int al = (c->a & 15) - (m & 15) - !cin;
        int ah = (c->a >> 4) - (m >> 4);
        if (al < 0) { al -= 6; ah--; }
        if (ah < 0) ah -= 6;
        setv(c, (c->a ^ m) & (c->a ^ diff) & 0x80);
        setc(c, diff < 0x100);
        nz(c, (uint8_t)diff);
        c->a = (uint8_t)((ah << 4) | (al & 15));
        return;
    }
    {
        int dsave = c->decimal;
        c->decimal = 0;
        adc(c, (uint8_t)~m);
        c->decimal = dsave;
    }
}
static void cmp(m65_t *c, uint8_t r, uint8_t m) { setc(c, r >= m); nz(c, (uint8_t)(r - m)); }
static uint8_t asl(m65_t *c, uint8_t v) { setc(c, v & 0x80); v <<= 1; nz(c, v); return v; }
static uint8_t lsr(m65_t *c, uint8_t v) { setc(c, v & 1); v >>= 1; nz(c, v); return v; }
static uint8_t rol(m65_t *c, uint8_t v) { unsigned ci = c->p & C; setc(c, v & 0x80); v = (uint8_t)((v << 1) | ci); nz(c, v); return v; }
static uint8_t ror(m65_t *c, uint8_t v) { unsigned ci = c->p & C; setc(c, v & 1); v = (uint8_t)((v >> 1) | (ci << 7)); nz(c, v); return v; }

/* ARR: AND, then rotate right; the flags come out of the adder's
 * wiring and not the shifter's (UNINT). Decimal mode changes it more. */
static void arr(m65_t *c, uint8_t m)
{
    uint8_t t = c->a & m;
    uint8_t r = (uint8_t)((t >> 1) | ((c->p & C) << 7));
    if (c->decimal && (c->p & D)) {
        nz(c, r);
        c->p = (c->p & ~N) | ((c->p & C) ? N : 0);
        setv(c, (t ^ r) & 0x40);
        if ((t & 15) + (t & 1) > 5) r = (uint8_t)((r & 0xf0) | ((r + 6) & 15));
        if ((t & 0xf0) + (t & 0x10) > 0x50) { r = (uint8_t)(r + 0x60); setc(c, 1); } else setc(c, 0);
        c->a = r;
        return;
    }
    c->a = r;
    nz(c, r);
    setc(c, r & 0x40);
    setv(c, ((r >> 6) ^ (r >> 5)) & 1);
}

static void push(m65_t *c, uint8_t v) { wr(c, 0x100 | c->s, v); c->s--; }

/* Reads, writes or both at the operand, by the instruction's kind. */
static void operate(m65_t *c, int op, int kind, uint16_t ea, int imm, uint8_t hi1);

static void interrupt(m65_t *c, int brk, int reset)
{
    uint16_t vec;
    /* cycles 1 and 2 were the caller's for BRK; here for an interrupt */
    if (!brk) { rd(c, c->pc); rd(c, c->pc); }
    if (reset) {
        rd(c, 0x100 | c->s); c->s--; rd(c, 0x100 | c->s); c->s--; rd(c, 0x100 | c->s); c->s--;
        vec = 0xfffc;
    } else {
        push(c, (uint8_t)(c->pc >> 8));
        push(c, (uint8_t)c->pc);
        /* which vector is decided now: an NMI that arrived this late
         * takes over a BRK or an IRQ already under way */
        vec = c->nmi_latch ? 0xfffa : 0xfffe;
        c->nmi_latch = 0;
        push(c, (uint8_t)(c->p | U | (brk ? B : 0)) & (uint8_t)(brk ? 0xff : ~B));
    }
    c->p |= I;
    {
        uint8_t lo = rd(c, vec);
        uint8_t hi = rd(c, (uint16_t)(vec + 1));
        c->pc = (uint16_t)(lo | (hi << 8));
    }
}

void m65_reset(m65_t *c)
{
    c->k = 0; c->take = 0; c->jam = 0; c->nmi_latch = 0; c->nmi_prev = c->nmi_line;
    interrupt(c, 0, 1);
}

int m65_step(m65_t *c)
{
    uint8_t ir, lo, hi, zp;
    uint16_t ea = 0, base;
    int op, am, kind, imm = 0, taken, n0 = c->k = 0;
    uint8_t hi1 = 0;            /* high byte of the base address, plus one (SHA and its kin) */
    (void)n0;

    if (c->jam) { rd(c, 0xffff); return 1; }
    if (c->take) { c->take = 0; interrupt(c, 0, 0); return c->k; }

    ir = rd(c, c->pc++);
    op = m65_dec[ir][0]; am = m65_dec[ir][1]; kind = m65_dec[ir][2];

    switch (am) {
    case AM_IMP: case AM_ACC:
        break;
    case AM_IMM:
        ea = c->pc++; imm = 1;
        break;
    case AM_ZP:
        ea = rd(c, c->pc++);
        break;
    case AM_ZPX: case AM_ZPY:
        zp = rd(c, c->pc++);
        rd(c, zp);
        ea = (uint8_t)(zp + (am == AM_ZPX ? c->x : c->y));
        break;
    case AM_ABS:
        lo = rd(c, c->pc++); hi = rd(c, c->pc++);
        ea = (uint16_t)(lo | (hi << 8));
        break;
    case AM_ABX: case AM_ABY:
        lo = rd(c, c->pc++); hi = rd(c, c->pc++);
        base = (uint16_t)(lo | (hi << 8));
        ea = (uint16_t)(base + (am == AM_ABX ? c->x : c->y));
        hi1 = (uint8_t)(hi + 1);
        /* the address before the carry into its high byte is read
         * first: always when writing, otherwise only if there is a carry */
        if (kind != 1 || (ea ^ base) & 0xff00) {
            if (kind == 2 && (op == OP_SHA || op == OP_SHX || op == OP_SHY || op == OP_TAS))
                ;               /* these do the dummy read themselves */
            else
                rd(c, (uint16_t)((base & 0xff00) | (ea & 0xff)));
        }
        break;
    case AM_IZX:
        zp = rd(c, c->pc++);
        rd(c, zp);
        zp = (uint8_t)(zp + c->x);
        lo = rd(c, zp); hi = rd(c, (uint8_t)(zp + 1));
        ea = (uint16_t)(lo | (hi << 8));
        break;
    case AM_IZY:
        zp = rd(c, c->pc++);
        lo = rd(c, zp); hi = rd(c, (uint8_t)(zp + 1));
        base = (uint16_t)(lo | (hi << 8));
        ea = (uint16_t)(base + c->y);
        hi1 = (uint8_t)(hi + 1);
        if (kind != 1 || (ea ^ base) & 0xff00) {
            if (kind == 2 && op == OP_SHA)
                ;
            else
                rd(c, (uint16_t)((base & 0xff00) | (ea & 0xff)));
        }
        break;
    default:
        break;
    }

    switch (op) {
    case OP_BR: {
        int8_t off = (int8_t)rd(c, c->pc++);
        static const uint8_t flag[4] = { N, V, C, Z };
        taken = ((c->p & flag[ir >> 6]) != 0) == ((ir >> 5) & 1);
        if (taken) {
            uint16_t t = (uint16_t)(c->pc + off);
            rd(c, c->pc);
            if ((t ^ c->pc) & 0xff00) {
                rd(c, (uint16_t)((c->pc & 0xff00) | (t & 0xff)));
                c->pc = t;
                c->take = c->hist[0] | c->hist[2];
            } else {
                c->pc = t;
                c->take = c->hist[0];   /* not polled again: the odd one */
            }
            return c->k;
        }
        break;
    }
    case OP_JSR:
        lo = rd(c, c->pc++);
        rd(c, 0x100 | c->s);
        push(c, (uint8_t)(c->pc >> 8));
        push(c, (uint8_t)c->pc);
        hi = rd(c, c->pc);
        c->pc = (uint16_t)(lo | (hi << 8));
        break;
    case OP_JMP:
        lo = rd(c, c->pc++); hi = rd(c, c->pc++);
        if (am == AM_IND) {
            uint16_t p = (uint16_t)(lo | (hi << 8));
            lo = rd(c, p);
            hi = rd(c, (uint16_t)((p & 0xff00) | ((p + 1) & 0xff)));   /* no carry: the page wraps */
        }
        c->pc = (uint16_t)(lo | (hi << 8));
        break;
    case OP_RTS:
        rd(c, c->pc);
        rd(c, 0x100 | c->s); c->s++;
        lo = rd(c, 0x100 | c->s); c->s++;
        hi = rd(c, 0x100 | c->s);
        c->pc = (uint16_t)(lo | (hi << 8));
        rd(c, c->pc++);
        break;
    case OP_RTI:
        rd(c, c->pc);
        rd(c, 0x100 | c->s); c->s++;
        c->p = (uint8_t)((rd(c, 0x100 | c->s) & ~B) | U); c->s++;
        lo = rd(c, 0x100 | c->s); c->s++;
        hi = rd(c, 0x100 | c->s);
        c->pc = (uint16_t)(lo | (hi << 8));
        break;
    case OP_BRK:
        rd(c, c->pc++);
        interrupt(c, 1, 0);
        return c->k;            /* the handler's first instruction always runs */
    case OP_PHA: rd(c, c->pc); push(c, c->a); break;
    case OP_PHP: rd(c, c->pc); push(c, (uint8_t)(c->p | B | U)); break;
    case OP_PLA: rd(c, c->pc); rd(c, 0x100 | c->s); c->s++; c->a = rd(c, 0x100 | c->s); nz(c, c->a); break;
    case OP_PLP: rd(c, c->pc); rd(c, 0x100 | c->s); c->s++; c->p = (uint8_t)((rd(c, 0x100 | c->s) & ~B) | U); break;
    case OP_JAM:
        rd(c, c->pc); rd(c, 0xffff); rd(c, 0xfffe); rd(c, 0xfffe);
        c->jam = 1;
        return c->k;
    default:
        if (am == AM_IMP || am == AM_ACC) {
            rd(c, c->pc);
            operate(c, op, 0, 0, 0, 0);
        } else
            operate(c, op, kind, ea, imm, hi1);
        break;
    }
    c->take = c->k >= 2 ? c->hist[c->k - 2] : 0;
    return c->k;
}

static void operate(m65_t *c, int op, int kind, uint16_t ea, int imm, uint8_t hi1)
{
    uint8_t m = 0, r;
    (void)imm;
    if (kind == 1 || kind == 3) m = rd(c, ea);
    if (kind == 3) wr(c, ea, m);        /* the old value goes back first */

    switch (op) {
    /* loads, stores, transfers */
    case OP_LDA: c->a = m; nz(c, m); break;
    case OP_LDX: c->x = m; nz(c, m); break;
    case OP_LDY: c->y = m; nz(c, m); break;
    case OP_LAX: c->a = c->x = m; nz(c, m); break;
    case OP_STA: wr(c, ea, c->a); break;
    case OP_STX: wr(c, ea, c->x); break;
    case OP_STY: wr(c, ea, c->y); break;
    case OP_SAX: wr(c, ea, c->a & c->x); break;
    case OP_TAX: c->x = c->a; nz(c, c->x); break;
    case OP_TAY: c->y = c->a; nz(c, c->y); break;
    case OP_TXA: c->a = c->x; nz(c, c->a); break;
    case OP_TYA: c->a = c->y; nz(c, c->a); break;
    case OP_TSX: c->x = c->s; nz(c, c->x); break;
    case OP_TXS: c->s = c->x; break;
    /* arithmetic and logic */
    case OP_ORA: c->a |= m; nz(c, c->a); break;
    case OP_AND: c->a &= m; nz(c, c->a); break;
    case OP_EOR: c->a ^= m; nz(c, c->a); break;
    case OP_ADC: adc(c, m); break;
    case OP_SBC: sbc(c, m); break;
    case OP_CMP: cmp(c, c->a, m); break;
    case OP_CPX: cmp(c, c->x, m); break;
    case OP_CPY: cmp(c, c->y, m); break;
    case OP_BIT: c->p = (uint8_t)((c->p & ~(N | V | Z)) | (m & (N | V)) | ((c->a & m) ? 0 : Z)); break;
    case OP_INX: c->x++; nz(c, c->x); break;
    case OP_INY: c->y++; nz(c, c->y); break;
    case OP_DEX: c->x--; nz(c, c->x); break;
    case OP_DEY: c->y--; nz(c, c->y); break;
    case OP_ASL: if (kind) wr(c, ea, asl(c, m)); else c->a = asl(c, c->a); break;
    case OP_LSR: if (kind) wr(c, ea, lsr(c, m)); else c->a = lsr(c, c->a); break;
    case OP_ROL: if (kind) wr(c, ea, rol(c, m)); else c->a = rol(c, c->a); break;
    case OP_ROR: if (kind) wr(c, ea, ror(c, m)); else c->a = ror(c, c->a); break;
    case OP_INC: r = (uint8_t)(m + 1); nz(c, r); wr(c, ea, r); break;
    case OP_DEC: r = (uint8_t)(m - 1); nz(c, r); wr(c, ea, r); break;
    /* flags */
    case OP_CLC: c->p &= ~C; break;
    case OP_SEC: c->p |= C; break;
    case OP_CLI: c->p &= ~I; break;
    case OP_SEI: c->p |= I; break;
    case OP_CLV: c->p &= ~V; break;
    case OP_CLD: c->p &= ~D; break;
    case OP_SED: c->p |= D; break;
    case OP_NOP: break;
    /* the undocumented ones: two documented operations at once */
    case OP_SLO: r = asl(c, m); wr(c, ea, r); c->a |= r; nz(c, c->a); break;
    case OP_RLA: r = rol(c, m); wr(c, ea, r); c->a &= r; nz(c, c->a); break;
    case OP_SRE: r = lsr(c, m); wr(c, ea, r); c->a ^= r; nz(c, c->a); break;
    case OP_RRA: r = ror(c, m); wr(c, ea, r); adc(c, r); break;
    case OP_DCP: r = (uint8_t)(m - 1); wr(c, ea, r); cmp(c, c->a, r); break;
    case OP_ISC: r = (uint8_t)(m + 1); wr(c, ea, r); sbc(c, r); break;
    case OP_ANC: c->a &= m; nz(c, c->a); setc(c, c->a & 0x80); break;
    case OP_ALR: c->a &= m; c->a = lsr(c, c->a); break;
    case OP_ARR: arr(c, m); break;
    case OP_SBX: r = c->a & c->x; setc(c, r >= m); c->x = (uint8_t)(r - m); nz(c, c->x); break;
    case OP_LAS: c->a = c->x = c->s = m & c->s; nz(c, c->a); break;
    /* the unstable ones: the constant is the chip's (m65.h) */
    case OP_ANE: c->a = (c->a | c->ane_const) & c->x & m; nz(c, c->a); break;
    case OP_LXA: c->a = c->x = (c->a | c->lxa_const) & m; nz(c, c->a); break;
    /* stores of a register ANDed with the address's high byte plus
     * one. If the index carried into the high byte, that byte of the
     * address is the stored value instead. */
    case OP_SHA: case OP_SHX: case OP_SHY: case OP_TAS: {
        uint8_t reg = op == OP_SHX ? c->x : op == OP_SHY ? c->y : (uint8_t)(c->a & c->x);
        uint8_t basehi = (uint8_t)(hi1 - 1);
        int carried = (uint8_t)(ea >> 8) != basehi;
        uint8_t v = (uint8_t)(reg & hi1);
        rd(c, (uint16_t)((basehi << 8) | (ea & 0xff)));
        if (op == OP_TAS) c->s = c->a & c->x;
        if (carried) ea = (uint16_t)((v << 8) | (ea & 0xff));
        wr(c, ea, v);
        break;
    }
    default: break;
    }
}
