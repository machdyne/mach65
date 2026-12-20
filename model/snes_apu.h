/*
 * mach65 -- the SNES model's sound unit: the SPC700 with its 64 KB of
 * RAM, its registers at F0h-FFh (the timers, the four ports to the
 * main processor, the DSP's address and data), and our own boot
 * program at FFC0h (tools/mkipl.py), and the DSP (snes_dsp.c), which
 * does its share of the work after each cycle's access.
 *
 * Time: the sound processor's cycles come at 1.024 MHz against the
 * master clock's 21.477 MHz: every master clock adds 5632 to an
 * accumulator, and a cycle happens when it reaches 118125 (5632/118125
 * = 1024000/21477272.7). The cycle's read or write happens at that
 * master clock, before the main processor's access in the same one.
 *
 * Sources: SNESDEV (the S-SMP's registers, timers and ports; the boot
 * protocol), SST-SPC through model/spc700.c; the DSP: snes_dsp.c.
 */
#ifndef SNES_APU_H
#define SNES_APU_H
#include <stdint.h>
#include "spc700.h"
#include "snes_dsp.h"

#define APU_STEP 5632
#define APU_DIV  118125

typedef struct snes_apu {
    spc700_t spc;
    uint8_t  ram[65536];
    uint8_t  in[4];                     /* written by the main processor (2140h-2143h), read at F4h-F7h */
    uint8_t  out[4], out_prev[4];       /* written at F4h-F7h, read at 2140h-2143h */
    uint64_t out_clk[4];                /* the master clock of the last write: a read in that clock sees the one before */
    uint8_t  control, dspaddr, dsp[128];
    uint8_t  target[3], stage2[3], stage3[3];
    uint8_t  div01, div2;
    uint32_t acc;
    uint64_t cycles, now;               /* now: the master clock */
    void    *co;                        /* the processor's coroutine */
    snes_dsp_t dsp_s;
    /* for the bench: each cycle, at its read or write */
    void   (*hook)(void *ctx, uint16_t a, int kind, uint8_t v);
    void   (*hook_snd)(void *ctx, int16_t l, int16_t r);      /* each sample, 32 kHz */
    void    *hook_ctx;
} snes_apu_t;

#ifdef __cplusplus
extern "C" {
#endif
void    snes_apu_reset(snes_apu_t *p);
void    snes_apu_tick(snes_apu_t *p, uint64_t clk);       /* one master clock (clk: its number) */
uint8_t snes_apu_port_rd(snes_apu_t *p, int n, uint64_t clk);
void    snes_apu_port_wr(snes_apu_t *p, int n, uint8_t v);
void    snes_dsp_reset(snes_apu_t *p);
void    snes_dsp_write(snes_apu_t *p, uint8_t reg, uint8_t v);
void    snes_dsp_cycle(snes_apu_t *p);
#ifdef __cplusplus
}
#endif
#endif
