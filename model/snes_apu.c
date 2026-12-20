/*
 * mach65 -- the SNES model's sound unit (snes_apu.h).
 *
 * The SPC700 model (spc700.c) runs a whole instruction per call; here
 * it runs in a coroutine of its own, and each of its bus calls waits
 * for its cycle's master clock before it reads or writes. So the
 * sound processor and the main processor see each other's port
 * writes at the master clock they happen.
 *
 * Timers: 0 and 1 count every 128 cycles of the sound processor
 * (8 kHz), 2 every 16 (64 kHz). Each counts up to its target (0 is
 * 256) and then adds one to its four-bit counter at FDh-FFh, which a
 * read clears. Switching a timer on clears both counts.
 *
 * Sources: as snes_apu.h.
 */
#define _XOPEN_SOURCE 700
#include <stdlib.h>
#include <string.h>
#include <ucontext.h>
#include "snes_apu.h"
#include "spc_ipl.h"

typedef struct { ucontext_t main, co; char *stack; } co_t;

static void yield(snes_apu_t *p) { co_t *c = (co_t *)p->co; swapcontext(&c->co, &c->main); }

/* this cycle's timers, after its access; `rd` the counter it read (3: none) */
static void timers(snes_apu_t *p, int rd)
{
    int inc[3] = { 0, 0, 0 }, i;
    p->div01 = (p->div01 + 1) & 127;
    p->div2 = (p->div2 + 1) & 15;
    for (i = 0; i < 3; i++) {
        int step = i < 2 ? p->div01 == 0 : p->div2 == 0;
        if (step && (p->control >> i & 1)) {
            p->stage2[i]++;
            if (p->stage2[i] == p->target[i]) { p->stage2[i] = 0; inc[i] = 1; }
        }
        if (i == rd) p->stage3[i] = 0;
        p->stage3[i] = (p->stage3[i] + inc[i]) & 15;
    }
}

static uint8_t io_rd(snes_apu_t *p, uint16_t a, int *rd)
{
    switch (a) {
    case 0xf2: return p->dspaddr;
    case 0xf3: return p->dsp[p->dspaddr & 0x7f];
    case 0xf4: case 0xf5: case 0xf6: case 0xf7: return p->in[a - 0xf4];
    case 0xf8: case 0xf9: return p->ram[a];
    case 0xfd: case 0xfe: case 0xff: *rd = a - 0xfd; return p->stage3[a - 0xfd];
    default: return 0;          /* F0h, F1h, FAh-FCh: written only */
    }
}

static void io_wr(snes_apu_t *p, uint16_t a, uint8_t v)
{
    int i;
    switch (a) {
    case 0xf1:
        for (i = 0; i < 3; i++)
            if ((v >> i & 1) && !(p->control >> i & 1)) { p->stage2[i] = 0; p->stage3[i] = 0; }
        if (v & 0x10) p->in[0] = p->in[1] = 0;
        if (v & 0x20) p->in[2] = p->in[3] = 0;
        p->control = v;
        break;
    case 0xf2: p->dspaddr = v; break;
    case 0xf3:
        if (!(p->dspaddr & 0x80)) {
            p->dsp[p->dspaddr] = (p->dspaddr == 0x7c) ? 0 : v;
            snes_dsp_write(p, p->dspaddr, v);
        }
        break;
    case 0xf4: case 0xf5: case 0xf6: case 0xf7:
        i = a - 0xf4;
        p->out_prev[i] = p->out[i]; p->out[i] = v; p->out_clk[i] = p->now;
        break;
    case 0xfa: case 0xfb: case 0xfc: p->target[a - 0xfa] = v; break;
    default: break;
    }
}

static uint8_t bus_rd(void *ctx, uint16_t a)
{
    snes_apu_t *p = (snes_apu_t *)ctx;
    int rd = 3;
    uint8_t v;
    yield(p);
    if (a >= 0xf0 && a <= 0xff) v = io_rd(p, a, &rd);
    else if (a >= 0xffc0 && (p->control & 0x80)) v = spc_ipl[a - 0xffc0];
    else v = p->ram[a];
    timers(p, rd);
    snes_dsp_cycle(p);
    if (p->hook) p->hook(p->hook_ctx, a, 0, v);
    return v;
}
static void bus_wr(void *ctx, uint16_t a, uint8_t v)
{
    snes_apu_t *p = (snes_apu_t *)ctx;
    yield(p);
    if (a >= 0xf0 && a <= 0xff) io_wr(p, a, v);
    p->ram[a] = v;
    timers(p, 3);
    snes_dsp_cycle(p);
    if (p->hook) p->hook(p->hook_ctx, a, 1, v);
}
static void bus_io(void *ctx)
{
    snes_apu_t *p = (snes_apu_t *)ctx;
    yield(p);
    timers(p, 3);
    snes_dsp_cycle(p);
    if (p->hook) p->hook(p->hook_ctx, 0, 2, 0);
}

static snes_apu_t *starting;
static void run(void)
{
    snes_apu_t *p = starting;
    spc700_reset(&p->spc);
    for (;;) spc700_step(&p->spc);
}

void snes_apu_reset(snes_apu_t *p)
{
    co_t *c = (co_t *)p->co;
    if (!c) {
        c = (co_t *)calloc(1, sizeof *c);
        c->stack = (char *)malloc(1 << 16);
        p->co = c;
    }
    memset(p->ram, 0, sizeof p->ram);
    memset(p->in, 0, 4); memset(p->out, 0, 4); memset(p->out_prev, 0, 4); memset(p->out_clk, 0xff, sizeof p->out_clk);
    p->control = 0x80; p->dspaddr = 0; memset(p->dsp, 0, sizeof p->dsp); p->dsp[0x6c] = 0xe0;
    snes_dsp_reset(p);
    memset(p->target, 0, 3); memset(p->stage2, 0, 3); memset(p->stage3, 0, 3);
    p->div01 = p->div2 = 0; p->acc = 0; p->cycles = 0;
    memset(&p->spc, 0, sizeof p->spc);
    p->spc.rd = bus_rd; p->spc.wr = bus_wr; p->spc.io = bus_io; p->spc.ctx = p;
    getcontext(&c->co);
    c->co.uc_stack.ss_sp = c->stack; c->co.uc_stack.ss_size = 1 << 16; c->co.uc_link = NULL;
    makecontext(&c->co, run, 0);
    starting = p;
    swapcontext(&c->main, &c->co);      /* up to its first cycle */
}

void snes_apu_tick(snes_apu_t *p, uint64_t clk)
{
    co_t *c = (co_t *)p->co;
    p->now = clk;
    p->acc += APU_STEP;
    if (p->acc >= APU_DIV) {
        p->acc -= APU_DIV;
        p->cycles++;
        swapcontext(&c->main, &c->co);  /* this cycle's access, then on to the next cycle's */
    }
}

uint8_t snes_apu_port_rd(snes_apu_t *p, int n, uint64_t clk) { return p->out_clk[n] == clk ? p->out_prev[n] : p->out[n]; }
void snes_apu_port_wr(snes_apu_t *p, int n, uint8_t v) { p->in[n] = v; }
