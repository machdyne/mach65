/*
 * mach65 -- the SPC700 model (spc700.h).
 *
 * Each instruction is written out as its bus cycles, in order: RD
 * (a read), WR (a write), IO (an internal cycle). Where a cycle reads
 * a byte only to throw it away (the byte after a one-byte opcode, the
 * read before a store), it is still a read: on the SNES a read of the
 * timers' counters clears them.
 *
 * Addressing, as the processor has it: the direct page is 0000h-00FFh,
 * or 0100h-01FFh with P set, and d+X, d+Y and the second byte of a
 * word in it wrap within the page; !a+X and !a+Y wrap at 64 KB. The
 * stack is in page 1. m.b is a 13-bit address and a bit number.
 *
 * Sources: as spc700.h.
 */
#include "spc700.h"

static uint8_t bus_rd(spc700_t *c, unsigned a) { c->cycles++; return c->rd(c->ctx, (uint16_t)a); }
static void bus_wr(spc700_t *c, unsigned a, unsigned v) { c->cycles++; c->wr(c->ctx, (uint16_t)a, (uint8_t)v); }
static void bus_io(spc700_t *c) { c->cycles++; c->io(c->ctx); }
#define RD(a)    bus_rd(c, (a))
#define WR(a, v) bus_wr(c, (a), (v))
#define IO()     bus_io(c)
#define FETCH()  RD(c->pc++)

static uint16_t dp(spc700_t *c, uint8_t o) { return (uint16_t)(((c->psw & SPC_P) ? 0x100 : 0) | o); }
static void nz(spc700_t *c, uint8_t v) { c->psw = (c->psw & ~(SPC_N | SPC_Z)) | (v & 0x80) | (v ? 0 : SPC_Z); }
static void nz16(spc700_t *c, uint16_t v) { c->psw = (c->psw & ~(SPC_N | SPC_Z)) | ((v >> 8) & 0x80) | (v ? 0 : SPC_Z); }
static void flag(spc700_t *c, uint8_t f, int on) { if (on) c->psw |= f; else c->psw &= ~f; }
static void push(spc700_t *c, uint8_t v) { WR(0x100 | c->sp, v); c->sp--; }
static uint8_t pop(spc700_t *c) { c->sp++; return RD(0x100 | c->sp); }

static uint8_t adc(spc700_t *c, uint8_t a, uint8_t b)
{
    int r = a + b + (c->psw & SPC_C);
    flag(c, SPC_H, ((a & 15) + (b & 15) + (c->psw & SPC_C)) > 15);
    flag(c, SPC_V, (~(a ^ b) & (a ^ r) & 0x80) != 0);
    flag(c, SPC_C, r > 255);
    nz(c, (uint8_t)r);
    return (uint8_t)r;
}
static uint8_t sbc(spc700_t *c, uint8_t a, uint8_t b) { return adc(c, a, (uint8_t)~b); }
static void cmp(spc700_t *c, uint8_t a, uint8_t b)
{
    int r = a - b;
    flag(c, SPC_C, r >= 0);
    nz(c, (uint8_t)r);
}
/* the eight operations of the arithmetic rows: OR AND EOR CMP ADC SBC */
static uint8_t alu(spc700_t *c, int op, uint8_t a, uint8_t b)
{
    switch (op) {
    case 0: a |= b; nz(c, a); return a;
    case 1: a &= b; nz(c, a); return a;
    case 2: a ^= b; nz(c, a); return a;
    case 3: cmp(c, a, b); return a;
    case 4: return adc(c, a, b);
    default: return sbc(c, a, b);
    }
}
/* shifts and steps: ASL ROL LSR ROR DEC INC */
static uint8_t rmw(spc700_t *c, int op, uint8_t v)
{
    int cin = c->psw & SPC_C;
    switch (op) {
    case 0: flag(c, SPC_C, v & 0x80); v = (uint8_t)(v << 1); break;
    case 1: flag(c, SPC_C, v & 0x80); v = (uint8_t)((v << 1) | cin); break;
    case 2: flag(c, SPC_C, v & 1); v = v >> 1; break;
    case 3: flag(c, SPC_C, v & 1); v = (uint8_t)((v >> 1) | (cin << 7)); break;
    case 4: v--; break;
    default: v++; break;
    }
    nz(c, v);
    return v;
}
static void branch(spc700_t *c, int take)
{
    int8_t r = (int8_t)FETCH();
    if (take) { IO(); IO(); c->pc = (uint16_t)(c->pc + r); }
}

