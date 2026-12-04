/*
 * mach65 -- reference model of the NES's sound unit. See nes_apu.h.
 *
 * Sources: NESDEV-APU (the channels, the frame counter's steps in
 * processor cycles, the length counter's table, the noise and sample
 * rate tables, what a write in the same cycle as a clock does).
 */
#include <string.h>
#include "nes_apu.h"
#include "nes_apu_tab.h"

static const uint8_t len_tab[32] = { 10, 254, 20, 2, 40, 4, 80, 6, 160, 8, 60, 10, 14, 12, 26, 14,
                                     12, 16, 24, 18, 48, 20, 96, 22, 192, 24, 72, 26, 16, 28, 32, 30 };
static const uint16_t noise_tab[16] = { 4, 8, 16, 32, 64, 96, 128, 160, 202, 254, 380, 508, 762, 1016, 2034, 4068 };
static const uint16_t dmc_tab[16] = { 428, 380, 340, 320, 286, 254, 226, 214, 190, 160, 142, 128, 106, 84, 72, 54 };
static const uint8_t duty_tab[4] = { 0x02, 0x06, 0x1e, 0xf9 };     /* bit s: the output at step s */

void nes_apu_reset(nes_apu_t *a, int power)
{
    if (power) { memset(a, 0, sizeof *a); a->n_lfsr = 1; a->d_bits = 8; a->d_silence = 1;
                 a->d_timer = 0; }     
    /* the reset button: the channels are switched off, and it is as
     * if the frame counter had been written with what it holds */
    a->en = 0; a->p[0].len = a->p[1].len = a->t_len = a->n_len = 0; a->d_left = 0;
    a->d_irq = 0; a->f_irq = 0;
    a->f_newmode = a->f_mode; a->f_delay = 1;
}

static uint16_t sweep_target(const apu_pulse_t *p, int ch)
{
    uint16_t ch_amt = p->period >> p->sw_sh;
    if (p->sw_neg) return (uint16_t)(p->period - ch_amt - (ch == 0 ? 1 : 0));
    return (uint16_t)(p->period + ch_amt);
}
static int sweep_mute(const apu_pulse_t *p, int ch)
{
    return p->period < 8 || (!p->sw_neg && sweep_target(p, ch) > 0x7ff);
}

void nes_apu_dmc_byte(nes_apu_t *a, uint8_t b)
{
    a->d_buf = b; a->d_full = 1; a->d_req = 0;
    a->d_addr = a->d_addr == 0xffff ? 0x8000 : (uint16_t)(a->d_addr + 1);
    if (a->d_left) a->d_left--;
    if (a->d_left == 0) {
        if (a->d_loop) { a->d_addr = a->d_addr_load; a->d_left = a->d_len_load; }
        else if (a->d_irq_en) a->d_irq = 1;
    }
}

