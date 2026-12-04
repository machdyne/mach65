/*
 * mach65 -- the 2600 model's TIA against the worked examples of the
 * fact sheets (A26-FACTS tia.md), driven directly: a write "on cycle k"
 * of a line lands before colour clock 3k (tia.md 1, 4), and a line's
 * pixel x is colour clock 68 + x.
 *
 *   a26_facts        prints each example and FAILED where the model differs
 *
 * Where the sheets say the model they describe differs from a console
 * (a player reset on cycle 23), the sheet's measured value is not
 * asked for; such cases are listed in docs/a2600.md.
 *
 * Sources: A26-FACTS tia.md sections 4, 8 to 18 (each case names its
 * section).
 */
#include <stdio.h>
#include <string.h>
#include "../model/a2600.h"

static a26_tia_t t;
static uint16_t line[228];
static int bad, cases;

static void clk(void) { int hc = t.hc; a26_tia_clock(&t); line[hc] = t.out; }
/* run until the next clock to be made is hc */
static void to(int hc) { do clk(); while (t.hc != hc); }
static void wr_at(int k, int reg, uint8_t v) { to((3 * k) % 228); a26_tia_write(&t, reg, v); }
static void finish_line(void) { to(0); }
static void fresh(void)
{
    a26_tia_init(&t);
    a26_tia_write(&t, 0x09, 0x00); a26_tia_write(&t, 0x06, 0x44); a26_tia_write(&t, 0x07, 0x88);
    a26_tia_write(&t, 0x08, 0xc8);
    finish_line();
}
static int first_lit(uint16_t col)
{
    for (int x = 0; x < 160; x++) if (line[68 + x] == col) return x;
    return -1;
}
static void lits(uint16_t col, char *s, size_t n)
{
    int x = 0; s[0] = 0;
    while (x < 160) {
        if (line[68 + x] != col) { x++; continue; }
        int a = x; while (x < 160 && line[68 + x] == col) x++;
        size_t l = strlen(s);
        snprintf(s + l, n - l, "%s%d-%d", l ? " " : "", a, x - 1);
    }
}
static void check_int(const char *what, int got, int want)
{
    cases++;
    if (got != want) { bad++; printf("FAILED %s: %d, not %d\n", what, got, want); }
}
static void check_str(const char *what, const char *got, const char *want)
{
    cases++;
    if (strcmp(got, want)) { bad++; printf("FAILED %s: \"%s\", not \"%s\"\n", what, got, want); }
}

/* 9: where an object lands, from a reset on cycle k; the player's main copy shows from the next line */
static void landing(void)
{
    static const struct { int k, p, m; } tab[] = {
        { 10, 3, 2 }, { 22, 3, 2 }, { 24, 9, 8 }, { 34, 39, 38 }, { 55, 102, 101 }, { 69, 144, 143 },
        { 23, 6, 5 },       /* the console: player 7 (tia.md 9, open item 7); the sheet's model gives 6 */
    };
    for (unsigned i = 0; i < sizeof tab / sizeof tab[0]; i++) {
        char what[80];
        fresh();
        a26_tia_write(&t, 0x1b, 0x80);          /* GRP0: one pixel */
        wr_at(tab[i].k, 0x10, 0);               /* RESP0 */
        finish_line(); finish_line();
        int p = first_lit(0x44);
        a26_tia_write(&t, 0x1b, 0x00);
        a26_tia_write(&t, 0x1d, 0x02);          /* ENAM0 */
        wr_at(tab[i].k, 0x12, 0);               /* RESM0 */
        finish_line(); finish_line();
        int m = first_lit(0x44);
        snprintf(what, sizeof what, "9: player 0 reset on cycle %d", tab[i].k); check_int(what, p, tab[i].p);
        snprintf(what, sizeof what, "9: missile 0 reset on cycle %d", tab[i].k); check_int(what, m, tab[i].m);
    }
    /* a reset on cycle 75 lands past the line's end: 162 and 161 wrap to 2 and 1 */
    fresh();
    a26_tia_write(&t, 0x1d, 0x02);
    wr_at(75, 0x12, 0);
    finish_line(); finish_line();
    check_int("9: missile 0 reset on cycle 75", first_lit(0x44), 1);
    /* 12: the ball draws on the strobe line itself; a missile only from the next */
    fresh();
    a26_tia_write(&t, 0x0a, 0x20); a26_tia_write(&t, 0x1f, 0x02);
    wr_at(55, 0x14, 0);
    finish_line();
    char s[200]; for (int x = 0; x < 50; x++) line[68 + x] = 0;   /* (where the ball was before) */
    lits(0xc8, s, sizeof s);
    check_str("12: RESBL on cycle 55, width 4, the strobe line", s, "101-104");
}

