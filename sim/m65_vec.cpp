// mach65 -- the single-step tests against the gateware (rtl/cpu/m65).
//
//   m65_vec file.bin ...
//
// Every test: registers and memory in, as many cycles as the test has,
// then the registers, the memory and every bus cycle compared. One
// clock is one cycle (ce held high).
// Sources: SST-65.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include "Vm65.h"
#include "Vm65___024root.h"

static uint8_t mem[65536];

int main(int argc, char **argv)
{
    Verilated::commandArgs(argc, argv);
    Vm65 *top = new Vm65;
    auto *r = top->rootp;
    long total = 0, bad = 0;
    int shown = 0;
    top->ce = 1; top->rdy = 1; top->res = 0; top->rst = 0; top->nmi = 0; top->irq = 0; top->clk = 0;
    for (int i = 1; i < argc; i++) {
        FILE *f = fopen(argv[i], "rb");
        if (!f) { perror(argv[i]); return 2; }
        fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
        uint8_t *buf = (uint8_t *)malloc(sz), *p = buf;
        if (fread(buf, 1, sz, f) != (size_t)sz) return 2;
        fclose(f);
        uint32_t n = p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; p += 4;
        long filebad = 0;
        for (uint32_t t = 0; t < n; t++) {
            uint8_t *ini = p, *fin = p + 7, *q = p + 14;
            int ni = *q++; uint8_t *iram = q; q += 3 * ni;
            int nf = *q++; uint8_t *fram = q; q += 3 * nf;
            int nc = *q++; uint8_t *cyc = q; q += 4 * nc;
            p = q;
            for (int j = 0; j < ni; j++) mem[iram[3 * j] | iram[3 * j + 1] << 8] = iram[3 * j + 2];
            // the processor at the start of an opcode fetch
            uint16_t pc = ini[0] | ini[1] << 8;
            // (put there by one cycle of the state that ends an instruction)
            r->m65__DOT__state = 9; r->m65__DOT__take = 0; r->m65__DOT__rstp = 0;
            r->m65__DOT__nmi_latch = 0; r->m65__DOT__nmi_prev = 0; r->m65__DOT__pend_r = 0;
            r->m65__DOT__pc = pc; r->m65__DOT__s = ini[2]; r->m65__DOT__a = ini[3];
            r->m65__DOT__x = ini[4]; r->m65__DOT__y = ini[5];
            uint8_t ip = ini[6];
            r->m65__DOT__fc = ip & 1; r->m65__DOT__fz = (ip >> 1) & 1; r->m65__DOT__fi = (ip >> 2) & 1;
            r->m65__DOT__fd = (ip >> 3) & 1; r->m65__DOT__fv = (ip >> 6) & 1; r->m65__DOT__fn = (ip >> 7) & 1;
            top->eval(); top->clk = 1; top->eval(); top->clk = 0; top->eval();
            bool ok = true;
            uint16_t ba[64]; uint8_t bv[64], bw[64];
            for (int j = 0; j < nc; j++) {
                uint16_t a = top->addr;
                uint8_t w = !top->rw, v;
                if (w) { v = top->dout; mem[a] = v; } else { v = mem[a]; top->din = v; }
                if (j < 64) { ba[j] = a; bv[j] = v; bw[j] = w; }
                if (a != (cyc[4 * j] | cyc[4 * j + 1] << 8) || v != cyc[4 * j + 2] || w != cyc[4 * j + 3]) ok = false;
                top->eval(); top->clk = 1; top->eval(); top->clk = 0; top->eval();
            }
            uint8_t fp = r->m65__DOT__fc | r->m65__DOT__fz << 1 | r->m65__DOT__fi << 2 | r->m65__DOT__fd << 3 |
                         r->m65__DOT__fv << 6 | r->m65__DOT__fn << 7;
            // bits 4 and 5 of P are not flip-flops: compare the six that are
            if (r->m65__DOT__pc != (fin[0] | fin[1] << 8) || r->m65__DOT__s != fin[2] || r->m65__DOT__a != fin[3] ||
                r->m65__DOT__x != fin[4] || r->m65__DOT__y != fin[5] || fp != (fin[6] & 0xcf)) ok = false;
            for (int j = 0; ok && j < nf; j++)
                if (mem[fram[3 * j] | fram[3 * j + 1] << 8] != fram[3 * j + 2]) ok = false;
            if (!ok) {
                filebad++;
                if (shown < 6) {
                    shown++;
                    printf("%s test %u: pc %04x s %02x a %02x x %02x y %02x p %02x, want pc %04x s %02x a %02x x %02x y %02x p %02x (was a %02x x %02x y %02x p %02x)\n",
                           argv[i], t, r->m65__DOT__pc, r->m65__DOT__s, r->m65__DOT__a, r->m65__DOT__x, r->m65__DOT__y, fp,
                           fin[0] | fin[1] << 8, fin[2], fin[3], fin[4], fin[5], fin[6], ini[3], ini[4], ini[5], ini[6]);
                    for (int j = 0; j < nc; j++)
                        printf("  %04x %02x %c   want %04x %02x %c\n", ba[j], bv[j], bw[j] ? 'w' : 'r',
                               cyc[4 * j] | cyc[4 * j + 1] << 8, cyc[4 * j + 2], cyc[4 * j + 3] ? 'w' : 'r');
                }
            }
            for (int j = 0; j < ni; j++) mem[iram[3 * j] | iram[3 * j + 1] << 8] = 0;
            for (int j = 0; j < nf; j++) mem[fram[3 * j] | fram[3 * j + 1] << 8] = 0;
            for (int j = 0; j < nc && j < 64; j++) mem[ba[j]] = 0;
        }
        total += n; bad += filebad;
        if (filebad) printf("%s: %ld of %u wrong\n", argv[i], filebad, n);
        free(buf);
    }
    printf("gateware: %ld tests, %ld wrong\n", total, bad);
    return bad != 0;
}
