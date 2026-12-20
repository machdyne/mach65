/*
 * mach65 -- the SNES model's sound DSP: eight voices of BRR samples,
 * their envelopes, pitch modulation, noise, echo with its eight-tap
 * filter, and the stereo mix, 32,000 samples a second.
 *
 * What it does, register by register, follows the published
 * descriptions of the S-DSP. How it does it is mach65's own, and not
 * the chip's to the bit: a schedule of its own (snes_dsp.c), its own
 * interpolation table (Gaussian-shaped, computed here, not the chip's),
 * its own rounding in places. The gateware (rtl/apu/dsp.v) does the
 * same as this, clock for clock and bit for bit.
 *
 * Sources: SNESDEV (the S-DSP's registers, BRR, the envelope modes
 * and their rate table, echo, noise, pitch modulation: from memory of
 * the wiki's pages).
 */
#ifndef SNES_DSP_H
#define SNES_DSP_H
#include <stdint.h>

typedef struct snes_dsp_voice {
    uint16_t addr;              /* the BRR block being played */
    uint8_t  grp;               /* groups of four samples done in it (0-4) */
    uint8_t  hdr;               /* its header */
    int16_t  x[8];              /* the last two groups, oldest first */
    uint16_t ctr;               /* position: 12 bits of fraction, 0-3 a sample in the group */
    uint16_t env;               /* 0-7FFh */
    uint8_t  mode;              /* 0 attack, 1 decay, 2 sustain, 3 release */
    uint8_t  on;                /* playing */
    int16_t  out;               /* the last output (after the envelope), for pitch modulation */
    /* within the sample: what the voice's cycles read */
    uint8_t  go;                /* 0 nothing to read; 1 a group; 2 key on; 3 the loop */
    uint8_t  d0, d1, h, b0, b1; /* the bytes read */
} snes_dsp_voice_t;

typedef struct snes_dsp {
    snes_dsp_voice_t v[8];
    uint8_t  kon_pend, kon;     /* written to 4Ch since the last latch; latched for this sample */
    uint16_t noise;
    uint16_t gcount;            /* 0-30719, a step each sample: the envelopes' and noise's rates */
    uint16_t epos;              /* in the echo buffer */
    int16_t  eh[2][8];          /* the echo filter's history, oldest first */
    int32_t  sum[2], esum[2];   /* the voices' mix, and what goes to the echo */
    int16_t  fir[2];            /* the echo filter's output this sample */
    uint8_t  el[4];             /* the echo bytes read */
    int16_t  outl, outr;        /* this sample, as it goes out */
    int16_t  pend_out;          /* a voice's results, committed a cycle later */
    uint8_t  c;                 /* the cycle in the sample, 0-31 */
    uint64_t samples;
} snes_dsp_t;

#endif
