/*
 * mach65 -- reference model of the NES's sound unit: two pulse
 * channels, triangle, noise, the sample channel (DMC), the frame
 * counter with its interrupt, and the mixer.
 *
 * One call of nes_apu_tick() is one processor cycle. It is written as
 * the gateware is (rtl/nes/nes_apu.v): everything is worked out from
 * the state before the cycle, and what the processor writes in the
 * cycle wins over what the cycle itself would have set.
 *
 * Sources: NESDEV-APU.
 */
#ifndef NES_APU_H
#define NES_APU_H
#include <stdint.h>

typedef struct {
    uint8_t  duty, halt, cvol, vol;
    uint8_t  sw_en, sw_per, sw_neg, sw_sh, sw_reload, sw_div;
    uint16_t period, timer;
    uint8_t  seq, len, env_start, env_div, env_decay;
} apu_pulse_t;

typedef struct nes_apu {
    apu_pulse_t p[2];
    uint8_t  t_ctrl, t_load, t_lin, t_reload, t_seq, t_len;
    uint16_t t_period, t_timer;
    uint8_t  n_halt, n_cvol, n_vol, n_mode, n_per, n_len, n_env_start, n_env_div, n_env_decay;
    uint16_t n_timer, n_lfsr;
    uint8_t  d_irq_en, d_loop, d_rate, d_out, d_buf, d_full, d_sr, d_bits, d_silence, d_irq;
    uint16_t d_addr_load, d_len_load, d_addr, d_left, d_timer;
    uint8_t  d_req;             /* the sample channel wants a byte from memory */
    uint8_t  d_delay;           /* cycles until a fetch started by a write to 4015h may ask */
    uint8_t  en;                /* 4015h's five enable bits */
    uint8_t  f_mode, f_inh, f_irq, f_newmode, f_delay;
    uint16_t fc;
    uint8_t  half;              /* every other cycle */
    uint16_t out;               /* the mixed sample */
} nes_apu_t;

#ifdef __cplusplus
extern "C" {
#endif
void nes_apu_reset(nes_apu_t *a, int power);
/* One cycle. wr: the processor writes d to 4000h + reg (0-17h). rd15: it reads 4015h.
 * Returns what a read of 4015h gives in this cycle. */
uint8_t nes_apu_tick(nes_apu_t *a, int wr, int reg, uint8_t d, int rd15, uint8_t bus);
/* the byte the sample channel asked for */
void nes_apu_dmc_byte(nes_apu_t *a, uint8_t b);
#ifdef __cplusplus
}
#endif
#endif
