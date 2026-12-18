// mach65 -- the 65816 single-step tests against the gateware (rtl/cpu/m816).
//
//   m816_vec [-v] file.bin ...
//
// Every test: registers and memory in, as many cycles as the test has,
// then the registers, the memory and every bus cycle compared, as
// sim/vec816.c does for the model. A cycle is two clocks: `ce`, then
// the clock after it, in which the core does its arithmetic.
// Sources: SST-816.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include "Vm816.h"
#include "Vm816___024root.h"

static uint8_t *mem;
static unsigned u16(const uint8_t *p) { return p[0] | p[1] << 8; }
static unsigned u24(const uint8_t *p) { return p[0] | p[1] << 8 | p[2] << 16; }
#define NB 8192

int main(int argc, char **argv)
{
    Verilated::commandArgs(argc, argv);
    Vm816 *top = new Vm816;
    auto *r = top->rootp;
    long total = 0, bad = 0;
    int shown = 0, maxshow = 3;
    static uint32_t ba[NB]; static uint8_t bv[NB]; static uint16_t bf[NB];
    mem = (uint8_t *)calloc(1 << 24, 1);
    top->ce = 1; top->res = 0; top->nmi = 0; top->irq = 0; top->clk = 0;
    top->rst = 1; top->eval(); top->clk = 1; top->eval(); top->clk = 0; top->rst = 0; top->eval();
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "-v")) { maxshow = 1000000; continue; }
        FILE *f = fopen(argv[i], "rb");
        if (!f) { perror(argv[i]); return 2; }
        fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
        uint8_t *buf = (uint8_t *)malloc(sz), *p = buf;
        if (fread(buf, 1, sz, f) != (size_t)sz) return 2;
        fclose(f);
        uint32_t n = p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; p += 4;
        long filebad = 0;
        int fileshown = 0;
        for (uint32_t t = 0; t < n; t++) {
            const uint8_t *ini = p, *fin = p + 16, *q = p + 32;
            int ni = u16(q); q += 2; const uint8_t *iram = q; q += 4 * ni;
            int nf = u16(q); q += 2; const uint8_t *fram = q; q += 4 * nf;
            int nc = u16(q); q += 2; const uint8_t *cyc = q; q += 6 * nc;
            p = (uint8_t *)q;
            for (int j = 0; j < ni; j++) mem[u24(iram + 4 * j)] = iram[4 * j + 3];
            // the processor at the start of an opcode fetch
            r->m816__DOT__phase = 0; r->m816__DOT__insq = 0;
            r->m816__DOT__nmi_latch = 0; r->m816__DOT__nmi_prev = 0; r->m816__DOT__pend_prev = 0;
            r->m816__DOT__pc = u16(ini); r->m816__DOT__s = u16(ini + 2); r->m816__DOT__p = ini[4];
            r->m816__DOT__a = u16(ini + 5); r->m816__DOT__x = u16(ini + 7); r->m816__DOT__y = u16(ini + 9);
            r->m816__DOT__dbr = ini[11]; r->m816__DOT__d = u16(ini + 12); r->m816__DOT__pbr = ini[14]; r->m816__DOT__e = ini[15];
            if (ini[15]) r->m816__DOT__s = 0x100 | (u16(ini + 2) & 0xff);   // the tests' initial S is not, the chip's always is
            top->eval();
            bool ok = true;
            int why = 0;
            for (int j = 0; j < nc; j++) {
                uint32_t a = top->addr;
                int w = !top->rw, io = !top->vda && !top->vpa;
                uint8_t v = 0;
                if (w) { v = top->dout; mem[a] = v; }
                else if (!io) v = mem[a];
                top->din = io ? 0 : v;
                uint16_t fl = top->vda | top->vpa << 1 | top->vpb << 2 | (w ? 0 : 8) | top->mlb << 7 | (io && !w ? 256 : 0);
                if (j < NB) { ba[j] = a; bv[j] = v; bf[j] = fl; }
                unsigned want = u16(cyc + 6 * j + 4);
                if (!(want & 512) && ok) {
                    if ((fl & 0x18f) != (want & 0x18f)) { ok = false; why = 2; }
                    else if (a != u24(cyc + 6 * j)) { ok = false; why = 3; }
                    else if (!(want & 256) && v != cyc[6 * j + 3]) { ok = false; why = 4; }
                }
                top->ce = 1; top->eval(); top->clk = 1; top->eval(); top->clk = 0; top->eval();
                top->ce = 0; top->eval(); top->clk = 1; top->eval(); top->clk = 0; top->eval();
            }
            unsigned gs = r->m816__DOT__s;
            if (ok && (r->m816__DOT__pc != u16(fin) || gs != u16(fin + 2) || r->m816__DOT__p != fin[4] ||
                       r->m816__DOT__a != u16(fin + 5) || r->m816__DOT__x != u16(fin + 7) || r->m816__DOT__y != u16(fin + 9) ||
                       r->m816__DOT__dbr != fin[11] || r->m816__DOT__d != u16(fin + 12) || r->m816__DOT__pbr != fin[14] ||
                       r->m816__DOT__e != fin[15])) { ok = false; why = 5; }
            for (int j = 0; ok && j < nf; j++)
                if (mem[u24(fram + 4 * j)] != fram[4 * j + 3]) { ok = false; why = 6; }
            if (!ok) {
                filebad++;
                if (fileshown < maxshow && shown < 200) {
                    fileshown++; shown++;
                    printf("%s test %u (why %d): was pc %02x:%04x s %04x p %02x a %04x x %04x y %04x dbr %02x d %04x e %d\n", argv[i], t, why,
                           ini[14], u16(ini), u16(ini + 2), ini[4], u16(ini + 5), u16(ini + 7), u16(ini + 9), ini[11], u16(ini + 12), ini[15]);
                    printf("  want pc %02x:%04x s %04x p %02x a %04x x %04x y %04x dbr %02x d %04x e %d\n",
                           fin[14], u16(fin), u16(fin + 2), fin[4], u16(fin + 5), u16(fin + 7), u16(fin + 9), fin[11], u16(fin + 12), fin[15]);
                    printf("  got  pc %02x:%04x s %04x p %02x a %04x x %04x y %04x dbr %02x d %04x e %d\n",
                           r->m816__DOT__pbr, r->m816__DOT__pc, gs, r->m816__DOT__p, r->m816__DOT__a, r->m816__DOT__x, r->m816__DOT__y,
                           r->m816__DOT__dbr, r->m816__DOT__d, r->m816__DOT__e);
                    for (int j = 0; j < nc && j < 40; j++) {
                        unsigned fl = u16(cyc + 6 * j + 4);
                        printf("  %06x %02x %c%c%c%c%c   want %06x %02x %c%c%c%c%c\n", ba[j], bv[j],
                               bf[j] & 1 ? 'd' : '-', bf[j] & 2 ? 'p' : '-', bf[j] & 4 ? 'v' : '-', bf[j] & 8 ? 'r' : 'w', bf[j] & 128 ? 'l' : '-',
                               u24(cyc + 6 * j), cyc[6 * j + 3], fl & 1 ? 'd' : '-', fl & 2 ? 'p' : '-', fl & 4 ? 'v' : '-', fl & 8 ? 'r' : 'w', fl & 128 ? 'l' : '-');
                    }
                }
            }
            for (int j = 0; j < ni; j++) mem[u24(iram + 4 * j)] = 0;
            for (int j = 0; j < nf; j++) mem[u24(fram + 4 * j)] = 0;
            for (int j = 0; j < nc && j < NB; j++) mem[ba[j]] = 0;
        }
        total += n; bad += filebad;
        if (filebad) printf("%s: %ld of %u wrong\n", argv[i], filebad, n);
        free(buf);
    }
    printf("gateware: %ld tests, %ld wrong\n", total, bad);
    return bad != 0;
}
