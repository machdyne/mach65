// mach65 -- model and gateware of m65 in lockstep, with interrupts.
//
//   m65_lock [seeds] [cycles a seed]
//
// The single-step tests say nothing about interrupts. Here both run
// the same random memory from reset while NMI and IRQ come and go at
// random, and every bus cycle is compared: so when an interrupt is
// taken, and which vector, must agree to the cycle.
// Sources: the model and the gateware themselves.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include "Vm65.h"
#include "../model/m65.h"

static uint8_t mem_m[65536], mem_r[65536];
static uint8_t *nmi_s, *irq_s;
static long cyc_m;
struct Bus { uint16_t a; uint8_t v, w; };
static Bus q[32]; static int qn;
static m65_t c;

static void lines() { c.nmi_line = nmi_s[cyc_m]; c.irq_line = irq_s[cyc_m]; cyc_m++; }
static uint8_t brd(void *, uint16_t a) { q[qn++] = { a, mem_m[a], 0 }; lines(); return mem_m[a]; }
static void bwr(void *, uint16_t a, uint8_t v) { q[qn++] = { a, v, 1 }; mem_m[a] = v; lines(); }

static uint32_t rs;
static uint32_t rnd() { rs ^= rs << 13; rs ^= rs >> 17; rs ^= rs << 5; return rs; }

int main(int argc, char **argv)
{
    int seeds = argc > 1 ? atoi(argv[1]) : 20;
    long ncyc = argc > 2 ? atol(argv[2]) : 200000;
    Vm65 *top = new Vm65;
    long total = 0, ints = 0;
    nmi_s = (uint8_t *)malloc(ncyc + 64); irq_s = (uint8_t *)malloc(ncyc + 64);
    for (int sd = 1; sd <= seeds; sd++) {
        rs = 0x9e3779b9u * sd + 1;
        for (int i = 0; i < 65536; i++) {
            uint8_t b = rnd() >> 24;
            // no JAMs, and fewer BRKs and RTIs so that programs run on
            if ((b & 0x1f) == 0x12 || b == 0x02 || b == 0x22 || b == 0x42 || b == 0x62) b = 0xea;
            if ((b == 0x00 || b == 0x40) && (rnd() & 3)) b = 0x58;      // CLI instead
            mem_m[i] = mem_r[i] = b;
        }
        // interrupt lines: stretches of quiet, pulses of random length
        int nv = 0, iv = 0; long nl = 0, il = 0;
        for (long i = 0; i < ncyc + 64; i++) {
            if (nl-- <= 0) { nv = !nv; nl = nv ? 1 + rnd() % 6 : 3 + rnd() % 60; }
            if (il-- <= 0) { iv = !iv; il = iv ? 1 + rnd() % 30 : 3 + rnd() % 90; }
            nmi_s[i] = nv; irq_s[i] = iv;
        }
        memset(&c, 0, sizeof c);
        c.rd = brd; c.wr = bwr; c.decimal = DEC; c.ane_const = c.lxa_const = 0xee; cyc_m = 0; qn = 0;
        top->ce = 1; top->rdy = 1; top->res = 0; top->nmi = 0; top->irq = 0; top->din = 0;
        top->rst = 1; top->clk = 0; top->eval(); top->clk = 1; top->eval(); top->clk = 0; top->eval();
        top->rst = 0; top->eval();
        int qi = 0, first = 1;
        for (long n = 0; n < ncyc; n++) {
            if (qi == qn) {
                qi = qn = 0;
                if (first) { m65_reset(&c); first = 0; }
                else {
                    long before = cyc_m;
                    m65_step(&c);
                    if (cyc_m - before == 7 && q[2].w && q[0].a == q[1].a) ints++;
                }
            }
            Bus e = q[qi++];
            uint16_t a = top->addr; uint8_t w = !top->rw, v;
            if (w) { v = top->dout; mem_r[a] = v; } else { v = mem_r[a]; top->din = v; }
            if (a != e.a || v != e.v || w != e.w) {
                printf("seed %d cycle %ld: gateware %04x %02x %c, model %04x %02x %c\n", sd, n, a, v, w ? 'w' : 'r', e.a, e.v, e.w ? 'w' : 'r');
                return 1;
            }
            top->nmi = nmi_s[n]; top->irq = irq_s[n];
            top->eval(); top->clk = 1; top->eval(); top->clk = 0; top->eval();
            if (c.jam) break;
        }
        total += ncyc;
    }
    printf("lockstep: %d seeds, %ld cycles, %ld interrupts taken, every bus cycle equal\n", seeds, total, ints);
    return 0;
}
