/*
 * mach65 -- the SPC700 model against the single-step tests: for every
 * test, the registers and memory after one instruction, and every bus
 * cycle (read, write or internal; its address; the byte written, and
 * the byte read where the test gives it).
 *
 *   vecspc build/vec/spc700/NN.bin ...
 *
 * Sources: SST-SPC (the tests), the model.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include "../model/spc700.h"

static uint8_t mem[65536];
typedef struct { uint8_t kind; uint16_t a; uint8_t v; } cyc_t;
static cyc_t seen[64];
static int nseen;

static uint8_t rd(void *ctx, uint16_t a) { (void)ctx; if (nseen < 64) seen[nseen++] = (cyc_t){ 0, a, mem[a] }; return mem[a]; }
static void wr(void *ctx, uint16_t a, uint8_t v) { (void)ctx; if (nseen < 64) seen[nseen++] = (cyc_t){ 1, a, v }; mem[a] = v; }
static void io(void *ctx) { (void)ctx; if (nseen < 64) seen[nseen++] = (cyc_t){ 2, 0, 0 }; }

static int u16(const uint8_t *p) { return p[0] | p[1] << 8; }

int main(int argc, char **argv)
{
    long tests = 0, bad = 0;
    for (int fi = 1; fi < argc; fi++) {
        FILE *f = fopen(argv[fi], "rb");
        if (!f) { perror(argv[fi]); return 2; }
        fseek(f, 0, SEEK_END); long n = ftell(f); fseek(f, 0, SEEK_SET);
        uint8_t *b = malloc(n);
        if (fread(b, 1, n, f) != (size_t)n) return 2;
        fclose(f);
        long fbad = 0;
        for (const uint8_t *p = b; p < b + n; ) {
            int nc = u16(p), ni = u16(p + 2), nf = u16(p + 4);
            const uint8_t *ri = p + 6, *rf = p + 13, *ram = p + 20, *cy = ram + 3 * (ni + nf);
            p = cy + 4 * nc;
            spc700_t c;
            memset(&c, 0, sizeof c);
            c.rd = rd; c.wr = wr; c.io = io;
            c.pc = (uint16_t)u16(ri); c.a = ri[2]; c.x = ri[3]; c.y = ri[4]; c.sp = ri[5]; c.psw = ri[6];
            memset(mem, 0, sizeof mem);
            for (int k = 0; k < ni; k++) mem[u16(ram + 3 * k)] = ram[3 * k + 2];
            nseen = 0;
            uint8_t op = mem[c.pc];
            /* SLEEP and STOP: their tests stop after so many cycles */
            if (op == 0xef || op == 0xff) while (nseen < nc) spc700_step(&c);
            else spc700_step(&c);
            int ok = c.pc == u16(rf) && c.a == rf[2] && c.x == rf[3] && c.y == rf[4] && c.sp == rf[5] && c.psw == rf[6];
            for (int k = 0; k < nf; k++) if (mem[u16(ram + 3 * (ni + k))] != ram[3 * (ni + k) + 2]) ok = 0;
            if (nseen != nc) ok = 0;
            for (int k = 0; k < nc && k < nseen; k++) {
                int kind = cy[4 * k] & 3, nov = cy[4 * k] & 4;
                if (seen[k].kind != kind) ok = 0;
                else if (kind != 2 && seen[k].a != u16(cy + 4 * k + 1)) ok = 0;
                else if (kind != 2 && !nov && seen[k].v != cy[4 * k + 3]) ok = 0;
            }
            tests++;
            if (!ok) {
                if (fbad++ < 2) {
                    printf("%s: op %02x pc %04x: got pc %04x a %02x x %02x y %02x sp %02x psw %02x, want pc %04x a %02x x %02x y %02x sp %02x psw %02x\n",
                           argv[fi], op, u16(ri), c.pc, c.a, c.x, c.y, c.sp, c.psw, u16(rf), rf[2], rf[3], rf[4], rf[5], rf[6]);
                    printf("   cycles got:");
                    for (int k = 0; k < nseen; k++) printf(" %c%04x:%02x", "rwi"[seen[k].kind], seen[k].a, seen[k].v);
                    printf("\n   cycles want:");
                    for (int k = 0; k < nc; k++) printf(" %c%04x:%02x", "rwi"[cy[4 * k] & 3], u16(cy + 4 * k + 1), cy[4 * k + 3]);
                    printf("\n");
                }
            }
        }
        bad += fbad;
        free(b);
    }
    printf("vecspc: %ld tests, %ld failed\n", tests, bad);
    return bad != 0;
}
