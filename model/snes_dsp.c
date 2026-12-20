/*
 * mach65 -- the SNES model's sound DSP (snes_dsp.h).
 *
 * The schedule. A sample is 32 cycles of the sound processor; c is the
 * cycle in it, and everything below happens after that cycle's access
 * (in the gateware: the clock after its end), reading RAM and the
 * registers as they then are:
 *
 *   c = 3v      voice v: decide. Key on: read the directory's start
 *               address; a block played out (four groups) that ends
 *               and loops: its loop address; that ends without a loop:
 *               the voice stops. Else, if the position has passed the
 *               group, the next group (of the next block, after
 *               four). Also: voice v-1's results are committed.
 *   c = 3v+1    the block's header and the group's first byte
 *   c = 3v+2    its second byte; then the voice's sample: the group
 *               decoded, four samples interpolated, the envelope, the
 *               volumes, the pitch step. The registers are read here.
 *   c = 3v+3    committed: ENVX, OUTX, ENDX, the mix (so a read of
 *               them by the processor in this cycle has the last ones)
 *   c = 24, 25  the echo buffer's left, then right sample, read
 *   c = 25, 26  the left, then right echo: the filter, the feedback
 *   c = 26, 27  written to the echo buffer (unless FLG bit 5)
 *   c = 27      the output: the mix and the echo, by their volumes
 *   c = 28      it goes out; the echo buffer's place steps on
 *   c = 31      the rates' count steps (the envelopes, the noise);
 *               the noise steps if its rate fires; KON is latched
 *
 * The interpolation table is our own (tools/mkgauss.py): a Gaussian
 * curve, four taps summing to about 2048 (11 bits).
 *
 * Sources: as snes_dsp.h.
 */
#include <string.h>
#include "snes_apu.h"
#include "snes_gauss.h"

#define R(x) (p->dsp[(x)])

static const uint16_t rate_period[32] = {
    0, 2048, 1536, 1280, 1024, 768, 640, 512, 384, 320, 256, 192, 160, 128, 96, 80,
    64, 48, 40, 32, 24, 20, 16, 12, 10, 8, 6, 5, 4, 3, 2, 1 };

static int clamp16(int32_t v) { return v > 32767 ? 32767 : v < -32768 ? -32768 : v; }
static int fires(snes_dsp_t *d, int rate) { return rate && d->gcount % rate_period[rate] == 0; }

void snes_dsp_reset(snes_apu_t *p)
{
    snes_dsp_t *d = &p->dsp_s;
    memset(d, 0, sizeof *d);
    d->noise = 0x4000;
    for (int v = 0; v < 8; v++) d->v[v].mode = 3;
}

/* a write to a register (at F3h), after it is stored */
void snes_dsp_write(snes_apu_t *p, uint8_t reg, uint8_t v)
{
    if (reg == 0x4c) p->dsp_s.kon_pend |= v;
}

static void decode(snes_dsp_voice_t *s)
{
    int shift = s->h >> 4, filter = (s->h >> 2) & 3, k;
    uint8_t by[2] = { s->b0, s->b1 };
    int16_t nx[4];
    int32_t p1 = s->x[7], p2 = s->x[6];
    for (k = 0; k < 4; k++) {
        int n = (by[k >> 1] >> ((k & 1) ? 0 : 4)) & 15;
        int32_t v;
        if (n >= 8) n -= 16;
        v = shift <= 12 ? (n * (1 << shift)) >> 1 : (n < 0 ? -2048 : 0);
        switch (filter) {
        case 1: v += p1 + ((-p1) >> 4); break;
        case 2: v += 2 * p1 + ((-3 * p1) >> 5) - p2 + (p2 >> 4); break;
        case 3: v += 2 * p1 + ((-13 * p1) >> 6) - p2 + ((3 * p2) >> 4); break;
        default: break;
        }
        v = clamp16(v);
        v = (int16_t)(v << 1) >> 1;             /* fifteen bits, as the chip keeps them */
        nx[k] = (int16_t)v;
        p2 = p1; p1 = v;
    }
    for (k = 0; k < 4; k++) { s->x[k] = s->x[k + 4]; s->x[k + 4] = nx[k]; }
}