/* 10: NUSIZ, from a reset in the blank (base copy at 3) */
static void nusiz(void)
{
    static const char *want[8] = { "3-10", "3-10 19-26", "3-10 35-42", "3-10 19-26 35-42",
                                   "3-10 67-74", "4-19", "3-10 35-42 67-74", "4-35" };
    for (int v = 0; v < 8; v++) {
        char what[60], s[200];
        fresh();
        a26_tia_write(&t, 0x04, v); a26_tia_write(&t, 0x1b, 0xff);
        wr_at(10, 0x10, 0);
        finish_line(); finish_line();
        lits(0x44, s, sizeof s);
        snprintf(what, sizeof what, "10: NUSIZ0 %%%d%d%d", (v >> 2) & 1, (v >> 1) & 1, v & 1);
        check_str(what, s, want[v]);
    }
    /* 11: missile widths and copies, the missile at 17 */
    static const struct { uint8_t nz; const char *w; } mt[] = {
        { 0x30, "17-24" }, { 0x33, "17-24 33-40 49-56" }, { 0x35, "17-24" }, { 0x37, "17-24" } };
    for (unsigned i = 0; i < 4; i++) {
        char what[60], s[200];
        fresh();
        a26_tia_write(&t, 0x04, mt[i].nz); a26_tia_write(&t, 0x1d, 2);
        /* a missile lands at W + 4 - 68: W = 81 is cycle 27 */
        wr_at(27, 0x12, 0);
        finish_line(); finish_line();
        lits(0x44, s, sizeof s);
        snprintf(what, sizeof what, "11: missile 0, NUSIZ0 $%02X", mt[i].nz);
        check_str(what, s, mt[i].w);
    }
}

/* 16: the movement table (Mott 1998 and the suite), a missile at 100 */
static void hmove_table(void)
{
    static const struct { int k; int d[4]; } tab[] = {
        { 3, { 0, -7, 8, 1 } }, { 4, { 0, -6, 8, 1 } }, { 5, { 0, -5, 8, 1 } }, { 10, { 0, -2, 8, 1 } },
        { 12, { 0, 0, 8, 1 } }, { 14, { 1, 1, 8, 1 } }, { 16, { 3, 3, 8, 3 } }, { 18, { 4, 4, 8, 4 } },
        { 20, { 6, 6, 8, 6 } }, { 21, { 0, 0, 0, 0 } }, { 40, { 0, 0, 0, 0 } }, { 54, { 0, 0, 0, 0 } },
        { 55, { 0, -1, 0, 0 } }, { 60, { 0, -5, 0, 0 } }, { 64, { -1, -8, 0, 0 } }, { 65, { -2, -9, 0, -1 } },
        { 70, { -5, -12, 0, -4 } }, { 73, { -8, -15, 0, -7 } }, { 74, { -8, -15, 0, -7 } },
        { 75, { 0, -7, 8, 1 } }, { 76, { 0, -7, 8, 1 } },
    };
    static const uint8_t val[4] = { 0x00, 0x70, 0x80, 0xf0 };
    for (unsigned i = 0; i < sizeof tab / sizeof tab[0]; i++)
        for (int v = 0; v < 4; v++) {
            char what[60];
            fresh();
            a26_tia_write(&t, 0x1d, 2);
            wr_at(56, 0x12, 0);     /* W 168: x 104 */
            finish_line(); finish_line();
            int x0 = first_lit(0x44);
            a26_tia_write(&t, 0x22, val[v]);
            wr_at(tab[i].k, 0x2a, 0);
            finish_line(); finish_line(); finish_line();
            int x1 = first_lit(0x44);
            snprintf(what, sizeof what, "16: HMOVE on cycle %d, HMM0 $%02X", tab[i].k, val[v]);
            check_int(what, x1 - x0, tab[i].d[v]);
        }
}