void spc700_reset(spc700_t *c)
{
    c->a = c->x = c->y = 0;
    c->sp = 0xef;
    c->psw = 0;
    c->stopped = 0;
    c->pc = (uint16_t)(RD(0xfffe) | (RD(0xffff) << 8));
}

int spc700_step(spc700_t *c)
{
    uint64_t c0 = c->cycles;
    uint8_t op, b, v, lo, hi;
    uint16_t a, w;
    int k;
    if (c->stopped) { RD(c->pc); IO(); return (int)(c->cycles - c0); }
    op = FETCH();
    int row = op >> 4, col = op & 15;
    int ar = row >> 1;          /* the arithmetic rows: 0 OR, 1 AND, 2 EOR, 3 CMP, 4 ADC, 5 SBC */
    switch (col) {
    case 0:
        if (row & 1) {          /* branches on a flag */
            static const uint8_t f[8] = { SPC_N, SPC_N, SPC_V, SPC_V, SPC_C, SPC_C, SPC_Z, SPC_Z };
            int fl = f[row >> 1], set = (row >> 1) & 1;
            /* BPL BMI BVC BVS BCC BCS BNE BEQ */
            int on = (c->psw & fl) != 0;
            set = (row == 0x3 || row == 0x7 || row == 0xb || row == 0xf);
            branch(c, on == set);
        } else {
            RD(c->pc);
            switch (row) {
            case 0x0: break;                                        /* NOP */
            case 0x2: c->psw &= ~SPC_P; break;                      /* CLRP */
            case 0x4: c->psw |= SPC_P; break;                       /* SETP */
            case 0x6: c->psw &= ~SPC_C; break;                      /* CLRC */
            case 0x8: c->psw |= SPC_C; break;                       /* SETC */
            case 0xa: IO(); c->psw |= SPC_I; break;                 /* EI */
            case 0xc: IO(); c->psw &= ~SPC_I; break;                /* DI */
            case 0xe: c->psw &= ~(SPC_V | SPC_H); break;            /* CLRV */
            }
        }
        break;
    case 1:                     /* TCALL n */
        RD(c->pc); IO();
        push(c, c->pc >> 8); push(c, c->pc & 0xff); IO();
        a = (uint16_t)(0xffde - 2 * row);
        lo = RD(a); hi = RD(a + 1);
        c->pc = (uint16_t)(lo | hi << 8);
        break;
    case 2:                     /* SET1 d.b, CLR1 d.b */
        b = FETCH(); a = dp(c, b);
        v = RD(a);
        if (row & 1) v &= (uint8_t)~(1 << (row >> 1)); else v |= (uint8_t)(1 << (row >> 1));
        WR(a, v);
        break;
    case 3:                     /* BBS d.b,r / BBC d.b,r */
        b = FETCH(); v = RD(dp(c, b)); IO();
        branch(c, ((v >> (row >> 1)) & 1) == !(row & 1));
        break;
    case 4: case 5: case 6: case 7: {
        /* the arithmetic rows' A,mem forms, and MOV A,mem / MOV mem,A */
        int store = (row == 0xc || row == 0xd);
        switch (col * 2 + (row & 1)) {
        case 8:  a = dp(c, FETCH()); break;                                      /* d */
        case 9:  b = FETCH(); IO(); a = dp(c, (uint8_t)(b + c->x)); break;       /* d+X */
        case 10: lo = FETCH(); hi = FETCH(); a = (uint16_t)(lo | hi << 8); break; /* !a */
        case 11: lo = FETCH(); hi = FETCH(); IO(); a = (uint16_t)((lo | hi << 8) + c->x); break;
        case 12: RD(c->pc); a = dp(c, c->x); break;                              /* (X) */
        case 13: lo = FETCH(); hi = FETCH(); IO(); a = (uint16_t)((lo | hi << 8) + c->y); break;
        case 14: b = FETCH(); IO(); lo = RD(dp(c, (uint8_t)(b + c->x))); hi = RD(dp(c, (uint8_t)(b + c->x + 1)));
                 a = (uint16_t)(lo | hi << 8); break;                            /* [d+X] */
        default:
            b = FETCH();
            if (store) { lo = RD(dp(c, b)); hi = RD(dp(c, (uint8_t)(b + 1))); IO(); }
            else { IO(); lo = RD(dp(c, b)); hi = RD(dp(c, (uint8_t)(b + 1))); }
            a = (uint16_t)((lo | hi << 8) + c->y); break;                        /* [d]+Y */
        }
        if (store) { RD(a); WR(a, c->a); }
        else if (row == 0xe || row == 0xf) { c->a = RD(a); nz(c, c->a); }
        else c->a = alu(c, ar, c->a, RD(a));
        break; }
    case 8:
        if (row < 0xc) {
            if (!(row & 1)) c->a = alu(c, ar, c->a, FETCH());                    /* op A,#i */
            else {                                                               /* op d,#i */
                v = FETCH(); a = dp(c, FETCH());
                b = RD(a);
                b = alu(c, ar, b, v);
                if (ar == 3) IO(); else WR(a, b);
            }
        } else switch (row) {
        case 0xc: cmp(c, c->x, FETCH()); break;                                  /* CMP X,#i */
        case 0xd: a = dp(c, FETCH()); RD(a); WR(a, c->x); break;                 /* MOV d,X */
        case 0xe: c->a = FETCH(); nz(c, c->a); break;                            /* MOV A,#i */
        default: c->x = RD(dp(c, FETCH())); nz(c, c->x); break;                  /* MOV X,d */
        }
        break;
    case 9:
        if (row < 0xc) {
            uint16_t s, d;
            if (!(row & 1)) {       /* op dd,ds */
                s = dp(c, FETCH()); v = RD(s); d = dp(c, FETCH());
            } else {                /* op (X),(Y) */
                RD(c->pc); v = RD(dp(c, c->y)); d = dp(c, c->x);
            }
            b = RD(d);
            b = alu(c, ar, b, v);
            if (ar == 3) IO(); else WR(d, b);
        } else switch (row) {
        case 0xc: lo = FETCH(); hi = FETCH(); a = (uint16_t)(lo | hi << 8); RD(a); WR(a, c->x); break;  /* MOV !a,X */
        case 0xd: b = FETCH(); IO(); a = dp(c, (uint8_t)(b + c->y)); RD(a); WR(a, c->x); break;          /* MOV d+Y,X */
        case 0xe: lo = FETCH(); hi = FETCH(); c->x = RD(lo | hi << 8); nz(c, c->x); break;              /* MOV X,!a */
        default: b = FETCH(); IO(); c->x = RD(dp(c, (uint8_t)(b + c->y))); nz(c, c->x); break;          /* MOV X,d+Y */
        }
        break;
    case 0xa:
        if (row == 0xf) {           /* MOV dd,ds */
            v = RD(dp(c, FETCH())); a = dp(c, FETCH()); WR(a, v);
        } else if (!(row & 1)) {    /* the one-bit operations */
            lo = FETCH(); hi = FETCH(); w = (uint16_t)(lo | hi << 8);
            a = w & 0x1fff; k = w >> 13;
            v = RD(a);
            int bit = (v >> k) & 1, cf = c->psw & SPC_C;
            switch (row) {
            case 0x0: IO(); flag(c, SPC_C, cf | bit); break;        /* OR1 C,m.b */
            case 0x2: IO(); flag(c, SPC_C, cf | !bit); break;       /* OR1 C,/m.b */
            case 0x4: flag(c, SPC_C, cf & bit); break;              /* AND1 */
            case 0x6: flag(c, SPC_C, cf & !bit); break;             /* AND1 C,/m.b */
            case 0x8: IO(); flag(c, SPC_C, cf ^ bit); break;        /* EOR1 */
            case 0xa: flag(c, SPC_C, bit); break;                   /* MOV1 C,m.b */
            case 0xc: IO(); WR(a, (v & ~(1 << k)) | (cf << k)); break;  /* MOV1 m.b,C */
            default: WR(a, v ^ (1 << k)); break;                    /* NOT1 m.b */
            }
        } else {                    /* the word operations */
            b = FETCH();
            switch (row) {
            case 0x1: case 0x3:     /* DECW, INCW: the low byte written before the high one is read */
                lo = RD(dp(c, b));
                WR(dp(c, b), row == 1 ? lo - 1 : lo + 1);
                hi = RD(dp(c, (uint8_t)(b + 1)));
                w = (uint16_t)((lo | hi << 8) + (row == 1 ? -1 : 1));
                WR(dp(c, (uint8_t)(b + 1)), w >> 8);
                nz16(c, w);
                break;
            case 0x5: {             /* CMPW YA,d */
                lo = RD(dp(c, b)); hi = RD(dp(c, (uint8_t)(b + 1)));
                int ya = c->y << 8 | c->a, m = lo | hi << 8, r = ya - m;
                flag(c, SPC_C, r >= 0); nz16(c, (uint16_t)r);
                break; }
            case 0x7: case 0x9: {   /* ADDW, SUBW */
                lo = RD(dp(c, b)); IO(); hi = RD(dp(c, (uint8_t)(b + 1)));
                int ya = c->y << 8 | c->a, m = lo | hi << 8, r;
                if (row == 9) m = (~m) & 0xffff;
                int cin = row == 9 ? 1 : 0;
                r = ya + m + cin;
                flag(c, SPC_H, ((ya & 0xfff) + (m & 0xfff) + cin) > 0xfff);
                flag(c, SPC_V, (~(ya ^ m) & (ya ^ r) & 0x8000) != 0);
                flag(c, SPC_C, r > 0xffff);
                c->a = (uint8_t)r; c->y = (uint8_t)(r >> 8);
                nz16(c, (uint16_t)r);
                break; }
            case 0xb:               /* MOVW YA,d */
                lo = RD(dp(c, b)); IO(); hi = RD(dp(c, (uint8_t)(b + 1)));
                c->a = lo; c->y = hi; nz16(c, (uint16_t)(lo | hi << 8));
                break;
            default:                /* MOVW d,YA */
                RD(dp(c, b)); WR(dp(c, b), c->a); WR(dp(c, (uint8_t)(b + 1)), c->y);
                break;
            }
        }
        break;
    case 0xb: case 0xc:
        if (row < 0xc) {
            int o = ar;             /* ASL ROL LSR ROR DEC INC */
            if (col == 0xc && (row & 1)) { RD(c->pc); c->a = rmw(c, o, c->a); break; }   /* op A */
            if (col == 0xb && !(row & 1)) a = dp(c, FETCH());
            else if (col == 0xb) { b = FETCH(); IO(); a = dp(c, (uint8_t)(b + c->x)); }
            else { lo = FETCH(); hi = FETCH(); a = (uint16_t)(lo | hi << 8); }
            v = RD(a); WR(a, rmw(c, o, v));
        } else if (col == 0xb) switch (row) {
        case 0xc: a = dp(c, FETCH()); RD(a); WR(a, c->y); break;                                 /* MOV d,Y */
        case 0xd: b = FETCH(); IO(); a = dp(c, (uint8_t)(b + c->x)); RD(a); WR(a, c->y); break;  /* MOV d+X,Y */
        case 0xe: c->y = RD(dp(c, FETCH())); nz(c, c->y); break;                                 /* MOV Y,d */
        default: b = FETCH(); IO(); c->y = RD(dp(c, (uint8_t)(b + c->x))); nz(c, c->y); break;  /* MOV Y,d+X */
        } else switch (row) {
        case 0xc: lo = FETCH(); hi = FETCH(); a = (uint16_t)(lo | hi << 8); RD(a); WR(a, c->y); break;  /* MOV !a,Y */
        case 0xd: RD(c->pc); c->y--; nz(c, c->y); break;                                                 /* DEC Y */
        case 0xe: lo = FETCH(); hi = FETCH(); c->y = RD(lo | hi << 8); nz(c, c->y); break;              /* MOV Y,!a */
        default: RD(c->pc); c->y++; nz(c, c->y); break;                                                  /* INC Y */
        }
        break;
    case 0xd:
        if (row == 0x8 || row == 0xa || row == 0xc) {      /* MOV Y,#i  CMP Y,#i  MOV X,#i */
            v = FETCH();
            if (row == 0x8) { c->y = v; nz(c, v); }
            else if (row == 0xa) cmp(c, c->y, v);
            else { c->x = v; nz(c, v); }
            break;
        }
        RD(c->pc);
        switch (row) {
        case 0x0: push(c, c->psw); IO(); break;
        case 0x1: c->x--; nz(c, c->x); break;
        case 0x2: push(c, c->a); IO(); break;
        case 0x3: c->x++; nz(c, c->x); break;
        case 0x4: push(c, c->x); IO(); break;
        case 0x5: c->x = c->a; nz(c, c->x); break;
        case 0x6: push(c, c->y); IO(); break;
        case 0x7: c->a = c->x; nz(c, c->a); break;
        case 0x9: c->x = c->sp; nz(c, c->x); break;
        case 0xb: c->sp = c->x; break;
        case 0xd: c->a = c->y; nz(c, c->a); break;
        case 0xe: IO(); c->psw ^= SPC_C; break;                                  /* NOTC */
        default: c->y = c->a; nz(c, c->y); break;
        }
        break;
    case 0xe:
        switch (row) {
        case 0x0: case 0x4: {       /* TSET1 !a, TCLR1 !a */
            lo = FETCH(); hi = FETCH(); a = (uint16_t)(lo | hi << 8);
            v = RD(a); RD(a);
            nz(c, (uint8_t)(c->a - v));
            WR(a, row == 0 ? (v | c->a) : (v & ~c->a));
            break; }
        case 0x1: lo = FETCH(); hi = FETCH(); cmp(c, c->x, RD(lo | hi << 8)); break;   /* CMP X,!a */
        case 0x3: cmp(c, c->x, RD(dp(c, FETCH()))); break;                            /* CMP X,d */
        case 0x5: lo = FETCH(); hi = FETCH(); cmp(c, c->y, RD(lo | hi << 8)); break;   /* CMP Y,!a */
        case 0x7: cmp(c, c->y, RD(dp(c, FETCH()))); break;                            /* CMP Y,d */
        case 0x2: b = FETCH(); v = RD(dp(c, b)); IO(); branch(c, v != c->a); break;    /* CBNE d,r */
        case 0xd: b = FETCH(); IO(); v = RD(dp(c, (uint8_t)(b + c->x))); IO(); branch(c, v != c->a); break;  /* CBNE d+X,r */
        case 0x6: b = FETCH(); a = dp(c, b); v = (uint8_t)(RD(a) - 1); WR(a, v); branch(c, v != 0); break;   /* DBNZ d,r */
        case 0xf: RD(c->pc); IO(); c->y--; branch(c, c->y != 0); break;               /* DBNZ Y,r */
        case 0x8: RD(c->pc); IO(); c->psw = pop(c); break;                            /* POP PSW */
        case 0xa: RD(c->pc); IO(); c->a = pop(c); break;
        case 0xc: RD(c->pc); IO(); c->x = pop(c); break;
        case 0xe: RD(c->pc); IO(); c->y = pop(c); break;
        case 0x9: {                 /* DIV YA,X */
            RD(c->pc);
            for (k = 0; k < 10; k++) IO();
            unsigned ya = (unsigned)(c->y << 8 | c->a), x = c->x;
            flag(c, SPC_H, (c->y & 15) >= (x & 15));
            flag(c, SPC_V, c->y >= x);
            if (c->y < (x << 1)) {
                c->a = (uint8_t)(ya / x); c->y = (uint8_t)(ya % x);
            } else {
                c->a = (uint8_t)(255 - (ya - (x << 9)) / (256 - x));
                c->y = (uint8_t)(x + (ya - (x << 9)) % (256 - x));
            }
            nz(c, c->a);
            break; }
        default: {                  /* DAS */
            RD(c->pc); IO();
            if (!(c->psw & SPC_C) || c->a > 0x99) { c->a -= 0x60; c->psw &= ~SPC_C; }
            if (!(c->psw & SPC_H) || (c->a & 15) > 9) c->a -= 6;
            nz(c, c->a);
            break; }
        }
        break;
    default:                        /* column F */
        switch (row) {
        case 0x0:                   /* BRK */
            RD(c->pc);
            push(c, c->pc >> 8); push(c, c->pc & 0xff); push(c, c->psw); IO();
            lo = RD(0xffde); hi = RD(0xffdf);
            c->pc = (uint16_t)(lo | hi << 8);
            c->psw = (c->psw | SPC_B) & ~SPC_I;
            break;
        case 0x1:                   /* JMP [!a+X] */
            lo = FETCH(); hi = FETCH(); IO(); a = (uint16_t)((lo | hi << 8) + c->x);
            lo = RD(a); hi = RD(a + 1);
            c->pc = (uint16_t)(lo | hi << 8);
            break;
        case 0x2: branch(c, 1); break;                                            /* BRA */
        case 0x3:                   /* CALL !a */
            lo = FETCH(); hi = FETCH(); IO();
            push(c, c->pc >> 8); push(c, c->pc & 0xff); IO(); IO();
            c->pc = (uint16_t)(lo | hi << 8);
            break;
        case 0x4:                   /* PCALL u */
            lo = FETCH(); IO();
            push(c, c->pc >> 8); push(c, c->pc & 0xff); IO();
            c->pc = (uint16_t)(0xff00 | lo);
            break;
        case 0x5: lo = FETCH(); hi = FETCH(); c->pc = (uint16_t)(lo | hi << 8); break;   /* JMP !a */
        case 0x6:                   /* RET */
            RD(c->pc); IO(); lo = pop(c); hi = pop(c); c->pc = (uint16_t)(lo | hi << 8);
            break;
        case 0x7:                   /* RETI */
            RD(c->pc); IO(); c->psw = pop(c); lo = pop(c); hi = pop(c); c->pc = (uint16_t)(lo | hi << 8);
            break;
        case 0x8:                   /* MOV d,#i */
            v = FETCH(); a = dp(c, FETCH()); RD(a); WR(a, v);
            break;
        case 0x9:                   /* XCN A */
            RD(c->pc); IO(); IO(); IO();
            c->a = (uint8_t)(c->a << 4 | c->a >> 4); nz(c, c->a);
            break;
        case 0xa: RD(c->pc); IO(); WR(dp(c, c->x), c->a); c->x++; break;          /* MOV (X)+,A */
        case 0xb: RD(c->pc); c->a = RD(dp(c, c->x)); IO(); c->x++; nz(c, c->a); break;   /* MOV A,(X)+ */
        case 0xc: {                 /* MUL YA */
            RD(c->pc);
            for (k = 0; k < 7; k++) IO();
            unsigned r = (unsigned)c->y * c->a;
            c->a = (uint8_t)r; c->y = (uint8_t)(r >> 8); nz(c, c->y);
            break; }
        case 0xd:                   /* DAA */
            RD(c->pc); IO();
            if ((c->psw & SPC_C) || c->a > 0x99) { c->a += 0x60; c->psw |= SPC_C; }
            if ((c->psw & SPC_H) || (c->a & 15) > 9) c->a += 6;
            nz(c, c->a);
            break;
        default:                    /* SLEEP, STOP: wait from here on */
            RD(c->pc); IO();
            c->stopped = 1;
            break;
        }
        break;
    }
    return (int)(c->cycles - c0);
}
