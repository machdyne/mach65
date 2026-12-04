/*
 * mach65 -- the single-step tests against the model.
 *
 *   vectest [-d] file.bin ...      -d: with decimal mode
 *
 * Every test: registers and memory in, one instruction, then the
 * registers, the memory and every bus cycle compared.
 * Sources: SST-65.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../model/m65.h"

static uint8_t mem[65536];
static struct { uint16_t a; uint8_t v, w; } bus[64];
static int nbus;
static uint8_t brd(void *x, uint16_t a) { (void)x; if (nbus < 64) { bus[nbus].a = a; bus[nbus].v = mem[a]; bus[nbus].w = 0; } nbus++; return mem[a]; }
static void bwr(void *x, uint16_t a, uint8_t v) { (void)x; if (nbus < 64) { bus[nbus].a = a; bus[nbus].v = v; bus[nbus].w = 1; } nbus++; mem[a] = v; }

int main(int argc, char **argv)
{
    long total = 0, bad = 0;
    int i, decimal = 0, shown = 0;
    for (i = 1; i < argc; i++) {
        FILE *f;
        long sz, filebad = 0;
        uint8_t *buf, *p;
        uint32_t n, t;
        if (!strcmp(argv[i], "-d")) { decimal = 1; continue; }
        f = fopen(argv[i], "rb");
        if (!f) { perror(argv[i]); return 2; }
        fseek(f, 0, SEEK_END); sz = ftell(f); fseek(f, 0, SEEK_SET);
        buf = malloc(sz);
        if (fread(buf, 1, sz, f) != (size_t)sz) return 2;
        fclose(f);
        p = buf; n = p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; p += 4;
        for (t = 0; t < n; t++) {
            m65_t c;
            uint8_t *ini = p, *fin = p + 7, *q = p + 14, *iram, *fram, *cyc;
            int ni, nf, nc, j, ok = 1;
            ni = *q++; iram = q; q += 3 * ni;
            nf = *q++; fram = q; q += 3 * nf;
            nc = *q++; cyc = q; q += 4 * nc;
            p = q;
            memset(&c, 0, sizeof c);
            c.rd = brd; c.wr = bwr; c.decimal = decimal; c.ane_const = c.lxa_const = 0xee;   /* as SST-65 has them */
            c.pc = ini[0] | ini[1] << 8; c.s = ini[2]; c.a = ini[3]; c.x = ini[4]; c.y = ini[5]; c.p = ini[6];
            for (j = 0; j < ni; j++) mem[iram[3 * j] | iram[3 * j + 1] << 8] = iram[3 * j + 2];
            nbus = 0;
            while (nbus < nc) m65_step(&c);
            if (nbus != nc) ok = 0;
            for (j = 0; ok && j < nc; j++)
                if (bus[j].a != (cyc[4 * j] | cyc[4 * j + 1] << 8) || bus[j].v != cyc[4 * j + 2] || bus[j].w != cyc[4 * j + 3]) ok = 0;
            if (c.pc != (fin[0] | fin[1] << 8) || c.s != fin[2] || c.a != fin[3] || c.x != fin[4] || c.y != fin[5] || c.p != fin[6]) ok = 0;
            for (j = 0; ok && j < nf; j++)
                if (mem[fram[3 * j] | fram[3 * j + 1] << 8] != fram[3 * j + 2]) ok = 0;
            if (!ok) {
                filebad++;
                if (shown < 6) {
                    shown++;
                    printf("%s test %u: pc %04x s %02x a %02x x %02x y %02x p %02x, want pc %04x s %02x a %02x x %02x y %02x p %02x\n",
                           argv[i], t, c.pc, c.s, c.a, c.x, c.y, c.p, fin[0] | fin[1] << 8, fin[2], fin[3], fin[4], fin[5], fin[6]);
                    printf("  was p %02x a %02x x %02x y %02x\n", ini[6], ini[3], ini[4], ini[5]);
                    for (j = 0; j < nc || j < nbus; j++) {
                        if (j < nbus && j < 64) printf("  %04x %02x %c", bus[j].a, bus[j].v, bus[j].w ? 'w' : 'r'); else printf("  --        ");
                        if (j < nc) printf("   want %04x %02x %c\n", cyc[4 * j] | cyc[4 * j + 1] << 8, cyc[4 * j + 2], cyc[4 * j + 3] ? 'w' : 'r'); else printf("\n");
                    }
                }
            }
            for (j = 0; j < ni; j++) mem[iram[3 * j] | iram[3 * j + 1] << 8] = 0;
            for (j = 0; j < nf; j++) mem[fram[3 * j] | fram[3 * j + 1] << 8] = 0;
            for (j = 0; j < nbus && j < 64; j++) mem[bus[j].a] = 0;
        }
        total += n; bad += filebad;
        if (filebad) printf("%s: %ld of %u wrong\n", argv[i], filebad, n);
        free(buf);
    }
    printf("model: %ld tests, %ld wrong\n", total, bad);
    return bad != 0;
}