/* 8: the playfield */
static void playfield(void)
{
    char s[300];
    fresh();
    a26_tia_write(&t, 0x0d, 0x50); a26_tia_write(&t, 0x0e, 0xc3); a26_tia_write(&t, 0x0f, 0xa5);
    finish_line(); finish_line();
    lits(0xc8, s, sizeof s);
    check_str("8: PF $50 $C3 $A5", s, "0-3 8-11 16-23 40-51 56-59 68-71 76-83 88-91 96-103 120-131 136-139 148-151 156-159");
    fresh();
    a26_tia_write(&t, 0x0d, 0xf0); a26_tia_write(&t, 0x0a, 1);
    finish_line(); finish_line();
    lits(0xc8, s, sizeof s);
    check_str("8: PF0 $F0, reflected", s, "0-15 144-159");
    /* PF2 $FF on cycle 45, $00 on 48 */
    fresh(); finish_line();
    wr_at(45, 0x0f, 0xff); wr_at(48, 0x0f, 0x00);
    finish_line();
    lits(0xc8, s, sizeof s);
    check_str("8: PF2 $FF on cycle 45, $00 on 48", s, "72-79");
    /* PF1 $00 -> $FF on cycle 29: cells at 16 to 23 keep $00 */
    fresh(); finish_line();
    wr_at(29, 0x0e, 0xff);
    finish_line();
    lits(0xc8, s, sizeof s);
    check_str("8: PF1 $FF on cycle 29", s, "24-47 96-127");
}

/* 4: when writes show */
static void midline(void)
{
    char s[200];
    fresh(); finish_line();
    a26_tia_write(&t, 0x09, 0x0e);
    wr_at(53, 0x09, 0x44); wr_at(56, 0x09, 0x0e);
    finish_line();
    lits(0x44, s, sizeof s);
    check_str("4: COLUBK on cycles 53 and 56", s, "91-99");
    /* VBLANK on cycle 45: pixel 67 shows, 68 is blanked; off on cycle 48 */
    fresh();
    a26_tia_write(&t, 0x0d, 0xf0); a26_tia_write(&t, 0x0e, 0xff); a26_tia_write(&t, 0x0f, 0xff);
    finish_line();
    wr_at(45, 0x01, 0x02); wr_at(48, 0x01, 0x00);
    finish_line();
    int x = 0; while (x < 160 && line[68 + x] != 0x100) x++;
    int y = x; while (y < 160 && line[68 + y] == 0x100) y++;
    check_int("4: VBLANK on cycle 45, the first blanked pixel", x, 68);
    check_int("4: VBLANK off on cycle 48, the first shown again", y, 77);
    /* GRP0 = 0 on cycle 41: a quad player from 28 shows 28 to 55 */
    fresh();
    a26_tia_write(&t, 0x04, 7); a26_tia_write(&t, 0x1b, 0xff);
    wr_at(30, 0x10, 0);       /* W 90 -> 1x at 27, quad at 28 */
    finish_line();
    finish_line();
    wr_at(41, 0x1b, 0x00);
    finish_line();
    lits(0x44, s, sizeof s);
    check_str("4: GRP0 = 0 on cycle 41, quad player from 28", s, "28-55");
}