uint8_t nes_apu_tick(nes_apu_t *a, int wr, int reg, uint8_t d, int rd15, uint8_t bus)
{
    const nes_apu_t o = *a;     /* the state before this cycle */
    int q = 0, h = 0, irq_now = 0, i;
    uint8_t rdval;

    a->half = !o.half;

    /* ---- the frame counter ---- */
    if (o.f_delay) {
        a->f_delay = o.f_delay - 1;
        a->fc = o.fc + 1;
        if (o.f_delay == 1) {   /* the write to 4017h takes effect */
            a->fc = 0; a->f_mode = o.f_newmode;
            if (o.f_newmode) q = h = 1;
        }
    } else {
        a->fc = o.fc + 1;
    }
    if (!(o.f_delay == 1)) {
        switch (o.fc) {
        case 7456: q = 1; break;
        case 14912: q = h = 1; break;
        case 22370: q = 1; break;
        case 29827: if (!o.f_mode) irq_now = 1; break;
        case 29828: if (!o.f_mode) { q = h = 1; irq_now = 1; } break;
        case 29829: if (!o.f_mode) { irq_now = 1; a->fc = 0; } break;
        case 37280: q = h = 1; break;
        case 37281: a->fc = 0; break;
        default: break;
        }
    }
    if (irq_now && !o.f_inh) a->f_irq = 1;

    /* ---- the pulse channels ---- */
    for (i = 0; i < 2; i++) {
        const apu_pulse_t *op = &o.p[i];
        apu_pulse_t *p = &a->p[i];
        if (op->timer == 0) { p->timer = (uint16_t)(2 * op->period + 1); p->seq = (op->seq + 1) & 7; }
        else p->timer = op->timer - 1;
        if (q) {
            if (op->env_start) { p->env_start = 0; p->env_decay = 15; p->env_div = op->vol; }
            else if (op->env_div == 0) {
                p->env_div = op->vol;
                if (op->env_decay) p->env_decay = op->env_decay - 1; else if (op->halt) p->env_decay = 15;
            } else p->env_div = op->env_div - 1;
        }
        if (h) {
            if (!op->halt && op->len) p->len = op->len - 1;
            if (op->sw_div == 0 && op->sw_en && op->sw_sh && !sweep_mute(op, i)) p->period = sweep_target(op, i) & 0x7ff;
            if (op->sw_div == 0 || op->sw_reload) { p->sw_div = op->sw_per; p->sw_reload = 0; }
            else p->sw_div = op->sw_div - 1;
        }
    }
    /* ---- the triangle ---- */
    if (o.t_timer == 0) { a->t_timer = o.t_period; if (o.t_len && o.t_lin) a->t_seq = (o.t_seq + 1) & 31; }
    else a->t_timer = o.t_timer - 1;
    if (q) {
        if (o.t_reload) a->t_lin = o.t_load; else if (o.t_lin) a->t_lin = o.t_lin - 1;
        if (!o.t_ctrl) a->t_reload = 0;
    }
    if (h && !o.t_ctrl && o.t_len) a->t_len = o.t_len - 1;
    /* ---- the noise ---- */
    if (o.n_timer == 0) {
        unsigned fb = (o.n_lfsr ^ (o.n_lfsr >> (o.n_mode ? 6 : 1))) & 1;
        a->n_timer = noise_tab[o.n_per] - 1;
        a->n_lfsr = (uint16_t)((o.n_lfsr >> 1) | (fb << 14));
    } else a->n_timer = o.n_timer - 1;
    if (q) {
        if (o.n_env_start) { a->n_env_start = 0; a->n_env_decay = 15; a->n_env_div = o.n_vol; }
        else if (o.n_env_div == 0) {
            a->n_env_div = o.n_vol;
            if (o.n_env_decay) a->n_env_decay = o.n_env_decay - 1; else if (o.n_halt) a->n_env_decay = 15;
        } else a->n_env_div = o.n_env_div - 1;
    }
    if (h && !o.n_halt && o.n_len) a->n_len = o.n_len - 1;
    /* ---- the sample channel ---- */
    if (o.d_timer == 0) {
        a->d_timer = dmc_tab[o.d_rate] - 1;
        if (!o.d_silence) {
            if (o.d_sr & 1) { if (o.d_out <= 125) a->d_out = o.d_out + 2; }
            else { if (o.d_out >= 2) a->d_out = o.d_out - 2; }
        }
        a->d_sr = o.d_sr >> 1;
        if (o.d_bits == 1) {
            a->d_bits = 8;
            if (o.d_full) { a->d_silence = 0; a->d_sr = o.d_buf; a->d_full = 0; }
            else a->d_silence = 1;
        } else a->d_bits = o.d_bits - 1;
    } else a->d_timer = o.d_timer - 1;

    /* ---- what the processor reads at 4015h ----
     * The state before this cycle. Reading clears the frame flag,
     * unless the flag is set in this very cycle. */
    rdval = (uint8_t)((o.d_irq << 7) | (o.f_irq << 6) | (bus & 0x20) | ((o.d_left != 0) << 4) |
                      ((o.n_len != 0) << 3) | ((o.t_len != 0) << 2) | ((o.p[1].len != 0) << 1) | (o.p[0].len != 0));
    if (rd15 && !(irq_now && !o.f_inh)) a->f_irq = 0;

    /* ---- what the processor writes ---- */
    if (wr) switch (reg) {
    case 0x00: case 0x04: i = reg >> 2; a->p[i].duty = d >> 6; a->p[i].halt = (d >> 5) & 1; a->p[i].cvol = (d >> 4) & 1; a->p[i].vol = d & 15; break;
    case 0x01: case 0x05: i = reg >> 2; a->p[i].sw_en = d >> 7; a->p[i].sw_per = (d >> 4) & 7; a->p[i].sw_neg = (d >> 3) & 1; a->p[i].sw_sh = d & 7; a->p[i].sw_reload = 1; break;
    case 0x02: case 0x06: i = reg >> 2; a->p[i].period = (a->p[i].period & 0x700) | d; break;
    case 0x03: case 0x07:
        i = reg >> 2;
        a->p[i].period = (uint16_t)((a->p[i].period & 0xff) | ((d & 7) << 8));
        /* a new length in the cycle the counter is clocked counts only if it had run out */
        if (((o.en >> i) & 1) && !(h && o.p[i].len)) a->p[i].len = len_tab[d >> 3];
        a->p[i].seq = 0; a->p[i].env_start = 1;
        break;
    case 0x08: a->t_ctrl = d >> 7; a->t_load = d & 0x7f; break;
    case 0x0a: a->t_period = (a->t_period & 0x700) | d; break;
    case 0x0b:
        a->t_period = (uint16_t)((a->t_period & 0xff) | ((d & 7) << 8));
        if ((o.en & 4) && !(h && o.t_len)) a->t_len = len_tab[d >> 3];
        a->t_reload = 1;
        break;
    case 0x0c: a->n_halt = (d >> 5) & 1; a->n_cvol = (d >> 4) & 1; a->n_vol = d & 15; break;
    case 0x0e: a->n_mode = d >> 7; a->n_per = d & 15; break;
    case 0x0f:
        if ((o.en & 8) && !(h && o.n_len)) a->n_len = len_tab[d >> 3];
        a->n_env_start = 1;
        break;
    case 0x10: a->d_irq_en = d >> 7; a->d_loop = (d >> 6) & 1; a->d_rate = d & 15; if (!(d & 0x80)) a->d_irq = 0; break;
    case 0x11: a->d_out = d & 0x7f; break;
    case 0x12: a->d_addr_load = (uint16_t)(0xc000 | (d << 6)); break;
    case 0x13: a->d_len_load = (uint16_t)((d << 4) | 1); break;
    case 0x15:
        a->en = d & 0x1f;
        if (!(d & 1)) a->p[0].len = 0;
        if (!(d & 2)) a->p[1].len = 0;
        if (!(d & 4)) a->t_len = 0;
        if (!(d & 8)) a->n_len = 0;
        if (!(d & 16)) a->d_left = 0;
        else if (o.d_left == 0) {
            a->d_addr = o.d_addr_load; a->d_left = o.d_len_load;
            /* the first fetch waits for the right half of the cycle pair */
            a->d_delay = o.half ? 2 : 3;
        }
        a->d_irq = 0;
        break;
    case 0x17:
        a->f_inh = (d >> 6) & 1; a->f_newmode = d >> 7;
        if (d & 0x40) a->f_irq = 0;
        a->f_delay = o.half ? 2 : 3;
        break;
    default: break;
    }

    /* the sample channel's buffer is empty and there is more: fetch */
    if (o.d_delay && !(wr && reg == 0x15)) a->d_delay = o.d_delay - 1;
    a->d_req = (!a->d_full && a->d_left && a->d_delay == 0);

    /* ---- the mixer ---- */
    {
        unsigned p1 = (o.p[0].len && !sweep_mute(&o.p[0], 0) && ((duty_tab[o.p[0].duty] >> o.p[0].seq) & 1)) ? (o.p[0].cvol ? o.p[0].vol : o.p[0].env_decay) : 0;
        unsigned p2 = (o.p[1].len && !sweep_mute(&o.p[1], 1) && ((duty_tab[o.p[1].duty] >> o.p[1].seq) & 1)) ? (o.p[1].cvol ? o.p[1].vol : o.p[1].env_decay) : 0;
        unsigned t = o.t_seq < 16 ? 15u - o.t_seq : o.t_seq - 16u;
        unsigned nz = (o.n_len && !(o.n_lfsr & 1)) ? (o.n_cvol ? o.n_vol : o.n_env_decay) : 0;
        a->out = (uint16_t)(apu_ptab[p1 + p2] + apu_ttab[3 * t + 2 * nz + o.d_out]);
    }
    return rdval;
}
