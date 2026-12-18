/*
 * mach65 -- the 65816 single-step tests against the model.
 *
 *   vec816 [-v] file.bin ...
 *
 * Every test: registers and memory in, one instruction (MVN and MVP:
 * until the bus cycles of the test are used up), then the registers,
 * the memory and every bus cycle compared: its address, the value
 * read or written, read or write, and VDA, VPA, VPB and MLB. Cycles
 * after WAI or STP stop have no address, and only their count counts.
 * Sources: SST-816.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../model/m816.h"

#define MEMSZ (1 << 24)
static uint8_t *mem;
#define NB 8192   /* MVN and MVP of up to 1,000 bytes: 7,000 cycles */
static struct { uint32_t a; uint8_t v; uint16_t f; } bus[NB];
static int nbus;
static m816_t *cur;

static void rec(uint32_t a, uint8_t v, int kind, int w, int noval)
{
    if (nbus < NB) {
        bus[nbus].a = a; bus[nbus].v = v;
        bus[nbus].f = (kind & 3) | (kind & M816_VPB) | (w ? 0 : 8) | (kind & M816_MLB ? 128 : 0) | (noval ? 256 : 0);
    }
    nbus++;
}
static uint8_t brd(void *x, uint32_t a, int k) { (void)x; rec(a, mem[a], k, 0, 0); return mem[a]; }
static void bwr(void *x, uint32_t a, uint8_t v, int k) { (void)x; rec(a, v, k, 1, 0); mem[a] = v; }
static void bio(void *x, uint32_t a, int k) { (void)x; rec(a, 0, k, 0, 1); }

static unsigned u16(const uint8_t *p) { return p[0] | p[1] << 8; }
static unsigned u24(const uint8_t *p) { return p[0] | p[1] << 8 | p[2] << 16; }
static void setregs(m816_t *c, const uint8_t *r)
{
    c->pc = u16(r); c->s = u16(r + 2); c->p = r[4]; c->a = u16(r + 5); c->x = u16(r + 7); c->y = u16(r + 9);
    c->dbr = r[11]; c->d = u16(r + 12); c->pbr = r[14]; c->e = r[15];
    if (c->e) c->s = 0x100 | (c->s & 0xff);    /* the tests' initial S is not, the chip's always is */
}
static int sameregs(const m816_t *c, const uint8_t *r)
{
    return c->pc == u16(r) && c->s == u16(r + 2) && c->p == r[4] && c->a == u16(r + 5) && c->x == u16(r + 7) &&
           c->y == u16(r + 9) && c->dbr == r[11] && c->d == u16(r + 12) && c->pbr == r[14] && c->e == r[15];
}
static void showregs(const char *t, const uint8_t *r)
{
    printf("  %s pc %02x:%04x s %04x p %02x a %04x x %04x y %04x dbr %02x d %04x e %d\n", t,
           r[14], u16(r), u16(r + 2), r[4], u16(r + 5), u16(r + 7), u16(r + 9), r[11], u16(r + 12), r[15]);
}

int main(int argc, char **argv)
{
    long total = 0, bad = 0;
    int i, shown = 0, verbose = 0, maxshow = 3;
    mem = calloc(MEMSZ, 1);
    for (i = 1; i < argc; i++) {
        FILE *f;
        long sz, filebad = 0;
        uint8_t *buf, *p;
        uint32_t n, t;
        int fileshown = 0;
        if (!strcmp(argv[i], "-v")) { verbose = 1; maxshow = 1000000; continue; }
        f = fopen(argv[i], "rb");
        if (!f) { perror(argv[i]); return 2; }
        fseek(f, 0, SEEK_END); sz = ftell(f); fseek(f, 0, SEEK_SET);
        buf = malloc(sz);
        if (fread(buf, 1, sz, f) != (size_t)sz) return 2;
        fclose(f);
        p = buf; n = p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; p += 4;
        for (t = 0; t < n; t++) {
            m816_t c;
            const uint8_t *ini = p, *fin = p + 16, *q = p + 32, *iram, *fram, *cyc;
            int ni, nf, nc, j, ok = 1, why = 0;
            ni = u16(q); q += 2; iram = q; q += 4 * ni;
            nf = u16(q); q += 2; fram = q; q += 4 * nf;
            nc = u16(q); q += 2; cyc = q; q += 6 * nc;
            p = (uint8_t *)q;
            memset(&c, 0, sizeof c);
            c.rd = brd; c.wr = bwr; c.io = bio; cur = &c;
            setregs(&c, ini);
            for (j = 0; j < ni; j++) mem[u24(iram + 4 * j)] = iram[4 * j + 3];
            nbus = 0;
            while (nbus < nc) m816_step(&c);
            if (nbus != nc) { ok = 0; why = 1; }
            for (j = 0; ok && j < nc; j++) {
                unsigned fl = u16(cyc + 6 * j + 4);
                unsigned mine = bus[j].f, want = (fl & 15) | (fl & 128) | (fl & 256);
                if (fl & 512) continue;                     /* stopped */
                if ((mine & 0x18f) != (want & 0x18f)) { ok = 0; why = 2; }
                else if (bus[j].a != u24(cyc + 6 * j)) { ok = 0; why = 3; }
                else if (!(fl & 256) && bus[j].v != cyc[6 * j + 3]) { ok = 0; why = 4; }
            }
            if (ok && !sameregs(&c, fin)) { ok = 0; why = 5; }
            for (j = 0; ok && j < nf; j++)
                if (mem[u24(fram + 4 * j)] != fram[4 * j + 3]) { ok = 0; why = 6; }
            if (!ok) {
                filebad++;
                if (fileshown < maxshow && shown < 200) {
                    fileshown++; shown++;
                    printf("%s test %u (why %d):\n", argv[i], t, why);
                    showregs("was ", ini);
                    showregs("want", fin);
                    printf("  got  pc %02x:%04x s %04x p %02x a %04x x %04x y %04x dbr %02x d %04x e %d\n",
                           c.pbr, c.pc, c.s, c.p, c.a, c.x, c.y, c.dbr, c.d, c.e);
                    for (j = 0; (j < nc || j < nbus) && j < 40; j++) {
                        if (j < nbus && j < NB) printf("  %06x %02x %c%c%c%c%c", bus[j].a, bus[j].v, bus[j].f & 1 ? 'd' : '-', bus[j].f & 2 ? 'p' : '-',
                                                       bus[j].f & 4 ? 'v' : '-', bus[j].f & 8 ? 'r' : 'w', bus[j].f & 128 ? 'l' : '-');
                        else printf("  --              ");
                        if (j < nc) {
                            unsigned fl = u16(cyc + 6 * j + 4);
                            printf("   want %06x %02x %c%c%c%c%c%s\n", u24(cyc + 6 * j), cyc[6 * j + 3], fl & 1 ? 'd' : '-', fl & 2 ? 'p' : '-',
                                   fl & 4 ? 'v' : '-', fl & 8 ? 'r' : 'w', fl & 128 ? 'l' : '-', fl & 512 ? " (stopped)" : "");
                        } else printf("\n");
                    }
                }
            }
            for (j = 0; j < ni; j++) mem[u24(iram + 4 * j)] = 0;
            for (j = 0; j < nf; j++) mem[u24(fram + 4 * j)] = 0;
            for (j = 0; j < nbus && j < NB; j++) mem[bus[j].a] = 0;
        }
        total += n; bad += filebad;
        if (filebad || verbose) printf("%s: %ld of %u wrong\n", argv[i], filebad, n);
        free(buf);
    }
    printf("model: %ld tests, %ld wrong\n", total, bad);
    return bad != 0;
}
