// mach65 -- model and gateware of m816 in lockstep, with interrupts.
//
//   m816_lock [seeds] [cycles a seed]
//
// The single-step tests say nothing about interrupts, WAI or reset.
// Here both run the same random memory from reset while NMI and IRQ
// come and go at random, and every bus cycle is compared (address,
// value, read or write, VDA/VPA/VPB/MLB): so when an interrupt is
// taken, which vector, and when WAI wakes must agree to the cycle.
// The 64 KB of memory appear in every bank.
// Sources: the model and the gateware themselves.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include "Vm816.h"
#include "../model/m816.h"

static uint8_t mem_m[65536], mem_r[65536];
static uint8_t *nmi_s, *irq_s;
static long cyc_m;
struct Bus { uint32_t a; uint8_t v, w, k; };
static Bus q[16384]; static int qn;
static m816_t c;

static void lines() { c.nmi_line = nmi_s[cyc_m]; c.irq_line = irq_s[cyc_m]; cyc_m++; }
static uint8_t brd(void *, uint32_t a, int k) { q[qn++] = { a, mem_m[a & 0xffff], 0, (uint8_t)k }; lines(); return mem_m[a & 0xffff]; }
static void bwr(void *, uint32_t a, uint8_t v, int k) { q[qn++] = { a, v, 1, (uint8_t)k }; mem_m[a & 0xffff] = v; lines(); }
static void bio(void *, uint32_t a, int k) { q[qn++] = { a, 0, 0, (uint8_t)(k | 16) }; lines(); }

static uint32_t rs;
static uint32_t rnd() { rs ^= rs << 13; rs ^= rs >> 17; rs ^= rs << 5; return rs; }

int main(int argc, char **argv)
{
    int seeds = argc > 1 ? atoi(argv[1]) : 20;
    long ncyc = argc > 2 ? atol(argv[2]) : 200000;
    Vm816 *top = new Vm816;
    long total = 0, ints = 0, wais = 0;
    nmi_s = (uint8_t *)malloc(ncyc + 64); irq_s = (uint8_t *)malloc(ncyc + 64);
    for (int sd = 1; sd <= seeds; sd++) {
        rs = 0x9e3779b9u * sd + 1;
        for (int i = 0; i < 65536; i++) {
            uint8_t b = rnd() >> 24;
            if (b == 0xdb) b = 0xea;                                       // no STP
            if ((b == 0x00 || b == 0x02 || b == 0x40 || b == 0xcb) && (rnd() & 3)) b = 0x58;   // fewer BRK, COP, RTI, WAI: CLI instead
            if ((b == 0x54 || b == 0x44) && (rnd() & 7)) b = 0xea;         // block moves run long
            mem_m[i] = mem_r[i] = b;
        }
        int nv = 0, iv = 0; long nl = 0, il = 0;
        for (long i = 0; i < ncyc + 64; i++) {
            if (nl-- <= 0) { nv = !nv; nl = nv ? 1 + rnd() % 6 : 3 + rnd() % 80; }
            if (il-- <= 0) { iv = !iv; il = iv ? 1 + rnd() % 30 : 3 + rnd() % 120; }
            nmi_s[i] = nv; irq_s[i] = iv;
        }
        memset(&c, 0, sizeof c);
        c.rd = brd; c.wr = bwr; c.io = bio; cyc_m = 0; qn = 0;
        c.s = 0x01ff; c.p = 0x34;
        top->ce = 1; top->res = 0; top->nmi = 0; top->irq = 0; top->din = 0;
        top->rst = 1; top->clk = 0; top->eval(); top->clk = 1; top->eval(); top->clk = 0; top->eval();
        top->rst = 0; top->eval();
        int qi = 0, first = 1;
        for (long n = 0; n < ncyc; n++) {
            if (qi == qn) {
                qi = qn = 0;
                if (first) { m816_reset(&c); first = 0; }
                else {
                    int wai = c.wai;
                    m816_step(&c);
                    if (!wai && (q[0].k & 16) && qn >= 7 && (q[qn - 1].k & M816_VPB)) ints++;
                    if (wai && !c.wai) wais++;
                }
            }
            Bus e = q[qi++];
            uint32_t a = top->addr; uint8_t w = !top->rw, io = !top->vda && !top->vpa, v = 0;
            uint8_t k = top->vda | top->vpa << 1 | top->vpb << 2 | top->mlb << 3;
            if (w) { v = top->dout; mem_r[a & 0xffff] = v; } else if (!io) v = mem_r[a & 0xffff];
            top->din = v;
            uint8_t ek = e.k & 15;
            if (a != e.a || w != e.w || k != ek || (!io && v != e.v) || (w && v != e.v)) {
                printf("seed %d cycle %ld: gateware %06x %02x %c k%x, model %06x %02x %c k%x\n", sd, n, a, v, w ? 'w' : 'r', k,
                       e.a, e.v, e.w ? 'w' : 'r', ek);
                return 1;
            }
            top->nmi = nmi_s[n]; top->irq = irq_s[n];
            top->ce = 1; top->eval(); top->clk = 1; top->eval(); top->clk = 0; top->eval();
            top->ce = 0; top->eval(); top->clk = 1; top->eval(); top->clk = 0; top->eval();
        }
        total += ncyc;
    }
    printf("lockstep: %d seeds, %ld cycles, %ld interrupts taken, %ld WAIs woken, every bus cycle equal\n", seeds, total, ints, wais);
    return 0;
}
