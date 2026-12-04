/*
 * mach65 -- reference model of the 8-bit core (m65): a 6502 as MOS
 * made it, with or without decimal mode (the NES's has none).
 *
 * Sources: MOS-PM, MOS-HM (the bus cycles of each addressing mode),
 * UNINT (the undocumented opcodes), SST-65 (observed behaviour).
 */
#ifndef M65_H
#define M65_H
#include <stdint.h>

typedef struct m65 {
    uint16_t pc;
    uint8_t  a, x, y, s, p;
    /* the bus: one call is one cycle. The system raises and drops
     * nmi_line and irq_line (1 = asserted) from inside these calls. */
    uint8_t (*rd)(void *ctx, uint16_t addr);
    void    (*wr)(void *ctx, uint16_t addr, uint8_t v);
    void    *ctx;
    int      decimal;           /* 1: ADC and SBC obey the D flag */
    uint8_t  ane_const, lxa_const;  /* the unstable opcodes' constant: it differs from chip to chip */
    uint8_t  nmi_line, irq_line;
    /* internal */
    uint8_t  nmi_prev, nmi_latch;
    uint8_t  hist[16];          /* interrupt wanted, after each cycle */
    int      k;                 /* cycles of this instruction so far */
    int      take;              /* next step is an interrupt sequence */
    int      jam;
    uint64_t cycles;
} m65_t;

enum { M65_C = 1, M65_Z = 2, M65_I = 4, M65_D = 8, M65_B = 16, M65_U = 32, M65_V = 64, M65_N = 128 };

#ifdef __cplusplus
extern "C" {
#endif
void m65_reset(m65_t *c);       /* the reset sequence, seven cycles */
int  m65_step(m65_t *c);        /* one instruction or interrupt sequence; its cycles */
#ifdef __cplusplus
}
#endif
#endif