static uint16_t env_step(snes_dsp_t *d, snes_dsp_voice_t *s, uint8_t adsr1, uint8_t adsr2, uint8_t gain)
{
    int env = s->env;
    if (s->mode == 3) return (uint16_t)(env > 8 ? env - 8 : 0);
    if (adsr1 & 0x80) {
        if (s->mode == 0) {
            int rate = ((adsr1 & 15) << 1) + 1;
            if (fires(d, rate)) env += rate == 31 ? 1024 : 32;
            if (env >= 0x7ff) { env = 0x7ff; s->mode = 1; }
        } else {
            int rate = s->mode == 1 ? (((adsr1 >> 4) & 7) << 1) + 16 : adsr2 & 31;
            if (fires(d, rate) && env > 0) env -= ((env - 1) >> 8) + 1;
            if (s->mode == 1 && (env >> 8) <= (adsr2 >> 5)) s->mode = 2;
        }
    } else if (!(gain & 0x80)) {
        env = (gain & 0x7f) << 4;
    } else if (fires(d, gain & 31)) {
        switch ((gain >> 5) & 3) {
        case 0: env = env >= 32 ? env - 32 : 0; break;
        case 1: if (env > 0) env -= ((env - 1) >> 8) + 1; break;
        case 2: env += 32; break;
        default: env += env < 0x600 ? 32 : 8; break;
        }
        if (env > 0x7ff) env = 0x7ff;
    }
    return (uint16_t)env;
}

/* voice v's sample, at cycle 3v+2: into `n` (committed a cycle later) */
typedef struct { snes_dsp_voice_t s; int16_t vout; int32_t l, r; uint8_t endx_set, endx_clr; } vres_t;
static vres_t pend;

static void voice_sample(snes_apu_t *p, int v)
{
    snes_dsp_t *d = &p->dsp_s;
    snes_dsp_voice_t s = d->v[v];
    uint8_t *r = &p->dsp[v << 4];
    int bit = 1 << v;
    memset(&pend, 0, sizeof pend);
    if (s.go == 2) {
        memset(s.x, 0, sizeof s.x);
        s.ctr = 0; s.env = 0; s.mode = 0; s.on = 1;
        pend.endx_clr = 1;
    }
    if (s.go) {
        decode(&s);
        s.hdr = s.h;
        s.grp++;
        if (s.go != 2) s.ctr -= 0x4000;
        if (s.grp == 4 && (s.hdr & 1)) pend.endx_set = 1;
    }
    if (s.on) {
        int32_t smp, vout;
        if (R(0x3d) & bit) smp = (int16_t)(d->noise << 1) >> 1;
        else {
            int i = s.ctr >> 12, f = (s.ctr >> 4) & 0xff;
            int32_t t = ((gauss[255 - f] * s.x[i]) >> 11) + ((gauss[511 - f] * s.x[i + 1]) >> 11) +
                        ((gauss[256 + f] * s.x[i + 2]) >> 11) + ((gauss[f] * s.x[i + 3]) >> 11);
            smp = t > 16383 ? 16383 : t < -16384 ? -16384 : t;
        }
        if ((R(0x5c) & bit) || (R(0x6c) & 0x80)) s.mode = 3;
        if (R(0x6c) & 0x80) s.env = 0;
        vout = (smp * s.env) >> 11;
        pend.vout = (int16_t)vout;
        pend.l = (vout * (int8_t)r[0]) >> 6;
        pend.r = (vout * (int8_t)r[1]) >> 6;
        s.env = env_step(d, &s, r[5], r[6], r[7]);
        if (s.mode == 3 && s.env == 0) s.on = 0;
        /* the pitch, modulated by the voice before's output */
        int32_t pitch = (r[2] | r[3] << 8) & 0x3fff;
        if (v > 0 && (R(0x2d) & bit)) {
            pitch += (pitch * (d->v[v - 1].out >> 5)) >> 10;
            pitch = pitch < 0 ? 0 : pitch > 0x3fff ? 0x3fff : pitch;
        }
        s.ctr += (uint16_t)pitch;
    }
    s.out = pend.vout;
    s.go = 0;
    pend.s = s;
}

static void commit(snes_apu_t *p, int v)
{
    snes_dsp_t *d = &p->dsp_s;
    uint8_t *r = &p->dsp[v << 4];
    int bit = 1 << v;
    d->v[v] = pend.s;
    r[8] = (uint8_t)(pend.s.env >> 4);
    r[9] = (uint8_t)(pend.vout >> 7);
    if (pend.endx_clr) p->dsp[0x7c] &= (uint8_t)~bit;
    if (pend.endx_set) p->dsp[0x7c] |= (uint8_t)bit;
    d->sum[0] = clamp16(d->sum[0] + pend.l);
    d->sum[1] = clamp16(d->sum[1] + pend.r);
    if (R(0x4d) & bit) {
        d->esum[0] = clamp16(d->esum[0] + pend.l);
        d->esum[1] = clamp16(d->esum[1] + pend.r);
    }
}

static uint16_t echo_addr(snes_apu_t *p, int k) { return (uint16_t)((R(0x6d) << 8) + p->dsp_s.epos + k); }

/* the echo, one side: the sample read pushed into the filter, the filter's
   output, and what is written back */