/* 11: RESMP: the missile right of its player by 4, 6 or 10 */
static void resmp(void)
{
    static const struct { uint8_t nz; int off; } tab[] = { { 0, 4 }, { 5, 6 }, { 7, 10 } };
    for (int i = 0; i < 3; i++) {
        char what[60];
        fresh();
        a26_tia_write(&t, 0x04, tab[i].nz); a26_tia_write(&t, 0x1b, 0xff);
        wr_at(35, 0x10, 0);
        finish_line(); finish_line();
        int p = first_lit(0x44);
        a26_tia_write(&t, 0x1d, 2);
        a26_tia_write(&t, 0x28, 2);
        finish_line(); finish_line();
        a26_tia_write(&t, 0x28, 0); a26_tia_write(&t, 0x1b, 0);
        finish_line(); finish_line();
        int m = first_lit(0x44);
        snprintf(what, sizeof what, "11: RESMP0, NUSIZ0 %d", tab[i].nz);
        check_int(what, m - p, tab[i].off);
    }
}

/* 17: a write to HMM0 during the pulses jams the latch: 17 pixels left a line */
static void jam(void)
{
    fresh();
    a26_tia_write(&t, 0x1d, 2);
    wr_at(55, 0x12, 0);              /* x 101 */
    finish_line(); finish_line();
    a26_tia_write(&t, 0x22, 0x70);
    wr_at(3, 0x2a, 0);
    wr_at(24, 0x22, 0x60);
    finish_line();
    /* each line 17 left; a 1-pixel dot in front of the merged steps of the drawn line: over four lines
       one is widened to 2 pixels and one is missing (17) */
    int x[8], w[8], miss = 0, wide = 0;
    for (int i = 0; i < 8; i++) {
        finish_line(); x[i] = first_lit(0x44);
        w[i] = 0; if (x[i] >= 0) while (x[i] + w[i] < 160 && line[68 + x[i] + w[i]] == 0x44) w[i]++;
        if (i >= 4) { miss += (x[i] < 0); wide += (w[i] == 2); }
    }
    int a0 = -1, a4 = -1;
    for (int i = 0; i < 4 && a0 < 0; i++) if (w[i] == 1 && w[i + 4] == 1) { a0 = x[i]; a4 = x[i + 4]; }
    check_int("17: HMM0 $60 on cycle 24: four lines' drift", (a0 - a4 + 320) % 160, 68);
    check_int("17: ... lines in four with the dot missing", miss, 1);
    check_int("17: ... lines in four with the dot widened", wide, 1);
    /* $60 on cycle 23: 14 pulses, then still */
    fresh();
    a26_tia_write(&t, 0x1d, 2);
    wr_at(55, 0x12, 0);
    finish_line(); finish_line();
    a26_tia_write(&t, 0x22, 0x70);
    wr_at(3, 0x2a, 0);
    wr_at(23, 0x22, 0x60);
    finish_line(); finish_line();
    int a = first_lit(0x44);
    finish_line();
    check_int("17: HMM0 $60 on cycle 23", a, 95);
    check_int("17: ... and still", first_lit(0x44), 95);
}