static int16_t echo_side(snes_apu_t *p, int lr, int16_t *wr)
{
    snes_dsp_t *d = &p->dsp_s;
    int k;
    int32_t f = 0;
    for (k = 0; k < 7; k++) d->eh[lr][k] = d->eh[lr][k + 1];
    d->eh[lr][7] = (int16_t)(d->el[2 * lr] | d->el[2 * lr + 1] << 8) >> 1;
    for (k = 0; k < 8; k++) f += (d->eh[lr][k] * (int8_t)R(0x0f + (k << 4))) >> 6;
    f = clamp16(f);
    *wr = (int16_t)(clamp16(d->esum[lr] + ((f * (int8_t)R(0x0d)) >> 7)) & ~1);
    return (int16_t)f;
}

static int16_t ewr[2];

void snes_dsp_cycle(snes_apu_t *p)
{
    snes_dsp_t *d = &p->dsp_s;
    int c = d->c, v;
    uint8_t *ram = p->ram;
    if (c < 24 && c % 3 == 0) {
        v = c / 3;
        if (v > 0) commit(p, v - 1);
        snes_dsp_voice_t *s = &d->v[v];
        uint16_t dir = (uint16_t)((R(0x5d) << 8) + (R((v << 4) + 4) << 2));
        s->go = 0;
        if (d->kon & (1 << v)) {
            s->go = 2;
        } else if (s->on && s->ctr >= 0x4000) {
            if (s->grp == 4) {
                if (s->hdr & 1) {
                    if (s->hdr & 2) s->go = 3;
                    else { s->on = 0; s->env = 0; s->mode = 3; }
                } else { s->addr += 9; s->grp = 0; s->go = 1; }
            } else s->go = 1;
        }
        if (s->go >= 2) {
            s->d0 = ram[(uint16_t)(dir + (s->go == 3 ? 2 : 0))];
            s->d1 = ram[(uint16_t)(dir + (s->go == 3 ? 3 : 1))];
        }
    } else if (c < 24 && c % 3 == 1) {
        snes_dsp_voice_t *s = &d->v[c / 3];
        if (s->go >= 2) { s->addr = (uint16_t)(s->d0 | s->d1 << 8); s->grp = 0; }
        if (s->go) {
            s->h = ram[s->addr];
            s->b0 = ram[(uint16_t)(s->addr + 1 + 2 * s->grp)];
        }
    } else if (c < 24) {
        snes_dsp_voice_t *s = &d->v[c / 3];
        if (s->go) s->b1 = ram[(uint16_t)(s->addr + 2 + 2 * s->grp)];
        voice_sample(p, c / 3);
    } else switch (c) {
    case 24:
        commit(p, 7);
        d->el[0] = ram[echo_addr(p, 0)]; d->el[1] = ram[echo_addr(p, 1)];
        break;
    case 25:
        d->el[2] = ram[echo_addr(p, 2)]; d->el[3] = ram[echo_addr(p, 3)];
        d->fir[0] = echo_side(p, 0, &ewr[0]);
        break;
    case 26:
        if (!(R(0x6c) & 0x20)) { ram[echo_addr(p, 0)] = (uint8_t)ewr[0]; ram[echo_addr(p, 1)] = (uint8_t)(ewr[0] >> 8); }
        d->fir[1] = echo_side(p, 1, &ewr[1]);
        break;
    case 27:
        if (!(R(0x6c) & 0x20)) { ram[echo_addr(p, 2)] = (uint8_t)ewr[1]; ram[echo_addr(p, 3)] = (uint8_t)(ewr[1] >> 8); }
        d->outl = (int16_t)clamp16(((d->sum[0] * (int8_t)R(0x0c)) >> 7) + ((d->fir[0] * (int8_t)R(0x2c)) >> 7));
        d->outr = (int16_t)clamp16(((d->sum[1] * (int8_t)R(0x1c)) >> 7) + ((d->fir[1] * (int8_t)R(0x3c)) >> 7));
        if (R(0x6c) & 0x40) d->outl = d->outr = 0;
        break;
    case 28: {
        unsigned len = (R(0x7d) & 15) ? (unsigned)(R(0x7d) & 15) << 11 : 4;
        d->epos += 4;
        if (d->epos >= len) d->epos = 0;
        d->sum[0] = d->sum[1] = d->esum[0] = d->esum[1] = 0;
        d->samples++;
        if (p->hook_snd) p->hook_snd(p->hook_ctx, d->outl, d->outr);
        break; }
    case 31:
        d->gcount = (uint16_t)(d->gcount == 30719 ? 0 : d->gcount + 1);
        if (fires(d, R(0x6c) & 31))
            d->noise = (uint16_t)((d->noise >> 1) | (((d->noise << 14) ^ (d->noise << 13)) & 0x4000));
        d->kon = d->kon_pend;
        d->kon_pend = 0;
        break;
    default: break;
    }
    d->c = (uint8_t)((c + 1) & 31);
}