/* 18.5: each AUDC's first 64 output bits from all nine bits 1, AUDF 0 */
static void sound(void)
{
    static const char *want[16] = {
        "1111111111111111111111111111111111111111111111111111111111111111",
        "1110001001101011110001001101011110001001101011110001001101011110",
        "1111111111111111111111111111111111111111111111100000000000000000",
        "1110000001100111100000111001111110000001000111001111100011111110",
        "1110101010101010101010101010101010101010101010101010101010101010",
        "1110101010101010101010101010101010101010101010101010101010101010",
        "1111111111111111111111111111111111111111111111100000000000000000",
        "1110111101101001100000111001000101011110110100110000011100100010",
        "1111111100000111101111100010111001100100000100101001110110100011",
        "1111111100011011101010000100101100111110001101110101000010010110",
        "1111111111111111111111111111111111111111111111111111111111111111",
        "1111111111111111111111111111111111111111111111111111111111111111",
        "1110001110001110001110001110001110001110001110001110001110001110",
        "1110001110001110001110001110001110001110001110001110001110001110",
        "1111111111111111111111111111111111111111111111100000000000000000",
        "1110000001111000000000111111000001111110000111110000000000111110",
    };
    for (int c = 0; c < 16; c++) {
        char got[65], what[40];
        fresh();
        a26_tia_write(&t, 0x15, c); a26_tia_write(&t, 0x17, 0);
        int n = 0;
        while (n < 64) {
            int hc = t.hc;
            uint16_t before = t.aud[0].bits;
            clk();
            if (hc == 36 || hc == 148) got[n++] = '0' + ((t.aud[0].bits >> 8) & 1);
            (void)before;
        }
        got[64] = 0;
        snprintf(what, sizeof what, "18.5: AUDC $%X", c);
        check_str(what, got, want[c]);
    }
    /* 18.6: counter at 20, AUDF written as 5: the pulse on the 18th step */
    fresh();
    a26_tia_write(&t, 0x15, 4); a26_tia_write(&t, 0x17, 31);
    int steps = 0;
    while (t.aud[0].cnt != 20) { int hc = t.hc; clk(); if (hc == 36 || hc == 148) steps++; }
    a26_tia_write(&t, 0x17, 5);
    uint16_t b0 = t.aud[0].bits;
    steps = 0;
    for (;;) { int hc = t.hc; clk(); if (hc == 36 || hc == 148) { steps++; if (t.aud[0].bits != b0) break; } }
    check_int("18.6: counter 20, AUDF 5: the step of the pulse", steps, 18);
}

/* 14: all pairs: P0, M0 and BL on the left, P1 and M1 on the right, no playfield */
static void collisions(void)
{
    fresh();
    a26_tia_write(&t, 0x1b, 0xff); a26_tia_write(&t, 0x1c, 0xff);
    a26_tia_write(&t, 0x1d, 2); a26_tia_write(&t, 0x1e, 2); a26_tia_write(&t, 0x1f, 2);
    a26_tia_write(&t, 0x04, 0x30); a26_tia_write(&t, 0x05, 0x30); a26_tia_write(&t, 0x0a, 0x30);  /* missiles and ball 8 wide */
    wr_at(40, 0x10, 0);                     /* P0 57 to 64 */
    finish_line();
    wr_at(40, 0x12, 0);                     /* M0 56 to 63 */
    finish_line();
    wr_at(40, 0x14, 0);                     /* BL 56 to 63 */
    finish_line();
    wr_at(60, 0x11, 0);                     /* P1 117 to 124 */
    finish_line();
    wr_at(60, 0x13, 0);                     /* M1 116 to 123 */
    finish_line(); finish_line();
    a26_tia_write(&t, 0x2c, 0);
    finish_line();
    char s[100] = "";
    for (int r = 0; r < 8; r++) { uint8_t v = a26_tia_read(&t, r, 0); snprintf(s + strlen(s), sizeof s - strlen(s), "%02X ", v); }
    /* CXM0P: M0-P0 (D6). CXM1P: M1-P1 (D6). CXP0FB: P0-BL (D6). CXM0FB: M0-BL. */
    check_str("14: the latches", s, "40 40 40 00 40 00 00 00 ");
}

int main(void)
{
    landing(); nusiz(); hmove_table(); playfield(); midline(); resmp(); jam(); sound(); collisions();
    printf("a26_facts: %d cases, %d differ%s\n", cases, bad, bad ? "" : "; passed");
    return bad != 0;
}
